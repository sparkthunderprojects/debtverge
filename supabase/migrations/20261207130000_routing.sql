-- Routing: groups of advisers, per-adviser availability (accepting switch, open-case limit, working hours), and automatic or manual assignment.
-- Assignment is the case owner (debt_cases.assigned_to), the same field assign_case() changes, so everything else keeps working.
-- A case no one can take right now waits in the group's queue (dv_case_group) until someone claims it or a manager routes it again.
CREATE TABLE IF NOT EXISTS public.dv_routing_groups (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 40),
  method text NOT NULL DEFAULT 'auto' CHECK (method IN ('auto','manual')),
  is_active boolean NOT NULL DEFAULT true, created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), UNIQUE (organization_id, name));
CREATE TABLE IF NOT EXISTS public.dv_routing_members (
  organization_id uuid NOT NULL, group_id uuid NOT NULL REFERENCES public.dv_routing_groups(id), user_id uuid NOT NULL,
  priority int NOT NULL DEFAULT 5 CHECK (priority BETWEEN 1 AND 10), is_active boolean NOT NULL DEFAULT true,
  updated_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (group_id, user_id));
CREATE TABLE IF NOT EXISTS public.dv_agent_availability (
  organization_id uuid NOT NULL, user_id uuid NOT NULL, accepting boolean NOT NULL DEFAULT true,
  max_open int NOT NULL DEFAULT 25 CHECK (max_open BETWEEN 1 AND 500),
  hours_start time, hours_end time, work_days int[] NOT NULL DEFAULT '{1,2,3,4,5}' CHECK (work_days <@ ARRAY[1,2,3,4,5,6,7]),
  updated_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (organization_id, user_id),
  CHECK ((hours_start IS NULL) = (hours_end IS NULL)));
CREATE TABLE IF NOT EXISTS public.dv_case_group (
  case_id uuid PRIMARY KEY, organization_id uuid NOT NULL, group_id uuid NOT NULL REFERENCES public.dv_routing_groups(id),
  queued_at timestamptz NOT NULL DEFAULT now(), claimed_by uuid, claimed_at timestamptz, routed_by uuid);
CREATE INDEX IF NOT EXISTS dv_case_group_open_idx ON public.dv_case_group (organization_id, group_id) WHERE claimed_at IS NULL;

DO $t$ DECLARE tbl text; BEGIN
  FOREACH tbl IN ARRAY ARRAY['dv_routing_groups','dv_routing_members','dv_agent_availability','dv_case_group'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', tbl);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', tbl);
    EXECUTE format('DROP POLICY IF EXISTS deny_all_clients ON public.%I', tbl);
    EXECUTE format('CREATE POLICY deny_all_clients ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false)', tbl);
    EXECUTE format('DROP TRIGGER IF EXISTS trg_no_delete ON public.%I', tbl);
    EXECUTE format('CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete()', tbl);
    EXECUTE format('DROP TRIGGER IF EXISTS trg_audit_row ON public.%I', tbl);
    EXECUTE format('CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row()', tbl);
  END LOOP;
END $t$;

-- is this adviser able to take a case right now? accepting, inside working hours (UK time), and under their open-case limit
CREATE OR REPLACE FUNCTION public.dv_agent_can_take(p_org uuid, p_user uuid) RETURNS boolean LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a dv_agent_availability%ROWTYPE; uk timestamp := now() AT TIME ZONE 'Europe/London'; openn int;
BEGIN
  SELECT * INTO a FROM dv_agent_availability WHERE organization_id = p_org AND user_id = p_user;
  IF NOT FOUND THEN a.accepting := true; a.max_open := 25; a.hours_start := NULL; a.hours_end := NULL; a.work_days := '{1,2,3,4,5}'; END IF;
  IF NOT a.accepting THEN RETURN false; END IF;
  IF a.hours_start IS NOT NULL THEN
    IF NOT (extract(isodow FROM uk)::int = ANY (a.work_days)) THEN RETURN false; END IF;
    IF NOT (uk::time >= a.hours_start AND uk::time < a.hours_end) THEN RETURN false; END IF;
  END IF;
  SELECT count(*) INTO openn FROM debt_cases c WHERE c.organization_id = p_org AND c.assigned_to = p_user AND c.deleted_at IS NULL AND c.status NOT IN ('completed','closed');
  RETURN openn < a.max_open;
