-- DeskVerge: closed to direct access, and every function checks licence and role.
-- Run against a database with the deskverge migration applied.
DO $$
DECLARE t text; n int;
BEGIN
  FOREACH t IN ARRAY ARRAY['desk_counters','desk_contacts','desk_groups','desk_group_members','desk_statuses','desk_tickets','desk_messages','desk_views','desk_forms','desk_settings','desk_rules','desk_replies','desk_fields','desk_categories','desk_articles','desk_agents','desk_attachments'] LOOP
    IF NOT (SELECT relrowsecurity FROM pg_class WHERE oid = ('public.' || t)::regclass) THEN RAISE EXCEPTION 'row security off on %', t; END IF;
    IF has_table_privilege('authenticated', 'public.' || t, 'SELECT') OR has_table_privilege('anon', 'public.' || t, 'SELECT') THEN RAISE EXCEPTION 'client can read %', t; END IF;
  END LOOP;
  -- the public intake functions are not callable from the browser
  IF has_function_privilege('anon', 'public.desk_intake(text,text,text,text,text)', 'EXECUTE')
     OR has_function_privilege('authenticated', 'public.desk_intake(text,text,text,text,text)', 'EXECUTE') THEN RAISE EXCEPTION 'desk_intake exposed'; END IF;
  -- the public help centre functions are for the service role only
  SELECT count(*) INTO n FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND (p.proname LIKE 'desk\_portal\_%' OR p.proname LIKE 'desk\_chat\_%' OR p.proname LIKE 'desk\_mail\_pull' OR p.proname IN ('desk_run_timers','desk_pick_agent','desk_apply_rules','desk_inbound','desk_work_deadline','desk_mail_done','desk_mail_secret_ok','desk_complaint_scan','desk_complaint_apply','desk_complaint_trigger'))
    AND (has_function_privilege('anon', p.oid, 'EXECUTE') OR has_function_privilege('authenticated', p.oid, 'EXECUTE'));
  IF n > 0 THEN RAISE EXCEPTION 'portal or timer functions exposed to clients (%)', n; END IF;
  -- the client link functions are for signed-in people only, never anon
  SELECT count(*) INTO n FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace
    AND p.proname IN ('core_find_client','desk_ticket_client','desk_contact_link','core_client_helpdesk','core_case_helpdesk','desk_complaint_to_debtverge','desk_complaint_set')
    AND has_function_privilege('anon', p.oid, 'EXECUTE');
  IF n > 0 THEN RAISE EXCEPTION 'client link functions exposed to anon (%)', n; END IF;
  IF has_function_privilege('authenticated', 'public.core_debt_available(uuid)', 'EXECUTE') OR has_function_privilege('authenticated', 'public.core_client_brief(uuid)', 'EXECUTE') THEN RAISE EXCEPTION 'link helpers exposed'; END IF;
  -- but the staff-facing chat, brand and attachment functions are not public either
  IF has_function_privilege('anon', 'public.desk_chat_start(text,text,text,text)', 'EXECUTE') THEN RAISE EXCEPTION 'chat start exposed'; END IF;
  -- the attachment bucket is private and limited
  IF NOT EXISTS (SELECT 1 FROM storage.buckets WHERE id = 'desk-files' AND public = false AND file_size_limit <= 10485760 AND allowed_mime_types IS NOT NULL) THEN RAISE EXCEPTION 'desk-files bucket is not private and limited'; END IF;
  IF public.desk_file_ok('not/a/path', 'view') THEN RAISE EXCEPTION 'desk_file_ok accepts a bad path'; END IF;
  -- the mail secret is not readable by clients
  IF has_function_privilege('authenticated', 'public.desk_mail_secret_ok(text)', 'EXECUTE') THEN RAISE EXCEPTION 'mail secret check exposed'; END IF;
  -- anonymous visitors cannot call any desk function
  SELECT count(*) INTO n FROM pg_proc p WHERE p.pronamespace = 'public'::regnamespace AND p.proname LIKE 'desk\_%' AND has_function_privilege('anon', p.oid, 'EXECUTE');
  IF n > 0 THEN RAISE EXCEPTION 'anon can execute % desk functions', n; END IF;
END $$;
