-- comms_search security test: message search and transcript export. Rolls back.
BEGIN;
INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at) VALUES
  ('b1000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-000000000000','authenticated','authenticated','sr-a@test.invalid','x',now(),now()),
  ('b1000000-0000-0000-0000-00000000000c','00000000-0000-0000-0000-000000000000','authenticated','authenticated','sr-mgr@test.invalid','x',now(),now()),
  ('b2000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-000000000000','authenticated','authenticated','sr-other@test.invalid','x',now(),now())
ON CONFLICT (id) DO NOTHING;
INSERT INTO organizations (id, name, slug, owner_id) VALUES
  ('b1000000-1111-0000-0000-000000000001','SR Firm A','sr-firm-a','b1000000-0000-0000-0000-00000000000c'),
  ('b2000000-1111-0000-0000-000000000002','SR Firm B','sr-firm-b','b2000000-0000-0000-0000-00000000000d');
SELECT seed_debtverge_roles('b1000000-1111-0000-0000-000000000001');
SELECT seed_debtverge_roles('b2000000-1111-0000-0000-000000000002');
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'b1000000-1111-0000-0000-000000000001', u.id, r.id FROM (VALUES
  ('b1000000-0000-0000-0000-00000000000a'::uuid,'Advisor'),
  ('b1000000-0000-0000-0000-00000000000c'::uuid,'Team Manager')) u(id,rn)
JOIN rbac_roles r ON r.organization_id = 'b1000000-1111-0000-0000-000000000001' AND r.name = u.rn;
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'b2000000-1111-0000-0000-000000000002','b2000000-0000-0000-0000-00000000000d', r.id
  FROM rbac_roles r WHERE r.organization_id='b2000000-1111-0000-0000-000000000002' AND r.name='Team Manager';
INSERT INTO debt_cases (id, user_id, organization_id, assigned_to, case_number, debtor_name, is_restricted) VALUES
  ('b1000000-2222-0000-0000-000000000001','b1000000-0000-0000-0000-00000000000a','b1000000-1111-0000-0000-000000000001','b1000000-0000-0000-0000-00000000000a','SR-1','SR Client 1',false),
  ('b1000000-2222-0000-0000-000000000002','b1000000-0000-0000-0000-00000000000c','b1000000-1111-0000-0000-000000000001','b1000000-0000-0000-0000-00000000000c','SR-2','SR Restricted',true),
  ('b2000000-2222-0000-0000-000000000003','b2000000-0000-0000-0000-00000000000d','b2000000-1111-0000-0000-000000000002','b2000000-0000-0000-0000-00000000000d','SR-3','SR Other',false);
INSERT INTO debtverge_communications (case_id, thread_id, channel, direction, sender_type, agent_name, subject, body, status, created_at) VALUES
  ('b1000000-2222-0000-0000-000000000001','b1000000-3333-0000-0000-000000000001','email','inbound','client',NULL,'Council tax','I owe the zebrafish council 100% of the arrears and need help','delivered','2026-12-01 09:00+00'),
  ('b1000000-2222-0000-0000-000000000001','b1000000-3333-0000-0000-000000000001','email','outbound','agent','Alice','Re: Council tax','Thanks, we will look at the zebrafish letter','delivered','2026-12-01 10:00+00'),
  ('b1000000-2222-0000-0000-000000000001','b1000000-3333-0000-0000-000000000001','internal_note','outbound','agent','Alice',NULL,'private zebrafish worry','read','2026-12-01 10:05+00'),
  ('b1000000-2222-0000-0000-000000000002','b1000000-3333-0000-0000-000000000002','email','inbound','client',NULL,NULL,'restricted zebrafish secret','delivered','2026-12-01 09:00+00'),
  ('b2000000-2222-0000-0000-000000000003','b2000000-3333-0000-0000-000000000003','email','inbound','client',NULL,NULL,'other firm zebrafish','delivered','2026-12-01 09:00+00');