END $$;
REVOKE ALL ON FUNCTION public.dv_agent_can_take(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_agent_can_take(uuid, uuid) TO service_role;

-- the member who should get the next case: fewest open cases first, then the higher member priority
CREATE OR REPLACE FUNCTION public.dv_route_pick(p_org uuid, p_group uuid) RETURNS uuid LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT m.user_id FROM dv_routing_members m
   JOIN organization_users ou ON ou.organization_id = p_org AND ou.user_id = m.user_id
   WHERE m.organization_id = p_org AND m.group_id = p_group AND m.is_active AND dv_agent_can_take(p_org, m.user_id)
   ORDER BY (SELECT count(*) FROM debt_cases c WHERE c.organization_id = p_org AND c.assigned_to = m.user_id AND c.deleted_at IS NULL AND c.status NOT IN ('completed','closed')),
            m.priority DESC, m.user_id LIMIT 1;
$$;
REVOKE ALL ON FUNCTION public.dv_route_pick(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_route_pick(uuid, uuid) TO service_role;

-- groups with their members, the caller's own availability, and whether the caller manages routing
CREATE OR REPLACE FUNCTION public.dv_routing_overview() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); a dv_agent_availability%ROWTYPE;
BEGIN
  SELECT * INTO a FROM dv_agent_availability WHERE organization_id = o AND user_id = auth.uid();
  RETURN jsonb_build_object(
    'can_manage', dv_is_manager(o),
    'me', jsonb_build_object('accepting', coalesce(a.accepting, true), 'max_open', coalesce(a.max_open, 25), 'hours_start', a.hours_start, 'hours_end', a.hours_end,
          'work_days', to_jsonb(coalesce(a.work_days, '{1,2,3,4,5}'::int[])), 'can_take_now', dv_agent_can_take(o, auth.uid())),
    'groups', coalesce((SELECT jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'method', g.method, 'is_active', g.is_active,
        'is_member', EXISTS (SELECT 1 FROM dv_routing_members x WHERE x.group_id = g.id AND x.user_id = auth.uid() AND x.is_active),
        'queued', (SELECT count(*) FROM dv_case_group q WHERE q.group_id = g.id AND q.claimed_at IS NULL),
        'members', coalesce((SELECT jsonb_agg(jsonb_build_object('user_id', m.user_id, 'name', coalesce(p.full_name, p.email), 'priority', m.priority,
            'available', dv_agent_can_take(o, m.user_id)) ORDER BY m.priority DESC, p.full_name)
          FROM dv_routing_members m LEFT JOIN profiles p ON p.id = m.user_id WHERE m.group_id = g.id AND m.is_active), '[]'::jsonb)) ORDER BY g.name)
      FROM dv_routing_groups g WHERE g.organization_id = o AND (g.is_active OR dv_is_manager(o))), '[]'::jsonb));
END $$;

