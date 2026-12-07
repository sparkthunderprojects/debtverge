-- Triggers: "if a thread meets these conditions, do these things", run when a client message arrives or on a timer (every 15 minutes).
-- Actions are internal only (status, tags, owner, group, private note). A trigger never sends anything to a client.
-- Each trigger acts at most once per thread per last message (dv_trigger_runs), so a timed rule cannot nag, and every run is logged.
CREATE TABLE IF NOT EXISTS public.dv_triggers (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 60), description text CHECK (description IS NULL OR length(description) <= 200),
  event text NOT NULL CHECK (event IN ('inbound_message','timed')), match text NOT NULL DEFAULT 'all' CHECK (match IN ('all','any')),
  rules jsonb NOT NULL CHECK (jsonb_typeof(rules) = 'array' AND jsonb_array_length(rules) BETWEEN 1 AND 10),
  actions jsonb NOT NULL CHECK (jsonb_typeof(actions) = 'array' AND jsonb_array_length(actions) BETWEEN 1 AND 5),
  is_active boolean NOT NULL DEFAULT true, times_used int NOT NULL DEFAULT 0, last_run_at timestamptz, created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS dv_triggers_org_idx ON public.dv_triggers (organization_id, event) WHERE is_active;
CREATE TABLE IF NOT EXISTS public.dv_trigger_runs (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), trigger_id uuid NOT NULL REFERENCES public.dv_triggers(id), organization_id uuid NOT NULL,
  thread_id uuid NOT NULL, case_id uuid NOT NULL, event_key text NOT NULL, ran_at timestamptz NOT NULL DEFAULT now(), applied jsonb NOT NULL DEFAULT '[]'::jsonb,
  UNIQUE (trigger_id, thread_id, event_key));
CREATE INDEX IF NOT EXISTS dv_trigger_runs_trg_idx ON public.dv_trigger_runs (trigger_id, ran_at DESC);

DO $t$ DECLARE tbl text; BEGIN
  FOREACH tbl IN ARRAY ARRAY['dv_triggers','dv_trigger_runs'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', tbl);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', tbl);
    EXECUTE format('DROP POLICY IF EXISTS deny_all_clients ON public.%I', tbl);
    EXECUTE format('CREATE POLICY deny_all_clients ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false)', tbl);
    EXECUTE format('DROP TRIGGER IF EXISTS trg_no_delete ON public.%I', tbl);
    EXECUTE format('CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete()', tbl);
  END LOOP;
END $t$;
DROP TRIGGER IF EXISTS trg_audit_row ON public.dv_triggers;
CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.dv_triggers FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row();

-- ---- validation ----
CREATE OR REPLACE FUNCTION public.dv_trigger_rules_check(p_rules jsonb) RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path TO 'public', 'pg_temp' AS $$
DECLARE r jsonb; f text; op text; v text;
BEGIN
  IF p_rules IS NULL OR jsonb_typeof(p_rules) <> 'array' OR jsonb_array_length(p_rules) NOT BETWEEN 1 AND 10 THEN RAISE EXCEPTION 'a trigger needs 1 to 10 conditions' USING ERRCODE = '22023'; END IF;
  FOR r IN SELECT value FROM jsonb_array_elements(p_rules) LOOP
    IF jsonb_typeof(r) <> 'object' THEN RAISE EXCEPTION 'conditions are malformed' USING ERRCODE = '22023'; END IF;
    f := r->>'field'; op := r->>'op'; v := r->>'value';
    IF f = 'status' AND op IN ('is','is_not') AND v ~ '^(none|[a-z][a-z0-9_]{1,30})$' THEN NULL;
    ELSIF f = 'channel' AND op IN ('is','is_not') AND v IN ('email','sms','whatsapp','internal_note') THEN NULL;
    ELSIF f = 'tag' AND op IN ('has','has_not') AND v ~ '^[a-z0-9][a-z0-9 _-]{0,29}$' THEN NULL;
    ELSIF f = 'assignee' AND op IN ('unassigned','assigned') THEN NULL;
    ELSIF f = 'hours_since_update' AND op IN ('more_than','less_than') AND v ~ '^[0-9]{1,4}$' THEN NULL;
    ELSIF f = 'last_direction' AND op = 'is' AND v IN ('inbound','outbound') THEN NULL;
    ELSIF f IN ('vulnerable','unread','closed','complaint') AND op IN ('yes','no') THEN NULL;
    ELSE RAISE EXCEPTION 'a condition is not valid: %', coalesce(f, '?') USING ERRCODE = '22023'; END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.dv_trigger_actions_check(p_org uuid, p_actions jsonb) RETURNS void LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a jsonb; t text; v text;
