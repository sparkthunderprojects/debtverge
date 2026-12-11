-- Appointments, offline review needing a call before a payment increase, and plan-change rules. Always rolls back.
DO $$ DECLARE uid uuid; cid uuid; ap uuid; ap2 uuid; rv uuid; st text; n int; cur numeric; t timestamptz := now() + interval '2 days';
BEGIN
  SELECT dc.id, ou.user_id INTO cid, uid FROM debt_cases dc JOIN organization_users ou ON ou.organization_id = dc.organization_id WHERE dc.deleted_at IS NULL AND dc.assigned_to = ou.user_id LIMIT 1;
  PERFORM set_config('request.jwt.claim.sub', uid::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', uid, 'role','authenticated')::text, true);
  UPDATE debt_cases SET installment_amount = 200, payment_frequency = 'monthly', preferred_payment_day = '1', next_due_date = current_date + 5 WHERE id = cid;
  rv := dv_review_start(cid, current_date);
  BEGIN PERFORM dv_review_start(cid, current_date); RAISE EXCEPTION 'FAIL second open review'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  BEGIN PERFORM dv_review_complete(rv, NULL, 'done before findings'); RAISE EXCEPTION 'FAIL complete before findings'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  st := dv_review_record(rv, current_date - 1, 260, 'Statements show income up; budget supports more');
  IF st <> 'call_needed' THEN RAISE EXCEPTION 'FAIL expected call_needed got %', st; END IF;
  BEGIN PERFORM dv_review_complete(rv, true, 'agreed'); RAISE EXCEPTION 'FAIL completed without call'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  SELECT count(*) INTO n FROM case_tasks WHERE auto_key = 'review:' || rv || ':call'; IF n <> 1 THEN RAISE EXCEPTION 'FAIL call task %', n; END IF;
  ap := dv_appt_create(cid, 'annual_review_call', t, 30, uid, 'Discuss proposed increase', rv, false);
  IF (SELECT status FROM case_reviews WHERE id = rv) <> 'call_booked' THEN RAISE EXCEPTION 'FAIL not call_booked'; END IF;
  BEGIN PERFORM dv_appt_create(cid, 'general_call', t + interval '10 minutes', 30, uid, 'clash', NULL, false); RAISE EXCEPTION 'FAIL clash allowed'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  PERFORM dv_appt_create(cid, 'general_call', t + interval '10 minutes', 30, uid, 'forced', NULL, true);
  BEGIN PERFORM dv_appt_create(cid, 'general_call', now() - interval '2 days', 30, uid, 'past', NULL, true); RAISE EXCEPTION 'FAIL past'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  SELECT count(*) INTO n FROM dv_appts_mine(now(), now() + interval '5 days', false); IF n < 2 THEN RAISE EXCEPTION 'FAIL dashboard feed %', n; END IF;
  BEGIN PERFORM dv_review_complete(rv, true, 'agreed'); RAISE EXCEPTION 'FAIL completed with call only booked'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  PERFORM dv_appt_update(ap, 'complete', 'Client agreed to the new amount');
  BEGIN PERFORM dv_review_complete(rv, NULL, 'agreed'); RAISE EXCEPTION 'FAIL agreement not recorded'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  -- An increase with no review and weak note is refused
  BEGIN PERFORM dv_payment_plan_change(cid, 260, 'monthly', '1', current_date + 5, 'affordability_change', 'raising it because we can', NULL); RAISE EXCEPTION 'FAIL increase without agreement'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  PERFORM dv_review_complete(rv, true, 'Client agreed on the call');
  IF (SELECT status FROM case_reviews WHERE id = rv) <> 'completed' THEN RAISE EXCEPTION 'FAIL not completed'; END IF;
  SELECT count(*) INTO n FROM case_tasks WHERE auto_key IN ('review:' || rv || ':schedule', 'review:' || rv || ':next'); IF n <> 2 THEN RAISE EXCEPTION 'FAIL follow-up tasks %', n; END IF;
  PERFORM dv_payment_plan_change(cid, 260, 'monthly', '1', current_date + 5, 'annual_review', 'Agreed on call after review', rv);
  SELECT installment_amount INTO cur FROM debt_cases WHERE id = cid; IF cur <> 260 THEN RAISE EXCEPTION 'FAIL amount not applied'; END IF;
  -- A decrease needs only a reason and note
  PERFORM dv_payment_plan_change(cid, 150, 'monthly', '1', current_date + 5, 'affordability_change', 'Income dropped');
  SELECT count(*) INTO n FROM dv_payment_plan_history(cid); IF n <> 2 THEN RAISE EXCEPTION 'FAIL history %', n; END IF;
  -- No-answer closes after three tries
  ap2 := dv_appt_create(cid, 'welfare_call', now() + interval '3 days', 15, uid, 'check in', NULL, true);
  PERFORM dv_appt_update(ap2, 'no_answer', NULL); PERFORM dv_appt_update(ap2, 'no_answer', NULL); PERFORM dv_appt_update(ap2, 'no_answer', NULL);
  IF (SELECT status FROM case_appointments WHERE id = ap2) <> 'no_answer' THEN RAISE EXCEPTION 'FAIL no_answer close'; END IF;
  -- Outsider
  PERFORM set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role','authenticated')::text, true);
  BEGIN PERFORM dv_appt_create(cid, 'general_call', t, 30, uid, 'x', NULL, true); RAISE EXCEPTION 'FAIL outsider create'; EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
  BEGIN PERFORM dv_payment_plan_change(cid, 10, 'monthly', '1', current_date, 'other', 'outsider try', NULL); RAISE EXCEPTION 'FAIL outsider plan change'; EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
  SELECT count(*) INTO n FROM dv_appts_for_case(cid); IF n <> 0 THEN RAISE EXCEPTION 'FAIL outsider reads'; END IF;
  RAISE EXCEPTION 'PASS (rolled back)';
END $$;
