-- DeskVerge: closed to direct access, and every function checks licence and role.
-- Run against a database with the deskverge migration applied.
DO $$
DECLARE t text; n int;
BEGIN
  FOREACH t IN ARRAY ARRAY['desk_counters','desk_contacts','desk_groups','desk_group_members','desk_statuses','desk_tickets','desk_messages','desk_views','desk_forms','desk_settings','desk_rules','desk_replies','desk_fields','desk_categories','desk_articles','desk_agents'] LOOP
    IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = ('public.' || t)::regclass) THEN RAISE EXCEPTION 'row security off on %', t; END IF;
    IF has_table_privilege('authenticated', 'public.' || t, 'SELECT') OR has_table_privilege('anon', 'public.' || t, 'SELECT') THEN RAISE EXCEPTION 'client can read %', t; END IF;
  END LOOP;
  -- the public intake functions are not callable from the browser
  IF has_function_privilege('anon', 'public.desk_intake(text,text,text,text,text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.desk_intake(text,text,text,text,text)', 'EXECUTE') THEN RAISE EXCEPTION 'desk_intake exposed'; END IF;
  -- the public help centre functions are for the service role only
  SELECT count(*) INTO n FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND (p.proname LIKE 'desk\_portal\_%' OR p.proname IN ('desk_run_timers','desk_pick_agent','desk_apply_rules'))
    AND (has_function_privilege('anon', p.oid, 'EXECUTE') OR has_function_privilege('authenticated', p.oid, 'EXECUTE'));
  IF n > 0 THEN RAISE EXCEPTION 'portal or timer functions exposed to clients (%)', n; END IF;
  -- anonymous visitors cannot call any desk function
  SELECT count(*) INTO n FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname LIKE 'desk\_%' AND has_function_privilege('anon', p.oid, 'EXECUTE');
  IF n > 0 THEN RAISE EXCEPTION 'anon can execute % desk functions', n; END IF;
END $$;