-- manager: create or change a group and replace its member list
CREATE OR REPLACE FUNCTION public.dv_routing_group_save(p_id uuid, p_name text, p_method text, p_members jsonb, p_active boolean) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); nm text := btrim(coalesce(p_name,'')); gid uuid := p_id; e jsonb; uid uuid; pr int; seen uuid[] := '{}';
BEGIN
  IF NOT dv_is_manager(o) THEN RAISE EXCEPTION 'only a manager can change groups' USING ERRCODE = '42501'; END IF;
  IF length(nm) NOT BETWEEN 2 AND 40 THEN RAISE EXCEPTION 'a group needs a name of 2 to 40 characters' USING ERRCODE = '22023'; END IF;
  IF p_method NOT IN ('auto','manual') THEN RAISE EXCEPTION 'method must be auto or manual' USING ERRCODE = '22023'; END IF;
  IF p_members IS NULL OR jsonb_typeof(p_members) <> 'array' OR jsonb_array_length(p_members) > 100 THEN RAISE EXCEPTION 'members are malformed' USING ERRCODE = '22023'; END IF;
  IF gid IS NULL THEN
    INSERT INTO dv_routing_groups (organization_id, name, method, is_active, created_by) VALUES (o, nm, p_method, coalesce(p_active, true), auth.uid()) RETURNING id INTO gid;
  ELSE
    IF NOT EXISTS (SELECT 1 FROM dv_routing_groups WHERE id = gid AND organization_id = o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
    UPDATE dv_routing_groups SET name = nm, method = p_method, is_active = coalesce(p_active, true), updated_at = now() WHERE id = gid;
  END IF;
  FOR e IN SELECT value FROM jsonb_array_elements(p_members) LOOP
    IF jsonb_typeof(e) <> 'object' OR (e->>'user_id') !~ '^[0-9a-fA-F-]{36}$' THEN RAISE EXCEPTION 'members are malformed' USING ERRCODE = '22023'; END IF;
    uid := (e->>'user_id')::uuid; pr := coalesce((e->>'priority')::int, 5);
    IF pr NOT BETWEEN 1 AND 10 THEN RAISE EXCEPTION 'member priority is 1 to 10' USING ERRCODE = '22023'; END IF;
    IF NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = o AND user_id = uid) THEN RAISE EXCEPTION 'a member is not in this firm' USING ERRCODE = '22023'; END IF;
    seen := seen || uid;
    INSERT INTO dv_routing_members (organization_id, group_id, user_id, priority, is_active) VALUES (o, gid, uid, pr, true)
      ON CONFLICT (group_id, user_id) DO UPDATE SET priority = EXCLUDED.priority, is_active = true, updated_at = now();
  END LOOP;
  UPDATE dv_routing_members SET is_active = false, updated_at = now() WHERE group_id = gid AND is_active AND NOT (user_id = ANY (seen));
  RETURN gid;
END $$;

-- set availability: your own, or (manager) someone else's
CREATE OR REPLACE FUNCTION public.dv_availability_set(p_user uuid, p_accepting boolean, p_max int, p_start time, p_end time, p_days int[]) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); target uuid := coalesce(p_user, auth.uid());
BEGIN
  IF target <> auth.uid() AND NOT dv_is_manager(o) THEN RAISE EXCEPTION 'only a manager can change someone else''s availability' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = o AND user_id = target) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_max IS NULL OR p_max NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'the open-case limit is 1 to 500' USING ERRCODE = '22023'; END IF;
  IF (p_start IS NULL) <> (p_end IS NULL) OR (p_start IS NOT NULL AND p_end <= p_start) THEN RAISE EXCEPTION 'working hours need a start before the end' USING ERRCODE = '22023'; END IF;
  IF p_days IS NULL OR NOT (p_days <@ ARRAY[1,2,3,4,5,6,7]) THEN RAISE EXCEPTION 'days are 1 (Monday) to 7 (Sunday)' USING ERRCODE = '22023'; END IF;
  INSERT INTO dv_agent_availability (organization_id, user_id, accepting, max_open, hours_start, hours_end, work_days) VALUES (o, target, coalesce(p_accepting, true), p_max, p_start, p_end, p_days)
    ON CONFLICT (organization_id, user_id) DO UPDATE SET accepting = EXCLUDED.accepting, max_open = EXCLUDED.max_open, hours_start = EXCLUDED.hours_start, hours_end = EXCLUDED.hours_end, work_days = EXCLUDED.work_days, updated_at = now();
END $$;

