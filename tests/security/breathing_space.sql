-- Breathing space: start, dates, tasks, duplicate refusal, end, outsider refusal. Always rolls back.
DO $$ DECLARE uid uuid; cid uuid; bid uuid; r record; n int;
BEGIN
  SELECT ou.user_id, dc.id INTO uid, cid FROM debt_cases dc JOIN organization_users ou ON ou.organization_id = dc.organization_id WHERE dc.deleted_at IS NULL AND dc.assigned_to = ou.user_id LIMIT 1;
  PERFORM set_config('request.jwt.claim.sub', uid::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', uid, 'role','authenticated')::text, true);
  bid := dv_breathing_space_start(cid, 'standard', current_date - 3, 'BS-TEST', 'test');
  SELECT * INTO r FROM case_breathing_space WHERE id = bid;
  IF r.starts_on <> current_date - 2 OR r.ends_on <> current_date - 2 + 59 THEN RAISE EXCEPTION 'FAIL dates'; END IF;
  SELECT count(*) INTO n FROM case_tasks WHERE auto_key LIKE 'bs:' || bid || ':%' AND status='open'; IF n <> 3 THEN RAISE EXCEPTION 'FAIL tasks %', n; END IF;
  BEGIN PERFORM dv_breathing_space_start(cid, 'standard', current_date, NULL, NULL); RAISE EXCEPTION 'FAIL duplicate allowed'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  BEGIN PERFORM dv_breathing_space_end(bid, 'other', NULL, NULL); RAISE EXCEPTION 'FAIL other without note'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  PERFORM dv_breathing_space_end(bid, 'entered_solution', NULL, NULL);
  SELECT count(*) INTO n FROM case_tasks WHERE auto_key LIKE 'bs:' || bid || ':%' AND status='open'; IF n <> 1 THEN RAISE EXCEPTION 'FAIL tasks after end %', n; END IF;
  bid := dv_breathing_space_start(cid, 'standard', current_date, NULL, NULL);
  PERFORM dv_breathing_space_end(bid, 'cancelled_by_adviser', NULL, NULL);  -- ending on the day it was registered must work
  PERFORM set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role','authenticated')::text, true);
  BEGIN PERFORM dv_breathing_space_start(cid, 'standard', current_date, NULL, NULL); RAISE EXCEPTION 'FAIL outsider allowed'; EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
  SELECT count(*) INTO n FROM dv_breathing_space_for_case(cid); IF n <> 0 THEN RAISE EXCEPTION 'FAIL outsider reads'; END IF;
  RAISE EXCEPTION 'PASS (rolled back)';
END $$;