BEGIN
  IF p_actions IS NULL OR jsonb_typeof(p_actions) <> 'array' OR jsonb_array_length(p_actions) NOT BETWEEN 1 AND 5 THEN RAISE EXCEPTION 'a trigger needs 1 to 5 actions' USING ERRCODE = '22023'; END IF;
  FOR a IN SELECT value FROM jsonb_array_elements(p_actions) LOOP
    IF jsonb_typeof(a) <> 'object' THEN RAISE EXCEPTION 'actions are malformed' USING ERRCODE = '22023'; END IF;
    t := a->>'type'; v := a->>'value';
    IF t = 'set_status' THEN
      IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(dv_thread_statuses_for(p_org)) s WHERE s->>'key' = v AND (s->>'is_active')::boolean) THEN RAISE EXCEPTION 'that status is not available' USING ERRCODE = '22023'; END IF;
    ELSIF t IN ('add_tag','remove_tag') THEN
      IF v IS NULL OR v !~ '^[a-z0-9][a-z0-9 _-]{0,29}$' THEN RAISE EXCEPTION 'tags use lower case letters, numbers, spaces, - and _ (up to 30 characters)' USING ERRCODE = '22023'; END IF;
    ELSIF t = 'assign' THEN
      IF v IS NULL OR v !~ '^[0-9a-fA-F-]{36}$' OR NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = p_org AND user_id = v::uuid) THEN RAISE EXCEPTION 'that adviser is not in this firm' USING ERRCODE = '22023'; END IF;
    ELSIF t = 'route_group' THEN
      IF v IS NULL OR v !~ '^[0-9a-fA-F-]{36}$' OR NOT EXISTS (SELECT 1 FROM dv_routing_groups WHERE organization_id = p_org AND id = v::uuid AND is_active) THEN RAISE EXCEPTION 'that group is not available' USING ERRCODE = '22023'; END IF;
    ELSIF t = 'add_note' THEN
      IF v IS NULL OR length(btrim(v)) NOT BETWEEN 1 AND 500 THEN RAISE EXCEPTION 'a note is 1 to 500 characters' USING ERRCODE = '22023'; END IF;
    ELSE RAISE EXCEPTION 'an action is not valid: %', coalesce(t, '?') USING ERRCODE = '22023'; END IF;
  END LOOP;