-- route a case to a group. Auto: the best available member gets it, otherwise it waits in the queue. Manual: it waits for someone to claim it.
CREATE OR REPLACE FUNCTION public.dv_route_case(p_case uuid, p_group uuid) RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); g dv_routing_groups%ROWTYPE; pick uuid; org uuid;
BEGIN
  SELECT organization_id INTO org FROM debt_cases WHERE id = p_case AND deleted_at IS NULL;
  IF org IS NULL OR org <> o OR NOT (dv_is_manager(o) OR dv_can_edit_case(p_case)) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT * INTO g FROM dv_routing_groups WHERE id = p_group AND organization_id = o AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF g.method = 'auto' THEN pick := dv_route_pick(o, p_group); END IF;
  IF pick IS NOT NULL THEN
    UPDATE debt_cases SET assigned_to = pick, updated_at = now() WHERE id = p_case;
    INSERT INTO dv_case_group (case_id, organization_id, group_id, claimed_by, claimed_at, routed_by) VALUES (p_case, o, p_group, pick, now(), auth.uid())
      ON CONFLICT (case_id) DO UPDATE SET group_id = EXCLUDED.group_id, queued_at = now(), claimed_by = EXCLUDED.claimed_by, claimed_at = now(), routed_by = auth.uid();
    INSERT INTO debt_audit_log (case_id, milestone, description) VALUES (p_case, 'Case routed', 'Routed to group ' || g.name || ' and assigned to ' || coalesce((SELECT coalesce(full_name, email) FROM profiles WHERE id = pick), 'an adviser'));
    RETURN jsonb_build_object('assigned_to', pick, 'queued', false);
  END IF;
  INSERT INTO dv_case_group (case_id, organization_id, group_id, routed_by) VALUES (p_case, o, p_group, auth.uid())
    ON CONFLICT (case_id) DO UPDATE SET group_id = EXCLUDED.group_id, queued_at = now(), claimed_by = NULL, claimed_at = NULL, routed_by = auth.uid();
  INSERT INTO debt_audit_log (case_id, milestone, description) VALUES (p_case, 'Case queued', 'Waiting in group ' || g.name);
  RETURN jsonb_build_object('assigned_to', NULL, 'queued', true);
END $$;

-- cases waiting in the queues of groups the caller belongs to (reference and age only, no client details)
CREATE OR REPLACE FUNCTION public.dv_route_queue() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate();
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('case_id', q.case_id, 'case_number', c.case_number, 'group_id', g.id, 'group', g.name, 'queued_at', q.queued_at) ORDER BY q.queued_at)
    FROM dv_case_group q JOIN dv_routing_groups g ON g.id = q.group_id JOIN debt_cases c ON c.id = q.case_id
    WHERE q.organization_id = o AND q.claimed_at IS NULL AND c.deleted_at IS NULL AND c.assigned_to IS NULL
      AND (dv_is_manager(o) OR EXISTS (SELECT 1 FROM dv_routing_members m WHERE m.group_id = g.id AND m.user_id = auth.uid() AND m.is_active))), '[]'::jsonb);
END $$;

-- a group member takes a queued case for themselves
CREATE OR REPLACE FUNCTION public.dv_route_claim(p_case uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); q dv_case_group%ROWTYPE; cur uuid;
BEGIN
  SELECT * INTO q FROM dv_case_group WHERE case_id = p_case AND organization_id = o AND claimed_at IS NULL FOR UPDATE;
  IF NOT FOUND OR NOT EXISTS (SELECT 1 FROM dv_routing_members m WHERE m.group_id = q.group_id AND m.user_id = auth.uid() AND m.is_active) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF NOT dv_agent_can_take(o, auth.uid()) THEN RAISE EXCEPTION 'you are not accepting cases right now (switch, hours or limit)' USING ERRCODE = '22023'; END IF;
  SELECT assigned_to INTO cur FROM debt_cases WHERE id = p_case AND deleted_at IS NULL FOR UPDATE;
  IF cur IS NOT NULL THEN RAISE EXCEPTION 'someone already has this case' USING ERRCODE = '22023'; END IF;
  UPDATE debt_cases SET assigned_to = auth.uid(), updated_at = now() WHERE id = p_case;
  UPDATE dv_case_group SET claimed_by = auth.uid(), claimed_at = now() WHERE case_id = p_case;
  INSERT INTO debt_audit_log (case_id, milestone, description) VALUES (p_case, 'Case claimed', 'Claimed from the group queue by ' || coalesce((SELECT coalesce(full_name, email) FROM profiles WHERE id = auth.uid()), 'an adviser'));
END $$;

DO $g$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['dv_routing_overview()','dv_routing_group_save(uuid,text,text,jsonb,boolean)','dv_availability_set(uuid,boolean,int,time,time,int[])','dv_route_case(uuid,uuid)','dv_route_queue()','dv_route_claim(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $g$;
