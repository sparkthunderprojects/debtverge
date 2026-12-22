-- Team calendar (served at review.debtverge.com): working hours, time off, whole-team view, move/reassign appointments.
-- Working hours are UK wall-clock times (Europe/London).

CREATE TABLE IF NOT EXISTS public.adviser_working_hours (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  weekday smallint NOT NULL CHECK (weekday BETWEEN 1 AND 7),   -- 1 = Monday
  start_time time NOT NULL, end_time time NOT NULL CHECK (end_time > start_time),
  UNIQUE (user_id, weekday, start_time)
);
CREATE TABLE IF NOT EXISTS public.adviser_time_off (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  user_id uuid NOT NULL,
  starts_on date NOT NULL, ends_on date NOT NULL CHECK (ends_on >= starts_on),
  reason text CHECK (length(reason) <= 200),
  created_by uuid DEFAULT auth.uid(), created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_time_off_user ON public.adviser_time_off (user_id, starts_on);
CREATE INDEX IF NOT EXISTS idx_appts_org_start ON public.case_appointments (organization_id, starts_at);

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['adviser_working_hours','adviser_time_off'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', t);
    EXECUTE format('CREATE POLICY deny_all_clients ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false)', t);
    EXECUTE format('CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row()', t);
  END LOOP;
END $$;

-- Why an adviser cannot take this slot, or NULL when they can. Used by booking, moving and reassigning.
CREATE OR REPLACE FUNCTION public.dv_slot_problem(p_user uuid, p_start timestamptz, p_mins int, p_exclude uuid DEFAULT NULL) RETURNS text
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE s timestamp := p_start AT TIME ZONE 'Europe/London'; e timestamp := (p_start + make_interval(mins => p_mins)) AT TIME ZONE 'Europe/London'; nm text;
BEGIN
  SELECT coalesce(pr.full_name, pr.email, 'That adviser') INTO nm FROM profiles pr WHERE pr.id = p_user;
  IF EXISTS (SELECT 1 FROM adviser_time_off t WHERE t.user_id = p_user AND s::date BETWEEN t.starts_on AND t.ends_on) THEN
    RETURN 'OUTSIDE_HOURS: ' || coalesce(nm, 'That adviser') || ' is away that day';
  END IF;
  IF EXISTS (SELECT 1 FROM adviser_working_hours h WHERE h.user_id = p_user)
     AND NOT EXISTS (SELECT 1 FROM adviser_working_hours h WHERE h.user_id = p_user AND h.weekday = extract(isodow FROM s)::int AND e::date = s::date AND h.start_time <= s::time AND h.end_time >= e::time) THEN
    RETURN 'OUTSIDE_HOURS: ' || coalesce(nm, 'That adviser') || ' is not working then';
  END IF;
  IF EXISTS (SELECT 1 FROM case_appointments a WHERE a.assigned_to = p_user AND a.status = 'scheduled' AND (p_exclude IS NULL OR a.id <> p_exclude)
             AND tstzrange(a.starts_at, a.starts_at + make_interval(mins => a.duration_minutes)) && tstzrange(p_start, p_start + make_interval(mins => p_mins))) THEN
    RETURN 'CLASH: ' || coalesce(nm, 'That adviser') || ' already has an appointment at that time';
  END IF;
  RETURN NULL;
END $$;

-- booking now respects working hours and time off as well as clashes (p_force overrides)
CREATE OR REPLACE FUNCTION public.dv_appt_create(p_case uuid, p_kind text, p_starts timestamptz, p_minutes int, p_assigned uuid, p_purpose text, p_review uuid DEFAULT NULL, p_force boolean DEFAULT false) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE c debt_cases; rid uuid; r case_reviews; who uuid := coalesce(p_assigned, auth.uid()); mins int := coalesce(p_minutes, 30); prob text;
BEGIN
  SELECT * INTO c FROM debt_cases WHERE id = p_case AND deleted_at IS NULL;
  IF c.id IS NULL OR NOT dv_can_edit_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = c.organization_id AND user_id = who) THEN RAISE EXCEPTION 'that adviser is not in your firm' USING ERRCODE = '22023'; END IF;
  IF p_starts IS NULL OR p_starts < now() - interval '15 minutes' THEN RAISE EXCEPTION 'choose a time in the future' USING ERRCODE = '22023'; END IF;
  IF p_starts > now() + interval '2 years' THEN RAISE EXCEPTION 'that date is too far ahead' USING ERRCODE = '22023'; END IF;
  IF mins < 5 OR mins > 480 THEN RAISE EXCEPTION 'length must be 5 to 480 minutes' USING ERRCODE = '22023'; END IF;
  IF p_review IS NOT NULL THEN
    SELECT * INTO r FROM case_reviews WHERE id = p_review AND case_id = p_case FOR UPDATE;
    IF r.id IS NULL OR r.status IN ('completed','cancelled') THEN RAISE EXCEPTION 'that review is not open' USING ERRCODE = '22023'; END IF;
  END IF;
  IF NOT coalesce(p_force, false) THEN
    prob := dv_slot_problem(who, p_starts, mins, NULL);
    IF prob IS NOT NULL THEN RAISE EXCEPTION '%', prob USING ERRCODE = '22023'; END IF;
  END IF;
  INSERT INTO case_appointments (organization_id, case_id, kind, starts_at, duration_minutes, assigned_to, purpose, review_id)
  VALUES (c.organization_id, p_case, coalesce(p_kind,'general_call'), p_starts, mins, who, btrim(p_purpose), p_review) RETURNING id INTO rid;
  IF p_review IS NOT NULL THEN UPDATE case_reviews SET call_appointment_id = rid, status = 'call_booked' WHERE id = p_review AND status IN ('call_needed','call_booked','due'); END IF;
  RETURN rid;
END $$;

-- Move to another time and/or hand to another adviser, in one step.
CREATE OR REPLACE FUNCTION public.dv_appt_move(p_id uuid, p_start timestamptz, p_assignee uuid DEFAULT NULL, p_force boolean DEFAULT false) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a case_appointments; o uuid := dv_my_org(); who uuid; prob text; c debt_cases;
BEGIN
  SELECT * INTO a FROM case_appointments WHERE id = p_id FOR UPDATE;
  IF a.id IS NULL OR o IS NULL OR a.organization_id <> o OR NOT dv_is_org_member(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF NOT (dv_can_edit_case(a.case_id) OR dv_is_manager(o) OR a.assigned_to = auth.uid()) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF a.status <> 'scheduled' THEN RAISE EXCEPTION 'this appointment is already closed' USING ERRCODE = '22023'; END IF;
  who := coalesce(p_assignee, a.assigned_to);
  IF NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = o AND user_id = who) THEN RAISE EXCEPTION 'that adviser is not in your firm' USING ERRCODE = '22023'; END IF;
  IF p_start IS NULL OR p_start < now() - interval '15 minutes' THEN RAISE EXCEPTION 'choose a time in the future' USING ERRCODE = '22023'; END IF;
  IF p_start > now() + interval '2 years' THEN RAISE EXCEPTION 'that date is too far ahead' USING ERRCODE = '22023'; END IF;
  IF p_start = a.starts_at AND who = a.assigned_to THEN RETURN; END IF;
  IF NOT coalesce(p_force, false) THEN
    prob := dv_slot_problem(who, p_start, a.duration_minutes, a.id);
    IF prob IS NOT NULL THEN RAISE EXCEPTION '%', prob USING ERRCODE = '22023'; END IF;
  END IF;
  UPDATE case_appointments SET starts_at = p_start, assigned_to = who WHERE id = a.id;
  IF who <> a.assigned_to THEN
    SELECT * INTO c FROM debt_cases WHERE id = a.case_id;
    INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
    VALUES (a.case_id, a.organization_id, 'An appointment was handed to you: check the time and read the case before the call', 'task', (p_start AT TIME ZONE 'Europe/London')::date, 'open', who, 'auto',
            'appt:' || a.id || ':handed:' || extract(epoch FROM now())::bigint, auth.uid());
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.dv_calendar(p_from timestamptz, p_to timestamptz)
RETURNS TABLE (id uuid, case_id uuid, case_number text, client text, kind text, starts_at timestamptz, duration_minutes int, assigned_to uuid, adviser text, purpose text, status text, review_id uuid, attempts int, busy boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org();
BEGIN
  IF o IS NULL OR NOT dv_is_org_member(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_to - p_from > interval '45 days' THEN RAISE EXCEPTION 'choose a shorter range' USING ERRCODE = '22023'; END IF;
  RETURN QUERY
  SELECT a.id,
         CASE WHEN rd.ok THEN a.case_id END, CASE WHEN rd.ok THEN c.case_number END, CASE WHEN rd.ok THEN c.debtor_name END,
         a.kind, a.starts_at, a.duration_minutes, a.assigned_to, coalesce(pr.full_name, pr.email),
         CASE WHEN rd.ok THEN a.purpose END, a.status, CASE WHEN rd.ok THEN a.review_id END, a.attempts, NOT rd.ok
    FROM case_appointments a
    JOIN debt_cases c ON c.id = a.case_id AND c.deleted_at IS NULL
    LEFT JOIN profiles pr ON pr.id = a.assigned_to
    CROSS JOIN LATERAL (SELECT dv_can_read_case(c.id) AS ok) rd
   WHERE a.organization_id = o AND a.status IN ('scheduled','completed','no_answer') AND a.starts_at >= p_from AND a.starts_at < p_to
   ORDER BY a.starts_at LIMIT 1500;
END $$;

-- Annual reviews that still need a call booking, for the whole team (only cases the person may read).
CREATE OR REPLACE FUNCTION public.dv_reviews_to_book() RETURNS TABLE (id uuid, case_id uuid, case_number text, client text, due_on date, status text, increase_proposed boolean, adviser text, adviser_id uuid)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org();
BEGIN
  IF o IS NULL OR NOT dv_is_org_member(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  SELECT r.id, r.case_id, c.case_number, c.debtor_name, r.due_on, r.status, r.increase_proposed, coalesce(pr.full_name, pr.email), c.assigned_to
    FROM case_reviews r JOIN debt_cases c ON c.id = r.case_id AND c.deleted_at IS NULL LEFT JOIN profiles pr ON pr.id = c.assigned_to
   WHERE r.organization_id = o AND r.status IN ('due','call_needed') AND dv_can_read_case(c.id)
   ORDER BY r.due_on LIMIT 200;
END $$;

-- Everyone in the firm with their hours and time off. Time-off reasons are shown only to the person and managers.
CREATE OR REPLACE FUNCTION public.dv_team_hours() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org(); mgr boolean;
BEGIN
  IF o IS NULL OR NOT dv_is_org_member(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  mgr := dv_is_manager(o);
  RETURN jsonb_build_object('me', auth.uid(), 'manager', mgr, 'members', coalesce((
    SELECT jsonb_agg(jsonb_build_object(
      'id', ou.user_id, 'name', coalesce(pr.full_name, pr.email, 'Adviser'),
      'hours', coalesce((SELECT jsonb_agg(jsonb_build_object('weekday', h.weekday, 'start', to_char(h.start_time,'HH24:MI'), 'end', to_char(h.end_time,'HH24:MI')) ORDER BY h.weekday, h.start_time) FROM adviser_working_hours h WHERE h.user_id = ou.user_id), '[]'),
      'time_off', coalesce((SELECT jsonb_agg(jsonb_build_object('id', t.id, 'starts_on', t.starts_on, 'ends_on', t.ends_on, 'reason', CASE WHEN mgr OR ou.user_id = auth.uid() THEN t.reason END) ORDER BY t.starts_on)
                            FROM adviser_time_off t WHERE t.user_id = ou.user_id AND t.ends_on >= current_date - 31), '[]')
    ) ORDER BY coalesce(pr.full_name, pr.email))
    FROM organization_users ou LEFT JOIN profiles pr ON pr.id = ou.user_id WHERE ou.organization_id = o), '[]'));
END $$;

CREATE OR REPLACE FUNCTION public.dv_hours_save(p_user uuid, p_blocks jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org(); b jsonb; wd int; st time; en time; n int := 0;
BEGIN
  IF o IS NULL OR NOT dv_is_org_member(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_user <> auth.uid() AND NOT dv_is_manager(o) THEN RAISE EXCEPTION 'only you or a manager can change these hours' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = o AND user_id = p_user) THEN RAISE EXCEPTION 'that person is not in your firm' USING ERRCODE = '22023'; END IF;
  IF jsonb_typeof(p_blocks) <> 'array' OR jsonb_array_length(p_blocks) > 28 THEN RAISE EXCEPTION 'hours are not valid' USING ERRCODE = '22023'; END IF;
  DELETE FROM adviser_working_hours WHERE user_id = p_user;
  FOR b IN SELECT * FROM jsonb_array_elements(p_blocks) LOOP
    wd := (b->>'weekday')::int; st := (b->>'start')::time; en := (b->>'end')::time;
    IF wd NOT BETWEEN 1 AND 7 OR en <= st THEN RAISE EXCEPTION 'each block must finish after it starts' USING ERRCODE = '22023'; END IF;
    IF EXISTS (SELECT 1 FROM adviser_working_hours h WHERE h.user_id = p_user AND h.weekday = wd AND h.start_time < en AND h.end_time > st) THEN RAISE EXCEPTION 'two blocks on the same day overlap' USING ERRCODE = '22023'; END IF;
    INSERT INTO adviser_working_hours (organization_id, user_id, weekday, start_time, end_time) VALUES (o, p_user, wd, st, en); n := n + 1;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.dv_time_off_add(p_user uuid, p_from date, p_to date, p_reason text) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org(); n int;
BEGIN
  IF o IS NULL OR NOT dv_is_org_member(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_user <> auth.uid() AND NOT dv_is_manager(o) THEN RAISE EXCEPTION 'only you or a manager can add time off' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = o AND user_id = p_user) THEN RAISE EXCEPTION 'that person is not in your firm' USING ERRCODE = '22023'; END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_to < p_from OR p_to - p_from > 120 THEN RAISE EXCEPTION 'choose valid dates' USING ERRCODE = '22023'; END IF;
  INSERT INTO adviser_time_off (organization_id, user_id, starts_on, ends_on, reason) VALUES (o, p_user, p_from, p_to, nullif(btrim(coalesce(p_reason,'')),''));
  SELECT count(*) INTO n FROM case_appointments a WHERE a.assigned_to = p_user AND a.status = 'scheduled' AND (a.starts_at AT TIME ZONE 'Europe/London')::date BETWEEN p_from AND p_to;
  RETURN n;   -- appointments that now need handing to someone else
END $$;

CREATE OR REPLACE FUNCTION public.dv_time_off_remove(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org(); t adviser_time_off;
BEGIN
  SELECT * INTO t FROM adviser_time_off WHERE id = p_id;
  IF t.id IS NULL OR o IS NULL OR t.organization_id <> o OR (t.user_id <> auth.uid() AND NOT dv_is_manager(o)) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  DELETE FROM adviser_time_off WHERE id = p_id;
END $$;

REVOKE ALL ON FUNCTION public.dv_slot_problem(uuid,timestamptz,int,uuid), public.dv_appt_move(uuid,timestamptz,uuid,boolean), public.dv_calendar(timestamptz,timestamptz), public.dv_reviews_to_book(),
  public.dv_team_hours(), public.dv_hours_save(uuid,jsonb), public.dv_time_off_add(uuid,date,date,text), public.dv_time_off_remove(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_appt_move(uuid,timestamptz,uuid,boolean), public.dv_calendar(timestamptz,timestamptz), public.dv_reviews_to_book(),
  public.dv_team_hours(), public.dv_hours_save(uuid,jsonb), public.dv_time_off_add(uuid,date,date,text), public.dv_time_off_remove(uuid) TO authenticated;