SET LOCAL ROLE anon;
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_comms_search('zebrafish'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 1: anon searched'; END IF;
  ok := false;
  BEGIN PERFORM dv_comms_transcript('b1000000-2222-0000-0000-000000000001','b1000000-3333-0000-0000-000000000001'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 2: anon exported'; END IF;
END $$;
RESET ROLE;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"b1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE r jsonb; ok boolean := false; BEGIN
  r := dv_comms_search('ZEBRAfish');
  IF jsonb_array_length(r) <> 3 THEN RAISE EXCEPTION 'FAIL 3: adviser should find 3 messages on their own case (not restricted, not other firm), got %', r; END IF;
  IF r::text LIKE '%restricted zebrafish%' OR r::text LIKE '%other firm%' THEN RAISE EXCEPTION 'FAIL 4: results leaked a restricted or other-firm message'; END IF;
  IF r->0->>'snippet' NOT ILIKE '%zebrafish%' THEN RAISE EXCEPTION 'FAIL 5: snippet missing match: %', r->0; END IF;
  -- wildcards are searched literally
  IF jsonb_array_length(dv_comms_search('100%')) <> 1 THEN RAISE EXCEPTION 'FAIL 6: percent sign should match literally'; END IF;
  IF jsonb_array_length(dv_comms_search('___')) <> 0 THEN RAISE EXCEPTION 'FAIL 7: underscores matched as wildcards'; END IF;
  BEGIN PERFORM dv_comms_search('ab'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 8: two-letter search accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_comms_search(repeat('a', 101)); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 9: very long search accepted'; END IF;
  IF jsonb_array_length(dv_comms_search('zebrafish', 1)) <> 1 THEN RAISE EXCEPTION 'FAIL 10: limit ignored'; END IF;
END $$;

-- transcript
DO $$ DECLARE t jsonb; ok boolean := false; BEGIN
  t := dv_comms_transcript('b1000000-2222-0000-0000-000000000001','b1000000-3333-0000-0000-000000000001');
  IF jsonb_array_length(t->'messages') <> 2 OR t::text LIKE '%private zebrafish%' THEN RAISE EXCEPTION 'FAIL 11: default transcript should hold 2 messages and no private note: %', t; END IF;
  t := dv_comms_transcript('b1000000-2222-0000-0000-000000000001','b1000000-3333-0000-0000-000000000001', true);
  IF jsonb_array_length(t->'messages') <> 3 OR t::text NOT LIKE '%private zebrafish%' THEN RAISE EXCEPTION 'FAIL 12: transcript with notes should hold 3'; END IF;
  BEGIN PERFORM dv_comms_transcript('b1000000-2222-0000-0000-000000000002','b1000000-3333-0000-0000-000000000002'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 13: adviser exported a restricted case'; END IF;
  ok := false;
  BEGIN PERFORM dv_comms_transcript('b1000000-2222-0000-0000-000000000001','b1000000-3333-0000-0000-000000000002'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 14: thread from another case accepted'; END IF;
  ok := false;
  BEGIN PERFORM * FROM dv_comms_exports; EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 15: adviser read the export log directly'; END IF;
END $$;

-- manager sees the restricted case; the other firm sees only its own
SELECT set_config('request.jwt.claims','{"sub":"b1000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
DO $$ BEGIN
  IF jsonb_array_length(dv_comms_search('zebrafish')) <> 4 THEN RAISE EXCEPTION 'FAIL 16: manager should find 4 (own firm incl. restricted)'; END IF;
END $$;
SELECT set_config('request.jwt.claims','{"sub":"b2000000-0000-0000-0000-00000000000d","role":"authenticated"}',true);
DO $$ DECLARE r jsonb; ok boolean := false; BEGIN
  r := dv_comms_search('zebrafish');
  IF jsonb_array_length(r) <> 1 OR r::text NOT LIKE '%other firm%' THEN RAISE EXCEPTION 'FAIL 17: other firm should find only its own message: %', r; END IF;
  BEGIN PERFORM dv_comms_transcript('b1000000-2222-0000-0000-000000000001','b1000000-3333-0000-0000-000000000001'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 18: other firm exported this firm''s conversation'; END IF;
END $$;

RESET ROLE;
DO $$ DECLARE ok boolean := false; BEGIN
  IF (SELECT count(*) FROM dv_comms_exports WHERE user_id = 'b1000000-0000-0000-0000-00000000000a') <> 2 THEN RAISE EXCEPTION 'FAIL 19: exports not logged (expected 2)'; END IF;
  IF NOT (SELECT bool_or(include_notes) FROM dv_comms_exports WHERE user_id = 'b1000000-0000-0000-0000-00000000000a') THEN RAISE EXCEPTION 'FAIL 20: notes flag not recorded'; END IF;
  BEGIN DELETE FROM dv_comms_exports; EXCEPTION WHEN OTHERS THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 21: export log rows deleted'; END IF;
END $$;
SELECT 'ALL TESTS PASSED' AS result;
ROLLBACK;
