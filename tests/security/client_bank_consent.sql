-- Open banking consent: accept, status on the case, renew, withdraw, expiry, isolation. Always rolls back.
DO $$ DECLARE uid uuid; cid uuid; tok text; r jsonb; sess text; stf text; anon text := json_build_object('role','anon')::text; n int;
BEGIN
  SELECT dc.id, ou.user_id INTO cid, uid FROM debt_cases dc JOIN organization_users ou ON ou.organization_id = dc.organization_id WHERE dc.deleted_at IS NULL AND dc.assigned_to = ou.user_id LIMIT 1;
  stf := json_build_object('sub', uid, 'role','authenticated')::text;
  PERFORM set_config('request.jwt.claim.sub', uid::text, true); PERFORM set_config('request.jwt.claims', stf, true);
  IF EXISTS (SELECT 1 FROM debt_customer_profiles WHERE case_id = cid) THEN UPDATE debt_customer_profiles SET date_of_birth = DATE '1980-05-17' WHERE case_id = cid;
  ELSE INSERT INTO debt_customer_profiles (case_id, date_of_birth) VALUES (cid, DATE '1980-05-17'); END IF;
  tok := dv_portal_invite(cid);
  PERFORM set_config('request.jwt.claim.sub', '', true); PERFORM set_config('request.jwt.claims', anon, true);
  sess := portal_login(tok, DATE '1980-05-17')->>'session';
  r := portal_bank_get(sess); IF r->>'state' <> 'none' THEN RAISE EXCEPTION 'FAIL initial %', r; END IF;
  BEGIN PERFORM portal_bank_accept(sess, false, 'Monzo'); RAISE EXCEPTION 'FAIL accepted without tick'; EXCEPTION WHEN SQLSTATE '22023' THEN NULL; END;
  r := portal_bank_accept(sess, true, 'Monzo');
  IF r->>'state' <> 'accepted' OR (r->>'days_left')::int NOT BETWEEN 89 AND 90 THEN RAISE EXCEPTION 'FAIL accept %', r; END IF;
  r := portal_bank_accept(sess, true, 'Monzo');   -- renew: old one is closed, one live consent only
  SELECT count(*) INTO n FROM client_bank_consents WHERE case_id = cid AND status = 'accepted'; IF n <> 1 THEN RAISE EXCEPTION 'FAIL one live %', n; END IF;
  SELECT count(*) INTO n FROM client_bank_consents WHERE case_id = cid; IF n <> 2 THEN RAISE EXCEPTION 'FAIL history %', n; END IF;
  PERFORM set_config('request.jwt.claim.sub', uid::text, true); PERFORM set_config('request.jwt.claims', stf, true);
  r := dv_bank_consents(cid); IF r->'current'->>'state' <> 'accepted' OR jsonb_array_length(r->'history') <> 2 THEN RAISE EXCEPTION 'FAIL staff view %', r; END IF;
  UPDATE client_bank_consents SET expires_at = now() - interval '1 day' WHERE case_id = cid AND status = 'accepted';
  IF dv_bank_consents(cid)->'current'->>'state' <> 'expired' THEN RAISE EXCEPTION 'FAIL expiry'; END IF;
  PERFORM set_config('request.jwt.claim.sub', '', true); PERFORM set_config('request.jwt.claims', anon, true);
  r := portal_bank_accept(sess, true, NULL); r := portal_bank_withdraw(sess);
  IF r->>'state' <> 'withdrawn' THEN RAISE EXCEPTION 'FAIL withdraw %', r; END IF;
  BEGIN PERFORM dv_bank_consents(cid); RAISE EXCEPTION 'FAIL anon staff view'; EXCEPTION WHEN SQLSTATE '42501' THEN NULL; END;
  BEGIN PERFORM portal_bank_get('bad'); RAISE EXCEPTION 'FAIL bad session'; EXCEPTION WHEN SQLSTATE '28000' THEN NULL; END;
  RAISE EXCEPTION 'PASS (rolled back)';
END $$;
