-- Review outcomes with follow-through, no-answer counting, overdue reviews, reminder queue, client confirm/rearrange link. Always rolls back.
DO $$ DECLARE uid uuid; cid uuid; o uuid; rid uuid; ap uuid; ap2 uuid; t timestamptz; n int; j jsonb; inst numeric; tok text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); hr int; rem int; st text;
BEGIN
  SELECT dc.id, ou.user_id, dc.organization_id, dc.installment_amount INTO cid, uid, o, inst FROM debt_cases dc JOIN organization_users ou ON ou.organization_id = dc.organization_id
   WHERE dc.deleted_at IS NULL AND dc.assigned_to = ou.user_id AND dc.installment_amount IS NOT NULL AND NOT EXISTS (SELECT 1 FROM case_reviews r WHERE r.case_id = dc.id AND r.status NOT IN ('completed','cancelled')) LIMIT 1;
  IF cid IS NULL THEN RAISE EXCEPTION 'FAIL no usable case'; END IF;
  PERFORM set_config('request.jwt.claim.sub', uid::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', uid, 'role','authenticated')::text, true);
  t := date_trunc('hour', now()) + interval '3 days 2 hours';

  -- A: client agreed to an increase
  rid := dv_review_start(cid, current_date);
  PERFORM dv_review_record(rid, current_date, inst + 50, 'Statements show spare income each month');
  ap := dv_appt_create(cid, 'annual_review_call', t, 30, uid, 'Annual review call', rid, true);
  BEGIN PERFORM dv_appt_outcome(ap, 'no_change', 'Spoke to the client about it', 20, NULL); RAISE EXCEPTION 'FAIL no_change allowed on increase'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  BEGIN PERFORM dv_appt_outcome(ap, 'increase_agreed', 'abc', 20, NULL); RAISE EXCEPTION 'FAIL short note allowed'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  j := dv_appt_outcome(ap, 'increase_agreed', 'Client agreed to the higher payment on the call', 22, 7);
  IF j->>'review' <> 'completed' THEN RAISE EXCEPTION 'FAIL review result %', j; END IF;
  IF (SELECT status FROM case_reviews WHERE id = rid) <> 'completed' OR (SELECT client_agreed FROM case_reviews WHERE id = rid) IS NOT TRUE THEN RAISE EXCEPTION 'FAIL review not completed/agreed'; END IF;
  IF (SELECT status || outcome || actual_minutes::text FROM case_appointments WHERE id = ap) <> 'completedincrease_agreed22' THEN RAISE EXCEPTION 'FAIL appointment fields'; END IF;
  SELECT count(*) INTO n FROM case_tasks WHERE case_id = cid AND auto_key IN ('review:' || rid || ':schedule', 'review:' || rid || ':next', 'appt:' || ap || ':confirm', 'appt:' || ap || ':followup'); IF n <> 4 THEN RAISE EXCEPTION 'FAIL follow-up tasks %', n; END IF;
  IF NOT EXISTS (SELECT 1 FROM case_notes WHERE case_id = cid AND outcome = 'Client agreed to a higher payment') THEN RAISE EXCEPTION 'FAIL case note'; END IF;
  BEGIN PERFORM dv_appt_outcome(ap, 'other', 'closing twice is not allowed', NULL, NULL); RAISE EXCEPTION 'FAIL closed twice'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;

  -- B: no change
  rid := dv_review_start(cid, current_date);
  PERFORM dv_review_record(rid, current_date, inst, 'Nothing has changed in the budget');
  ap := dv_appt_create(cid, 'annual_review_call', t + interval '1 hour', 30, uid, 'Annual review call', rid, true);
  j := dv_appt_outcome(ap, 'no_change', 'Confirmed nothing has changed for the client', NULL, NULL);
  IF j->>'review' <> 'completed' OR (SELECT status FROM case_reviews WHERE id = rid) <> 'completed' THEN RAISE EXCEPTION 'FAIL no_change %', j; END IF;

  -- C: circumstances changed reopens the review sooner
  rid := dv_review_start(cid, current_date + 60);
  PERFORM dv_review_record(rid, current_date, inst + 30, 'Looks like the payment can rise');
  ap := dv_appt_create(cid, 'annual_review_call', t + interval '2 hours', 30, uid, 'Annual review call', rid, true);
  j := dv_appt_outcome(ap, 'circumstances_changed', 'Client has lost some hours at work', NULL, NULL);
  SELECT status INTO st FROM case_reviews WHERE id = rid;
  IF j->>'review' <> 'open' OR st <> 'due' OR (SELECT due_on FROM case_reviews WHERE id = rid) > current_date + 14 OR (SELECT proposed_payment FROM case_reviews WHERE id = rid) IS NOT NULL THEN RAISE EXCEPTION 'FAIL circumstances % %', j, st; END IF;
  IF NOT EXISTS (SELECT 1 FROM case_tasks WHERE case_id = cid AND auto_key = 'appt:' || ap || ':recheck') THEN RAISE EXCEPTION 'FAIL recheck task'; END IF;

  -- D: client declined the increase
  PERFORM dv_review_record(rid, current_date, inst + 40, 'Income recovered, payment can rise');
  ap := dv_appt_create(cid, 'annual_review_call', t + interval '3 hours', 30, uid, 'Annual review call', rid, true);
  j := dv_appt_outcome(ap, 'increase_declined', 'Client declined the higher payment', NULL, NULL);
  IF (SELECT client_agreed FROM case_reviews WHERE id = rid) IS DISTINCT FROM false OR (SELECT status FROM case_reviews WHERE id = rid) <> 'completed' THEN RAISE EXCEPTION 'FAIL declined'; END IF;

  -- E: three unanswered calls
  ap := dv_appt_create(cid, 'general_call', t + interval '4 hours', 30, uid, 'Welfare call', NULL, true);
  j := dv_appt_no_answer(ap, NULL); IF (j->>'attempts')::int <> 1 OR (j->>'closed')::boolean THEN RAISE EXCEPTION 'FAIL attempt 1 %', j; END IF;
  j := dv_appt_no_answer(ap, 'voicemail'); IF (j->>'attempts')::int <> 2 OR (j->>'closed')::boolean THEN RAISE EXCEPTION 'FAIL attempt 2 %', j; END IF;
  j := dv_appt_no_answer(ap, NULL); IF (j->>'attempts')::int <> 3 OR NOT (j->>'closed')::boolean THEN RAISE EXCEPTION 'FAIL attempt 3 %', j; END IF;
  IF NOT EXISTS (SELECT 1 FROM case_tasks WHERE case_id = cid AND auto_key = 'appt:' || ap || ':noanswer') THEN RAISE EXCEPTION 'FAIL noanswer task'; END IF;
  SELECT count(*) INTO n FROM case_notes WHERE case_id = cid AND outcome = 'No answer'; IF n < 3 THEN RAISE EXCEPTION 'FAIL no-answer notes %', n; END IF;

  -- F: overdue reviews
  rid := dv_review_start(cid, current_date - 10);
  IF NOT EXISTS (SELECT 1 FROM dv_reviews_overdue() x WHERE x.id = rid AND x.days_overdue = 10) THEN RAISE EXCEPTION 'FAIL overdue list'; END IF;

  -- G: reminders and the client's link
  UPDATE debt_customer_profiles SET primary_email = 'nobody@example.invalid', mobile_phone = '07000000000' WHERE case_id = cid;
  ap2 := dv_appt_create(cid, 'annual_review_call', now() + interval '20 hours', 30, uid, 'Annual review call', rid, true);
  hr := extract(hour FROM (now() AT TIME ZONE 'Europe/London'))::int;
  IF hr >= 9 AND hr < 19 THEN
    n := dv_queue_appt_reminders();
    IF NOT EXISTS (SELECT 1 FROM comms_outbox WHERE appointment_id = ap2 AND trigger = 'reminder' AND channel = 'email' AND status = 'queued' AND body LIKE '%https://app.debtverge.com/appt/%') THEN RAISE EXCEPTION 'FAIL reminder not queued'; END IF;
    IF dv_queue_appt_reminders() <> 0 AND EXISTS (SELECT 1 FROM comms_outbox WHERE appointment_id = ap2 GROUP BY appointment_id HAVING count(*) > 1) THEN RAISE EXCEPTION 'FAIL reminder duplicated'; END IF;
  END IF;
  UPDATE case_appointments SET link_hash = portal_hash(tok) WHERE id = ap2;
  j := appt_link_view(tok); IF j->>'state' <> 'ok' OR j ? 'case_number' OR j ? 'full_name' THEN RAISE EXCEPTION 'FAIL link view %', j; END IF;
  IF appt_link_view('nonsense')->>'state' <> 'gone' THEN RAISE EXCEPTION 'FAIL bad token view'; END IF;
  BEGIN PERFORM appt_link_respond(replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''), 'confirm', NULL); RAISE EXCEPTION 'FAIL unknown token'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  PERFORM appt_link_respond(tok, 'confirm', NULL);
  IF (SELECT client_response FROM case_appointments WHERE id = ap2) <> 'confirmed' THEN RAISE EXCEPTION 'FAIL confirm'; END IF;
  PERFORM appt_link_respond(tok, 'rearrange', 'Can we do Friday morning instead?');
  IF NOT EXISTS (SELECT 1 FROM case_tasks WHERE case_id = cid AND auto_key LIKE 'appt:' || ap2 || ':rearrange:%' AND notes = 'Can we do Friday morning instead?') THEN RAISE EXCEPTION 'FAIL rearrange task'; END IF;
  IF NOT EXISTS (SELECT 1 FROM dv_calendar(now(), now() + interval '2 days') x WHERE x.id = ap2 AND x.client_response = 'rearrange' AND x.client_note LIKE 'Can we do%') THEN RAISE EXCEPTION 'FAIL calendar response'; END IF;
  BEGIN PERFORM appt_link_respond(tok, 'confirm', repeat('x', 600)); RAISE EXCEPTION 'FAIL long note'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  -- moving it clears the answer and cancels an unsent reminder
  INSERT INTO comms_outbox (organization_id, case_id, channel, to_address, subject, body, trigger, created_by, appointment_id) VALUES (o, cid, 'email', 'nobody@example.invalid', 's', 'b', 'reminder', NULL, ap2);
  PERFORM dv_appt_move(ap2, now() + interval '40 hours', NULL, true);
  IF (SELECT client_response FROM case_appointments WHERE id = ap2) IS NOT NULL OR (SELECT link_hash FROM case_appointments WHERE id = ap2) IS NOT NULL OR (SELECT reminder_queued_at FROM case_appointments WHERE id = ap2) IS NOT NULL THEN RAISE EXCEPTION 'FAIL reset on move'; END IF;
  IF EXISTS (SELECT 1 FROM comms_outbox WHERE appointment_id = ap2 AND status = 'queued') THEN RAISE EXCEPTION 'FAIL queued reminder not cancelled'; END IF;
  IF appt_link_view(tok)->>'state' <> 'gone' THEN RAISE EXCEPTION 'FAIL old link after move'; END IF;
  PERFORM dv_appt_update(ap2, 'cancel', 'test cleanup');
  UPDATE case_appointments SET link_hash = portal_hash(tok) WHERE id = ap2;
  BEGIN PERFORM appt_link_respond(tok, 'confirm', NULL); RAISE EXCEPTION 'FAIL answered a cancelled appointment'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;

  -- H: outsiders cannot use the staff functions
  PERFORM set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role','authenticated')::text, true);
  BEGIN PERFORM dv_appt_outcome(ap2, 'other', 'outsider attempt here', NULL, NULL); RAISE EXCEPTION 'FAIL outsider outcome'; EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
  BEGIN PERFORM dv_reviews_overdue(); RAISE EXCEPTION 'FAIL outsider overdue'; EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
  RAISE EXCEPTION 'PASS (rolled back)';
END $$;
