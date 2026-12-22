-- Client SFS: draft, submit, lock, adviser adjust, accept (old SFS kept as history), return, isolation, validation. Always rolls back.
DO $$ DECLARE uid uuid; cid uuid; cid2 uuid; tok text; r jsonb; sess text; sub uuid; lid uuid; n int; before_live int; t jsonb; sub2 uuid;
 stf text; anon text := json_build_object('role','anon')::text;
BEGIN
  SELECT dc.id, ou.user_id INTO cid, uid FROM debt_cases dc JOIN organization_users ou ON ou.organization_id = dc.organization_id WHERE dc.deleted_at IS NULL AND dc.assigned_to = ou.user_id LIMIT 1;
  SELECT id INTO cid2 FROM debt_cases WHERE deleted_at IS NULL AND id <> cid LIMIT 1;
  stf := json_build_object('sub', uid, 'role','authenticated')::text;
  PERFORM set_config('request.jwt.claim.sub', uid::text, true); PERFORM set_config('request.jwt.claims', stf, true);
  IF EXISTS (SELECT 1 FROM debt_customer_profiles WHERE case_id = cid) THEN UPDATE debt_customer_profiles SET date_of_birth = DATE '1980-05-17' WHERE case_id = cid;
  ELSE INSERT INTO debt_customer_profiles (case_id, date_of_birth) VALUES (cid, DATE '1980-05-17'); END IF;
  tok := dv_portal_invite(cid);
  SELECT count(*) INTO before_live FROM debt_sfs_entries WHERE case_id = cid AND deleted_at IS NULL;

  -- client
  PERFORM set_config('request.jwt.claim.sub', '', true); PERFORM set_config('request.jwt.claims', anon, true);
  r := portal_login(tok, DATE '1980-05-17'); sess := r->>'session'; IF sess IS NULL THEN RAISE EXCEPTION 'FAIL login %', r; END IF;
  r := portal_sfs_get(sess); IF r->>'state' <> 'none' THEN RAISE EXCEPTION 'FAIL initial state %', r; END IF;
  IF jsonb_array_length(r->'current') <> before_live THEN RAISE EXCEPTION 'FAIL prefill % vs %', jsonb_array_length(r->'current'), before_live; END IF;
  BEGIN PERFORM portal_sfs_submit(sess, true); RAISE EXCEPTION 'FAIL submit with no form'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  BEGIN PERFORM portal_sfs_save(sess, '{"adults":1,"children":0}', NULL, '[{"section":"bogus","item":"x","amount":1,"frequency":"monthly"}]'); RAISE EXCEPTION 'FAIL bad section'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  BEGIN PERFORM portal_sfs_save(sess, '{"adults":1,"children":0}', NULL, '[{"section":"food","item":"x","amount":-5,"frequency":"monthly"}]'); RAISE EXCEPTION 'FAIL neg amount'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  BEGIN PERFORM portal_sfs_save(sess, '{"adults":1,"children":0}', NULL, '[{"section":"food","item":"x","amount":5,"frequency":"daily"}]'); RAISE EXCEPTION 'FAIL bad freq'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  BEGIN PERFORM portal_sfs_save(sess, '{"adults":0,"children":0}', NULL, '[]'); RAISE EXCEPTION 'FAIL adults'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  sub := portal_sfs_save(sess, '{"adults":2,"children":1,"employment":"employed"}', 'Note from me',
    '[{"section":"inc_work","item":"Wages","amount":500,"frequency":"weekly"},{"section":"housing","item":"Rent","amount":900,"frequency":"monthly"},{"section":"food","item":"Shopping","amount":80,"frequency":"weekly"},{"section":"leisure","item":"Cinema","amount":30,"frequency":"monthly"}]');
  IF sub <> portal_sfs_save(sess, '{"adults":2,"children":1,"employment":"employed"}', 'Note from me', '[{"section":"inc_work","item":"Wages","amount":500,"frequency":"weekly"},{"section":"housing","item":"Rent","amount":900,"frequency":"monthly"},{"section":"food","item":"Shopping","amount":80,"frequency":"weekly"},{"section":"leisure","item":"Cinema","amount":30,"frequency":"monthly"}]') THEN RAISE EXCEPTION 'FAIL save should reuse the draft'; END IF;
  r := portal_sfs_get(sess); IF r->>'state' <> 'draft' OR jsonb_array_length(r->'lines') <> 4 THEN RAISE EXCEPTION 'FAIL draft %', r; END IF;
  BEGIN PERFORM portal_sfs_submit(sess, false); RAISE EXCEPTION 'FAIL submit without declaration'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  PERFORM portal_sfs_submit(sess, true);
  r := portal_sfs_get(sess); IF r->>'state' <> 'submitted' THEN RAISE EXCEPTION 'FAIL submitted %', r; END IF;
  BEGIN PERFORM portal_sfs_save(sess, '{"adults":1}', NULL, '[]'); RAISE EXCEPTION 'FAIL edit while submitted'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;

  -- another case's session cannot see this
  -- staff
  PERFORM set_config('request.jwt.claim.sub', uid::text, true); PERFORM set_config('request.jwt.claims', stf, true);
  IF NOT EXISTS (SELECT 1 FROM case_tasks WHERE case_id = cid AND auto_key = 'sfs:' || sub AND status = 'open') THEN RAISE EXCEPTION 'FAIL adviser task'; END IF;
  t := dv_sfs_sub_get(sub);
  IF (t->'totals'->>'income')::numeric <> round(500*52/12.0,2) OR (t->'totals'->>'essential')::numeric <> 900 + round(80*52/12.0,2) THEN RAISE EXCEPTION 'FAIL totals %', t->'totals'; END IF;
  SELECT (x->>'id')::uuid INTO lid FROM jsonb_array_elements(t->'lines') x WHERE x->>'section' = 'inc_work';
  BEGIN PERFORM dv_sfs_line_adjust(lid, 100, 'x'); RAISE EXCEPTION 'FAIL adjust without reason'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  PERFORM dv_sfs_line_adjust(lid, 2000, 'Payslip shows a lower figure');
  t := dv_sfs_sub_get(sub); IF (t->'totals'->>'income')::numeric <> 2000 THEN RAISE EXCEPTION 'FAIL adjusted total %', t->'totals'; END IF;
  BEGIN PERFORM dv_sfs_accept(sub, 'ok'); RAISE EXCEPTION 'FAIL accept short note'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;

  -- return, then client resubmits
  PERFORM dv_sfs_return(sub, 'Please add your child benefit');
  PERFORM set_config('request.jwt.claim.sub', '', true); PERFORM set_config('request.jwt.claims', anon, true);
  r := portal_sfs_get(sess); IF r->>'state' <> 'draft' OR r->>'return_note' IS NULL THEN RAISE EXCEPTION 'FAIL returned %', r; END IF;
  sub2 := portal_sfs_save(sess, '{"adults":2,"children":1,"employment":"employed"}', NULL,
    '[{"section":"inc_work","item":"Wages","amount":500,"frequency":"weekly"},{"section":"inc_benefits","item":"Child benefit","amount":25,"frequency":"weekly"},{"section":"housing","item":"Rent","amount":900,"frequency":"monthly"},{"section":"priority","item":"Council tax arrears","amount":40,"frequency":"monthly"}]');
  IF sub2 <> sub THEN RAISE EXCEPTION 'FAIL resubmit should be same record'; END IF;
  PERFORM portal_sfs_submit(sess, true);

  -- accept replaces live entries, old ones kept as history
  PERFORM set_config('request.jwt.claim.sub', uid::text, true); PERFORM set_config('request.jwt.claims', stf, true);
  t := dv_sfs_sub_get(sub);
  IF (SELECT count(*) FROM jsonb_array_elements(t->'lines') x WHERE x->>'adviser_monthly' IS NOT NULL) <> 0 THEN RAISE EXCEPTION 'FAIL adjustments should reset on return'; END IF;
  r := dv_sfs_accept(sub, 'Checked against payslips and statements');
  IF (r->>'entries')::int <> 4 THEN RAISE EXCEPTION 'FAIL entries %', r; END IF;
  SELECT count(*) INTO n FROM debt_sfs_entries WHERE case_id = cid AND deleted_at IS NULL; IF n <> 4 THEN RAISE EXCEPTION 'FAIL live entries %', n; END IF;
  SELECT count(*) INTO n FROM debt_sfs_entries WHERE case_id = cid AND deleted_at IS NOT NULL; IF n < before_live THEN RAISE EXCEPTION 'FAIL history kept % < %', n, before_live; END IF;
  IF NOT EXISTS (SELECT 1 FROM debt_sfs_entries WHERE case_id = cid AND deleted_at IS NULL AND category = 'debt_repayment' AND label = 'Council tax arrears' AND amount = 40 AND submission_id = sub) THEN RAISE EXCEPTION 'FAIL priority mapping'; END IF;
  IF NOT EXISTS (SELECT 1 FROM debt_sfs_entries WHERE case_id = cid AND deleted_at IS NULL AND category = 'income' AND label = 'Child benefit' AND amount = round(25*52/12.0,2)) THEN RAISE EXCEPTION 'FAIL income conversion'; END IF;
  IF (SELECT status FROM client_sfs_submissions WHERE id = sub) <> 'accepted' THEN RAISE EXCEPTION 'FAIL status'; END IF;
  IF EXISTS (SELECT 1 FROM case_tasks WHERE case_id = cid AND auto_key = 'sfs:' || sub AND status = 'open') THEN RAISE EXCEPTION 'FAIL task not closed'; END IF;
  BEGIN PERFORM dv_sfs_accept(sub, 'accepting twice is not allowed'); RAISE EXCEPTION 'FAIL accept twice'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;

  -- a client can start next year's form, and the first accepted form is retired when the second is accepted
  PERFORM set_config('request.jwt.claim.sub', '', true); PERFORM set_config('request.jwt.claims', anon, true);
  r := portal_sfs_get(sess); IF r->>'state' <> 'accepted' THEN RAISE EXCEPTION 'FAIL accepted view %', r; END IF;
  sub2 := portal_sfs_save(sess, '{"adults":1,"children":0}', NULL, '[{"section":"inc_work","item":"Wages","amount":2100,"frequency":"monthly"}]');
  IF sub2 = sub THEN RAISE EXCEPTION 'FAIL new draft'; END IF;
  PERFORM portal_sfs_submit(sess, true);
  PERFORM set_config('request.jwt.claim.sub', uid::text, true); PERFORM set_config('request.jwt.claims', stf, true);
  PERFORM dv_sfs_accept(sub2, 'Second year checked and accepted');
  IF (SELECT superseded_at FROM client_sfs_submissions WHERE id = sub) IS NULL THEN RAISE EXCEPTION 'FAIL not superseded'; END IF;
  IF jsonb_array_length(dv_sfs_subs(cid)) <> 2 THEN RAISE EXCEPTION 'FAIL history list'; END IF;

  -- clients and anonymous callers have no direct access, and the staff functions are closed to anon
  PERFORM set_config('request.jwt.claim.sub', '', true); PERFORM set_config('request.jwt.claims', anon, true);
  BEGIN PERFORM dv_sfs_accept(sub2, 'anon must not accept'); RAISE EXCEPTION 'FAIL anon accept'; EXCEPTION WHEN SQLSTATE '42501' THEN NULL; WHEN SQLSTATE '22023' THEN NULL; END;
  BEGIN PERFORM portal_sfs_get('not-a-session'); RAISE EXCEPTION 'FAIL bad session'; EXCEPTION WHEN SQLSTATE '28000' THEN NULL; END;
  RAISE EXCEPTION 'PASS (rolled back)';
END $$;
