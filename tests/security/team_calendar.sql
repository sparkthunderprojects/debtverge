-- Team calendar: working hours, time off, clashes, reassigning, team feed, outsiders. Always rolls back.
DO $$ DECLARE uid uuid; uid2 uuid; cid uuid; o uuid; ap uuid; t timestamptz; n int; j jsonb; wd int;
BEGIN
  SELECT dc.id, ou.user_id, dc.organization_id INTO cid, uid, o FROM debt_cases dc JOIN organization_users ou ON ou.organization_id = dc.organization_id WHERE dc.deleted_at IS NULL AND dc.assigned_to = ou.user_id LIMIT 1;
  SELECT user_id INTO uid2 FROM organization_users WHERE organization_id = o AND user_id <> uid LIMIT 1;
  PERFORM set_config('request.jwt.claim.sub', uid::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', uid, 'role','authenticated')::text, true);
  t := ((date_trunc('week', now() AT TIME ZONE 'Europe/London') + interval '16 days' + interval '10 hours') AT TIME ZONE 'Europe/London');
  wd := extract(isodow FROM (t AT TIME ZONE 'Europe/London'))::int;
  ap := dv_appt_create(cid, 'annual_review_call', t, 30, uid, 'Annual review call', NULL, false);
  PERFORM dv_appt_update(ap, 'cancel', 'test cleanup');
  BEGIN PERFORM dv_hours_save(uid, '[{"weekday":1,"start":"09:00","end":"12:00"},{"weekday":1,"start":"11:00","end":"13:00"}]'::jsonb); RAISE EXCEPTION 'FAIL overlap'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  PERFORM dv_hours_save(uid, jsonb_build_array(jsonb_build_object('weekday',wd,'start','09:00','end','12:00')));
  ap := dv_appt_create(cid, 'annual_review_call', t, 30, uid, 'Annual review call', NULL, false);
  BEGIN PERFORM dv_appt_create(cid, 'general_call', t + interval '5 hours', 30, uid, 'afternoon', NULL, false); RAISE EXCEPTION 'FAIL outside hours allowed'; EXCEPTION WHEN SQLSTATE '22023' THEN IF SQLERRM NOT LIKE 'OUTSIDE_HOURS%' THEN RAISE EXCEPTION 'FAIL wrong msg %', SQLERRM; END IF; END;
  PERFORM dv_appt_create(cid, 'general_call', t + interval '5 hours', 30, uid, 'afternoon', NULL, true);
  BEGIN PERFORM dv_appt_create(cid, 'general_call', t + interval '10 minutes', 30, uid, 'clash', NULL, false); RAISE EXCEPTION 'FAIL clash allowed'; EXCEPTION WHEN SQLSTATE '22023' THEN IF SQLERRM NOT LIKE 'CLASH%' THEN RAISE EXCEPTION 'FAIL clash msg %', SQLERRM; END IF; END;
  n := dv_time_off_add(uid, (t AT TIME ZONE 'Europe/London')::date, (t AT TIME ZONE 'Europe/London')::date, 'Holiday');
  IF n < 2 THEN RAISE EXCEPTION 'FAIL affected count %', n; END IF;
  BEGIN PERFORM dv_appt_create(cid, 'general_call', t + interval '1 hour', 30, uid, 'away', NULL, false); RAISE EXCEPTION 'FAIL away allowed'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  IF uid2 IS NOT NULL THEN
    PERFORM dv_appt_move(ap, t, uid2, false);
    IF (SELECT assigned_to FROM case_appointments WHERE id = ap) <> uid2 THEN RAISE EXCEPTION 'FAIL not reassigned'; END IF;
    SELECT count(*) INTO n FROM case_tasks WHERE case_id = cid AND auto_key LIKE 'appt:' || ap || ':handed:%'; IF n <> 1 THEN RAISE EXCEPTION 'FAIL handed task %', n; END IF;
    PERFORM set_config('request.jwt.claim.sub', uid2::text, true);
    PERFORM set_config('request.jwt.claims', json_build_object('sub', uid2, 'role','authenticated')::text, true);
    IF NOT dv_is_manager(o) THEN BEGIN PERFORM dv_hours_save(uid, '[]'::jsonb); RAISE EXCEPTION 'FAIL changed others hours'; EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END; END IF;
    j := dv_team_hours(); IF jsonb_array_length(j->'members') < 2 THEN RAISE EXCEPTION 'FAIL team'; END IF;
  END IF;
  SELECT count(*) INTO n FROM dv_calendar(t - interval '1 day', t + interval '2 days'); IF n < 1 THEN RAISE EXCEPTION 'FAIL calendar %', n; END IF;
  PERFORM set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role','authenticated')::text, true);
  BEGIN PERFORM dv_calendar(now(), now() + interval '1 day'); RAISE EXCEPTION 'FAIL outsider calendar'; EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
  RAISE EXCEPTION 'PASS (rolled back)';
END $$;