END $$;
REVOKE ALL ON FUNCTION public.dv_trigger_actions_check(uuid, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_trigger_actions_check(uuid, jsonb) TO service_role;

-- ---- engine (internal; never callable by clients) ----
CREATE OR REPLACE FUNCTION public.dv_thread_state(p_org uuid, p_thread uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE lastc debtverge_communications%ROWTYPE; d debt_cases%ROWTYPE; l dv_thread_labels%ROWTYPE; unread int; compl boolean;
BEGIN
  SELECT c.* INTO lastc FROM debtverge_communications c JOIN debt_cases x ON x.id = c.case_id
    WHERE c.thread_id = p_thread AND c.deleted_at IS NULL AND c.channel <> 'internal_note' AND x.organization_id = p_org ORDER BY c.created_at DESC LIMIT 1;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT * INTO d FROM debt_cases WHERE id = lastc.case_id AND deleted_at IS NULL;
  IF NOT FOUND THEN RETURN NULL; END IF;
  SELECT * INTO l FROM dv_thread_labels WHERE organization_id = p_org AND thread_id = p_thread;
  SELECT count(*) FILTER (WHERE direction = 'inbound' AND status = 'delivered'), coalesce(bool_or(possible_complaint), false) INTO unread, compl
    FROM debtverge_communications WHERE thread_id = p_thread AND deleted_at IS NULL AND case_id = d.id;
  RETURN jsonb_build_object('case_id', d.id, 'last_id', lastc.id, 'last_at', lastc.created_at, 'last_direction', lastc.direction, 'channel', lastc.channel,
    'assigned_to', d.assigned_to, 'closed', d.status IN ('completed','closed'), 'unread', unread, 'complaint', compl,
    'vulnerable', EXISTS (SELECT 1 FROM debtverge_vulnerability_flags v WHERE v.case_id = d.id AND v.deleted_at IS NULL),
    'status', l.status_key, 'tags', to_jsonb(coalesce(l.tags, '{}'::text[])));
END $$;
REVOKE ALL ON FUNCTION public.dv_thread_state(uuid, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_thread_state(uuid, uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.dv_trigger_match(p_match text, p_rules jsonb, s jsonb) RETURNS boolean LANGUAGE plpgsql STABLE SET search_path TO 'public', 'pg_temp' AS $$
DECLARE r jsonb; f text; op text; v text; ok boolean; all_ok boolean := true; any_ok boolean := false; hrs numeric;
BEGIN
  hrs := extract(epoch FROM (now() - (s->>'last_at')::timestamptz)) / 3600;
  FOR r IN SELECT value FROM jsonb_array_elements(p_rules) LOOP
    f := r->>'field'; op := r->>'op'; v := r->>'value';
    ok := CASE f
      WHEN 'status' THEN CASE op WHEN 'is' THEN coalesce(s->>'status','none') = v ELSE coalesce(s->>'status','none') <> v END
      WHEN 'channel' THEN CASE op WHEN 'is' THEN coalesce(s->>'channel','') = v ELSE coalesce(s->>'channel','') <> v END
      WHEN 'tag' THEN CASE op WHEN 'has' THEN coalesce(s->'tags' ? v, false) ELSE NOT coalesce(s->'tags' ? v, false) END
      WHEN 'assignee' THEN CASE op WHEN 'assigned' THEN s->>'assigned_to' IS NOT NULL ELSE s->>'assigned_to' IS NULL END
      WHEN 'hours_since_update' THEN CASE op WHEN 'more_than' THEN hrs > v::numeric ELSE hrs < v::numeric END
      WHEN 'last_direction' THEN coalesce(s->>'last_direction','') = v
      WHEN 'vulnerable' THEN (op = 'yes') = coalesce((s->>'vulnerable')::boolean, false)
      WHEN 'unread' THEN (op = 'yes') = (coalesce((s->>'unread')::int, 0) > 0)
      WHEN 'closed' THEN (op = 'yes') = coalesce((s->>'closed')::boolean, false)
      WHEN 'complaint' THEN (op = 'yes') = coalesce((s->>'complaint')::boolean, false)
      ELSE false END;
    ok := coalesce(ok, false);
    all_ok := all_ok AND ok; any_ok := any_ok OR ok;
  END LOOP;
  RETURN CASE WHEN p_match = 'any' THEN any_ok ELSE all_ok END;
END $$;
REVOKE ALL ON FUNCTION public.dv_trigger_match(text, jsonb, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_trigger_match(text, jsonb, jsonb) TO service_role;

-- run one trigger on one thread, once per last message. Returns true if it acted.
CREATE OR REPLACE FUNCTION public.dv_trigger_run_one(t dv_triggers, p_thread uuid, s jsonb) RETURNS boolean LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a jsonb; ty text; v text; cid uuid := (s->>'case_id')::uuid; n int; applied_list jsonb := '[]'::jsonb; cur_tags text[]; g dv_routing_groups%ROWTYPE; pick uuid;
BEGIN
  IF s IS NULL OR NOT dv_trigger_match(t.match, t.rules, s) THEN RETURN false; END IF;
  INSERT INTO dv_trigger_runs (trigger_id, organization_id, thread_id, case_id, event_key) VALUES (t.id, t.organization_id, p_thread, cid, s->>'last_id') ON CONFLICT DO NOTHING;
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n = 0 THEN RETURN false; END IF;
  FOR a IN SELECT value FROM jsonb_array_elements(t.actions) LOOP
    ty := a->>'type'; v := a->>'value';
    IF ty = 'set_status' THEN
      IF EXISTS (SELECT 1 FROM jsonb_array_elements(dv_thread_statuses_for(t.organization_id)) x WHERE x->>'key' = v AND (x->>'is_active')::boolean) THEN
        INSERT INTO dv_thread_labels (organization_id, thread_id, case_id, status_key) VALUES (t.organization_id, p_thread, cid, v)
          ON CONFLICT (organization_id, thread_id) DO UPDATE SET status_key = EXCLUDED.status_key, updated_at = now();
        applied_list := applied_list || jsonb_build_object('type', ty, 'value', v);
      END IF;
    ELSIF ty IN ('add_tag','remove_tag') THEN
      SELECT l.tags INTO cur_tags FROM dv_thread_labels l WHERE l.organization_id = t.organization_id AND l.thread_id = p_thread;
      cur_tags := coalesce(cur_tags, '{}');
      IF ty = 'add_tag' AND NOT (v = ANY (cur_tags)) AND cardinality(cur_tags) < 10 THEN cur_tags := cur_tags || v;
      ELSIF ty = 'remove_tag' THEN cur_tags := array_remove(cur_tags, v); END IF;
      INSERT INTO dv_thread_labels (organization_id, thread_id, case_id, tags) VALUES (t.organization_id, p_thread, cid, cur_tags)
        ON CONFLICT (organization_id, thread_id) DO UPDATE SET tags = EXCLUDED.tags, updated_at = now();
      applied_list := applied_list || jsonb_build_object('type', ty, 'value', v);
    ELSIF ty = 'assign' THEN
      IF EXISTS (SELECT 1 FROM organization_users WHERE organization_id = t.organization_id AND user_id = v::uuid) THEN
        UPDATE debt_cases SET assigned_to = v::uuid, updated_at = now() WHERE id = cid;
        INSERT INTO debt_audit_log (case_id, milestone, description, actor) VALUES (cid, 'Case reassigned', 'Assigned by trigger "' || t.name || '"', 'automation');
        applied_list := applied_list || jsonb_build_object('type', ty, 'value', v);
      END IF;
    ELSIF ty = 'route_group' THEN
      SELECT * INTO g FROM dv_routing_groups WHERE id = v::uuid AND organization_id = t.organization_id AND is_active;
      IF FOUND THEN
        IF g.method = 'auto' THEN pick := dv_route_pick(t.organization_id, g.id); ELSE pick := NULL; END IF;
        IF pick IS NOT NULL THEN
          UPDATE debt_cases SET assigned_to = pick, updated_at = now() WHERE id = cid;
          INSERT INTO dv_case_group (case_id, organization_id, group_id, claimed_by, claimed_at) VALUES (cid, t.organization_id, g.id, pick, now())
            ON CONFLICT (case_id) DO UPDATE SET group_id = EXCLUDED.group_id, queued_at = now(), claimed_by = EXCLUDED.claimed_by, claimed_at = now();
        ELSE
          INSERT INTO dv_case_group (case_id, organization_id, group_id) VALUES (cid, t.organization_id, g.id)
            ON CONFLICT (case_id) DO UPDATE SET group_id = EXCLUDED.group_id, queued_at = now(), claimed_by = NULL, claimed_at = NULL;
        END IF;
        INSERT INTO debt_audit_log (case_id, milestone, description, actor) VALUES (cid, CASE WHEN pick IS NULL THEN 'Case queued' ELSE 'Case routed' END, 'Group ' || g.name || ' by trigger "' || t.name || '"', 'automation');
        applied_list := applied_list || jsonb_build_object('type', ty, 'value', v);
      END IF;
    ELSIF ty = 'add_note' THEN
      INSERT INTO debtverge_communications (case_id, thread_id, channel, direction, sender_name, sender_type, agent_name, body, status, matched_automatically)
        VALUES (cid, p_thread, 'internal_note', 'outbound', 'Automation', 'system', 'Automation', v, 'read', true);
      applied_list := applied_list || jsonb_build_object('type', ty);
    END IF;
  END LOOP;
  UPDATE dv_trigger_runs SET applied = applied_list WHERE trigger_id = t.id AND thread_id = p_thread AND event_key = s->>'last_id';
  UPDATE dv_triggers SET times_used = times_used + 1, last_run_at = now() WHERE id = t.id;
  RETURN true;
END $$;
REVOKE ALL ON FUNCTION public.dv_trigger_run_one(dv_triggers, uuid, jsonb) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_trigger_run_one(dv_triggers, uuid, jsonb) TO service_role;

-- timed pass for one firm (or every firm when p_org is NULL); up to 500 threads per trigger per pass
CREATE OR REPLACE FUNCTION public.dv_triggers_run_timed(p_org uuid) RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE t dv_triggers%ROWTYPE; th uuid; s jsonb; acted int := 0;
BEGIN
  FOR t IN SELECT * FROM dv_triggers WHERE is_active AND event = 'timed' AND (p_org IS NULL OR organization_id = p_org) LOOP
    FOR th IN SELECT c.thread_id FROM debtverge_communications c JOIN debt_cases d ON d.id = c.case_id
        WHERE d.organization_id = t.organization_id AND d.deleted_at IS NULL AND c.deleted_at IS NULL AND c.created_at > now() - interval '90 days'
        GROUP BY c.thread_id ORDER BY max(c.created_at) DESC LIMIT 500 LOOP
      BEGIN
        s := dv_thread_state(t.organization_id, th);
        IF dv_trigger_run_one(t, th, s) THEN acted := acted + 1; END IF;
      EXCEPTION WHEN OTHERS THEN RAISE WARNING 'trigger % failed on thread %: %', t.id, th, SQLERRM;
      END;
    END LOOP;
  END LOOP;
  RETURN acted;
END $$;
REVOKE ALL ON FUNCTION public.dv_triggers_run_timed(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_triggers_run_timed(uuid) TO service_role;

-- a client message arrives: run the firm's "inbound_message" triggers on that thread. A failure here never blocks the message.
CREATE OR REPLACE FUNCTION public.dv_trg_comm_inbound() RETURNS trigger LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE org uuid; t dv_triggers%ROWTYPE; s jsonb;
BEGIN
  SELECT organization_id INTO org FROM debt_cases WHERE id = NEW.case_id;
  IF org IS NULL THEN RETURN NEW; END IF;
  FOR t IN SELECT * FROM dv_triggers WHERE organization_id = org AND is_active AND event = 'inbound_message' ORDER BY created_at LOOP
    BEGIN
      s := dv_thread_state(org, NEW.thread_id);
      PERFORM dv_trigger_run_one(t, NEW.thread_id, s);
    EXCEPTION WHEN OTHERS THEN RAISE WARNING 'trigger % failed: %', t.id, SQLERRM;
    END;
  END LOOP;
  RETURN NEW;
END $$;
REVOKE ALL ON FUNCTION public.dv_trg_comm_inbound() FROM PUBLIC, anon, authenticated;
DROP TRIGGER IF EXISTS trg_dv_triggers_inbound ON public.debtverge_communications;
CREATE TRIGGER trg_dv_triggers_inbound AFTER INSERT ON public.debtverge_communications FOR EACH ROW WHEN (NEW.direction = 'inbound') EXECUTE FUNCTION public.dv_trg_comm_inbound();

SELECT cron.schedule('dv-triggers-timed', '*/15 * * * *', $c$SELECT public.dv_triggers_run_timed(NULL)$c$)
 WHERE NOT EXISTS (SELECT 1 FROM cron.job WHERE jobname = 'dv-triggers-timed');

-- ---- client-facing functions ----
CREATE OR REPLACE FUNCTION public.dv_trigger_list() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate();
BEGIN
  RETURN jsonb_build_object('can_edit', dv_is_manager(o), 'triggers', coalesce((SELECT jsonb_agg(jsonb_build_object('id', t.id, 'name', t.name, 'description', t.description, 'event', t.event,
    'match', t.match, 'rules', t.rules, 'actions', t.actions, 'is_active', t.is_active, 'times_used', t.times_used, 'last_run_at', t.last_run_at) ORDER BY t.created_at)
    FROM dv_triggers t WHERE t.organization_id = o), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.dv_trigger_save(p_id uuid, p_name text, p_description text, p_event text, p_match text, p_rules jsonb, p_actions jsonb, p_active boolean) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); nm text := btrim(coalesce(p_name,'')); rid uuid;
BEGIN
  IF NOT dv_is_manager(o) THEN RAISE EXCEPTION 'only a manager can change triggers' USING ERRCODE = '42501'; END IF;
  IF length(nm) NOT BETWEEN 2 AND 60 THEN RAISE EXCEPTION 'a trigger needs a name of 2 to 60 characters' USING ERRCODE = '22023'; END IF;
  IF p_event NOT IN ('inbound_message','timed') THEN RAISE EXCEPTION 'unknown event' USING ERRCODE = '22023'; END IF;
  IF p_match NOT IN ('all','any') THEN RAISE EXCEPTION 'match must be all or any' USING ERRCODE = '22023'; END IF;
  IF p_description IS NOT NULL AND length(p_description) > 200 THEN RAISE EXCEPTION 'description is up to 200 characters' USING ERRCODE = '22023'; END IF;
  PERFORM dv_trigger_rules_check(p_rules);
  PERFORM dv_trigger_actions_check(o, p_actions);
  IF p_id IS NULL THEN
    IF (SELECT count(*) FROM dv_triggers WHERE organization_id = o AND is_active) >= 50 THEN RAISE EXCEPTION 'a firm can have up to 50 active triggers' USING ERRCODE = '22023'; END IF;
    INSERT INTO dv_triggers (organization_id, name, description, event, match, rules, actions, is_active, created_by) VALUES (o, nm, nullif(btrim(p_description),''), p_event, p_match, p_rules, p_actions, coalesce(p_active, true), auth.uid()) RETURNING id INTO rid;
    RETURN rid;
  END IF;
  IF NOT EXISTS (SELECT 1 FROM dv_triggers WHERE id = p_id AND organization_id = o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  UPDATE dv_triggers SET name = nm, description = nullif(btrim(p_description),''), event = p_event, match = p_match, rules = p_rules, actions = p_actions, is_active = coalesce(p_active, true), updated_at = now() WHERE id = p_id;
  RETURN p_id;
END $$;

-- manager: run the timed triggers for their firm now
CREATE OR REPLACE FUNCTION public.dv_triggers_run_now() RETURNS int LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate();
BEGIN
  IF NOT dv_is_manager(o) THEN RAISE EXCEPTION 'only a manager can run triggers' USING ERRCODE = '42501'; END IF;
  RETURN dv_triggers_run_timed(o);
END $$;

-- manager: the last 50 times a trigger acted
CREATE OR REPLACE FUNCTION public.dv_trigger_log(p_id uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate();
BEGIN
  IF NOT dv_is_manager(o) THEN RAISE EXCEPTION 'only a manager can read the trigger log' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('ran_at', r.ran_at, 'case_number', c.case_number, 'applied', r.applied) ORDER BY r.ran_at DESC)
    FROM (SELECT * FROM dv_trigger_runs WHERE trigger_id = p_id AND organization_id = o ORDER BY ran_at DESC LIMIT 50) r JOIN debt_cases c ON c.id = r.case_id), '[]'::jsonb);
END $$;

DO $g$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['dv_trigger_list()','dv_trigger_save(uuid,text,text,text,text,jsonb,jsonb,boolean)','dv_triggers_run_now()','dv_trigger_log(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
  REVOKE ALL ON FUNCTION public.dv_trigger_rules_check(jsonb) FROM PUBLIC, anon, authenticated;
  GRANT EXECUTE ON FUNCTION public.dv_trigger_rules_check(jsonb) TO service_role;
END $g$;
