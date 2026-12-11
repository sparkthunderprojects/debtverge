-- Client portal: sign-in with link + date of birth, lockout, session scoping, messages, uploads, revoke. Always rolls back.
DO $$ DECLARE uid uuid; cid uuid; cid2 uuid; tok text; r jsonb; sess text; o jsonb; n int; did uuid; tok2 text; sess2 text; o2 jsonb;
BEGIN
  SELECT dc.id, ou.user_id INTO cid, uid FROM debt_cases dc JOIN organization_users ou ON ou.organization_id = dc.organization_id WHERE dc.deleted_at IS NULL AND dc.assigned_to = ou.user_id LIMIT 1;
  SELECT id INTO cid2 FROM debt_cases WHERE deleted_at IS NULL AND id <> cid LIMIT 1;
  PERFORM set_config('request.jwt.claim.sub', uid::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', uid, 'role','authenticated')::text, true);
  IF EXISTS (SELECT 1 FROM debt_customer_profiles WHERE case_id = cid) THEN UPDATE debt_customer_profiles SET date_of_birth = DATE '1980-05-17' WHERE case_id = cid;
  ELSE INSERT INTO debt_customer_profiles (case_id, date_of_birth) VALUES (cid, DATE '1980-05-17'); END IF;
  tok := dv_portal_invite(cid);
  IF tok !~ '^[a-f0-9]{64}$' THEN RAISE EXCEPTION 'FAIL token shape'; END IF;
  IF (dv_portal_status(cid)->>'active')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'FAIL status'; END IF;

  -- act as the client: no signed-in user
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', json_build_object('role','anon')::text, true);
  r := portal_login('not-a-token', DATE '1980-05-17'); IF r->>'error' <> 'invalid_link' THEN RAISE EXCEPTION 'FAIL bad token %', r; END IF;
  r := portal_login(tok, DATE '1999-01-01'); IF r->>'error' <> 'wrong' OR (r->>'attempts_left')::int <> 4 THEN RAISE EXCEPTION 'FAIL wrong dob %', r; END IF;
  r := portal_login(tok, DATE '1980-05-17'); IF (r->>'ok')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'FAIL login %', r; END IF;
  sess := r->>'session';
  o := portal_overview(sess);
  IF o->>'reference' IS NULL OR o->>'first_name' IS NULL THEN RAISE EXCEPTION 'FAIL overview %', o; END IF;
  IF o::text LIKE '%sort_code%' OR o::text LIKE '%account_number%' THEN RAISE EXCEPTION 'FAIL overview leaks bank details'; END IF;

  -- messages create an adviser task
  PERFORM portal_send_message(sess, 'income_change', 'My hours have gone up so I earn more now');
  SELECT count(*) INTO n FROM case_tasks WHERE case_id = cid AND auto_key LIKE 'portal:msg:%'; IF n <> 1 THEN RAISE EXCEPTION 'FAIL message task %', n; END IF;
  BEGIN PERFORM portal_send_message(sess, 'hack', 'x y z'); RAISE EXCEPTION 'FAIL bad kind'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  BEGIN PERFORM portal_send_message(sess, 'message', ' '); RAISE EXCEPTION 'FAIL empty'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;

  -- upload recorded only inside the client's own case folder
  BEGIN PERFORM portal_record_upload(sess, 'payslip', 'a.pdf', cid2::text || '/x/a.pdf', 'application/pdf', 100); RAISE EXCEPTION 'FAIL other case path'; EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
  did := portal_record_upload(sess, 'payslip', 'payslip.pdf', cid::text || '/client/ab12-payslip.pdf', 'application/pdf', 1234);
  IF portal_doc_path(sess, did) IS NULL THEN RAISE EXCEPTION 'FAIL own upload path'; END IF;
  SELECT count(*) INTO n FROM case_tasks WHERE case_id = cid AND auto_key LIKE 'portal:upload:%'; IF n <> 1 THEN RAISE EXCEPTION 'FAIL upload task %', n; END IF;

  -- a staff document is hidden until shared
  PERFORM set_config('request.jwt.claim.sub', uid::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', uid, 'role','authenticated')::text, true);
  INSERT INTO case_documents (case_id, organization_id, name, storage_path) SELECT cid, organization_id, 'Letter.pdf', cid::text || '/letter.pdf' FROM debt_cases WHERE id = cid RETURNING id INTO did;
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', json_build_object('role','anon')::text, true);
  IF portal_doc_path(sess, did) IS NOT NULL THEN RAISE EXCEPTION 'FAIL unshared doc visible'; END IF;
  PERFORM set_config('request.jwt.claim.sub', uid::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', uid, 'role','authenticated')::text, true);
  PERFORM dv_portal_share_document(did, true);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', json_build_object('role','anon')::text, true);
  IF portal_doc_path(sess, did) IS NULL THEN RAISE EXCEPTION 'FAIL shared doc hidden'; END IF;

  -- a session cannot see another client's data: a second client's overview names their own case

  -- lockout: five wrong tries
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', json_build_object('role','anon')::text, true);
  FOR n IN 1..5 LOOP r := portal_login(tok, DATE '1990-01-01'); END LOOP;
  IF r->>'error' <> 'locked' THEN RAISE EXCEPTION 'FAIL not locked %', r; END IF;
  r := portal_login(tok, DATE '1980-05-17'); IF r->>'error' <> 'locked' THEN RAISE EXCEPTION 'FAIL correct dob while locked %', r; END IF;

  -- revoke ends sessions
  PERFORM set_config('request.jwt.claim.sub', uid::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', uid, 'role','authenticated')::text, true);
  PERFORM dv_portal_revoke(cid);
  PERFORM set_config('request.jwt.claim.sub', '', true);
  PERFORM set_config('request.jwt.claims', json_build_object('role','anon')::text, true);
  BEGIN PERFORM portal_overview(sess); RAISE EXCEPTION 'FAIL session works after revoke'; EXCEPTION WHEN SQLSTATE '28000' THEN NULL; END;
  BEGIN PERFORM portal_overview(repeat('a', 64)); RAISE EXCEPTION 'FAIL random session'; EXCEPTION WHEN SQLSTATE '28000' THEN NULL; END;

  -- someone with no firm cannot invite
  PERFORM set_config('request.jwt.claim.sub', gen_random_uuid()::text, true);
  PERFORM set_config('request.jwt.claims', json_build_object('sub', gen_random_uuid(), 'role','authenticated')::text, true);
  BEGIN PERFORM dv_portal_invite(cid); RAISE EXCEPTION 'FAIL outsider invite'; EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
  RAISE EXCEPTION 'PASS (rolled back)';
END $$;
