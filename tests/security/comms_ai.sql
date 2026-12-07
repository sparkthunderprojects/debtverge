-- comms_ai security test (AI drafts: off by default, manager switch, limited context, per-user hourly cap, audit log). Rolls back.
BEGIN;
INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at) VALUES
  ('a1000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-000000000000','authenticated','authenticated','ai-a@test.invalid','x',now(),now()),
  ('a1000000-0000-0000-0000-00000000000c','00000000-0000-0000-0000-000000000000','authenticated','authenticated','ai-mgr@test.invalid','x',now(),now()),
  ('a2000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-000000000000','authenticated','authenticated','ai-other@test.invalid','x',now(),now())
ON CONFLICT (id) DO NOTHING;
INSERT INTO organizations (id, name, slug, owner_id) VALUES
  ('a1000000-1111-0000-0000-000000000001','AI Firm A','ai-firm-a','a1000000-0000-0000-0000-00000000000c'),
  ('a2000000-1111-0000-0000-000000000002','AI Firm B','ai-firm-b','a2000000-0000-0000-0000-00000000000d');
SELECT seed_debtverge_roles('a1000000-1111-0000-0000-000000000001');
SELECT seed_debtverge_roles('a2000000-1111-0000-0000-000000000002');
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'a1000000-1111-0000-0000-000000000001', u.id, r.id FROM (VALUES
  ('a1000000-0000-0000-0000-00000000000a'::uuid,'Advisor'),
  ('a1000000-0000-0000-0000-00000000000c'::uuid,'Team Manager')) u(id,rn)
JOIN rbac_roles r ON r.organization_id = 'a1000000-1111-0000-0000-000000000001' AND r.name = u.rn;
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'a2000000-1111-0000-0000-000000000002','a2000000-0000-0000-0000-00000000000d', r.id
  FROM rbac_roles r WHERE r.organization_id='a2000000-1111-0000-0000-000000000002' AND r.name='Team Manager';
INSERT INTO debt_cases (id, user_id, organization_id, assigned_to, case_number, debtor_name, is_restricted) VALUES
  ('a1000000-2222-0000-0000-000000000001','a1000000-0000-0000-0000-00000000000a','a1000000-1111-0000-0000-000000000001','a1000000-0000-0000-0000-00000000000a','AI-1','Sam Jones',false),
  ('a1000000-2222-0000-0000-000000000002','a1000000-0000-0000-0000-00000000000c','a1000000-1111-0000-0000-000000000001','a1000000-0000-0000-0000-00000000000c','AI-2','Restricted Person',true);
INSERT INTO debtverge_communications (case_id, thread_id, channel, direction, sender_type, agent_name, body, status, created_at) VALUES
  ('a1000000-2222-0000-0000-000000000001','a1000000-3333-0000-0000-000000000001','email','inbound','client',NULL,'Please call me on 07700 900123 or email sam.jones@example.com about my payment','delivered','2026-12-01 09:00+00'),
  ('a1000000-2222-0000-0000-000000000001','a1000000-3333-0000-0000-000000000001','internal_note','outbound','agent','Alice','private team view','read','2026-12-01 09:10+00'),
  ('a1000000-2222-0000-0000-000000000001','a1000000-3333-0000-0000-000000000001','email','outbound','agent','Alice','will do','failed','2026-12-01 09:20+00'),
  ('a1000000-2222-0000-0000-000000000002','a1000000-3333-0000-0000-000000000002','email','inbound','client',NULL,'secret','delivered','2026-12-01 09:00+00');

SET LOCAL ROLE anon;
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_comms_ai_settings_get(); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 1: anon read the switch'; END IF;
  ok := false;
  BEGIN PERFORM dv_comms_ai_prepare('a1000000-2222-0000-0000-000000000001','a1000000-3333-0000-0000-000000000001','summary'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 2: anon prepared a draft'; END IF;
END $$;
RESET ROLE;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  IF (dv_comms_ai_settings_get()->>'enabled')::boolean THEN RAISE EXCEPTION 'FAIL 3: should be off by default'; END IF;
  BEGIN PERFORM dv_comms_ai_prepare('a1000000-2222-0000-0000-000000000001','a1000000-3333-0000-0000-000000000001','summary'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 4: drafts allowed while switched off'; END IF;
  ok := false;
  BEGIN PERFORM dv_comms_ai_settings_set(true); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 5: adviser switched AI on'; END IF;
  ok := false;
  BEGIN PERFORM * FROM dv_comms_ai_log; EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 6: adviser read the log table'; END IF;
END $$;

SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
SELECT dv_comms_ai_settings_set(true);
SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; r jsonb; txt text; BEGIN
  IF NOT (dv_comms_ai_settings_get()->>'enabled')::boolean THEN RAISE EXCEPTION 'FAIL 7: switch not on'; END IF;
  r := dv_comms_ai_prepare('a1000000-2222-0000-0000-000000000001','a1000000-3333-0000-0000-000000000001','suggest_reply');
  txt := r::text;
  IF r->>'first_name' <> 'Sam' THEN RAISE EXCEPTION 'FAIL 8: first name %', r->>'first_name'; END IF;
  IF jsonb_array_length(r->'messages') <> 1 THEN RAISE EXCEPTION 'FAIL 9: reply context should hold only the client message, got %', r->'messages'; END IF;
  IF txt LIKE '%sam.jones@example.com%' OR txt LIKE '%07700%' THEN RAISE EXCEPTION 'FAIL 10: email or phone number leaked to the model: %', txt; END IF;
  IF txt NOT LIKE '%[email removed]%' OR txt NOT LIKE '%[number removed]%' THEN RAISE EXCEPTION 'FAIL 11: redaction markers missing'; END IF;
  IF txt LIKE '%private team view%' THEN RAISE EXCEPTION 'FAIL 12: private note reached a reply draft'; END IF;
  IF txt LIKE '%AI-1%' THEN RAISE EXCEPTION 'FAIL 13: case reference sent'; END IF;
  r := dv_comms_ai_prepare('a1000000-2222-0000-0000-000000000001','a1000000-3333-0000-0000-000000000001','summary');
  IF r::text NOT LIKE '%private team view%' OR jsonb_array_length(r->'messages') <> 2 THEN RAISE EXCEPTION 'FAIL 14: summary should include the note and skip the failed send: %', r->'messages'; END IF;
  r := dv_comms_ai_prepare('a1000000-2222-0000-0000-000000000001', NULL, 'enhance');
  IF jsonb_array_length(r->'messages') <> 0 THEN RAISE EXCEPTION 'FAIL 15: enhance should send no conversation'; END IF;
  BEGIN PERFORM dv_comms_ai_prepare('a1000000-2222-0000-0000-000000000001', NULL, 'summary'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 16: summary without a conversation accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_comms_ai_prepare('a1000000-2222-0000-0000-000000000001','a1000000-3333-0000-0000-000000000002','summary'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 17: thread from another case accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_comms_ai_prepare('a1000000-2222-0000-0000-000000000002','a1000000-3333-0000-0000-000000000002','summary'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 18: adviser used AI on a restricted case'; END IF;
  ok := false;
  BEGIN PERFORM dv_comms_ai_prepare('a1000000-2222-0000-0000-000000000001','a1000000-3333-0000-0000-000000000001','rewrite'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 19: unknown kind accepted'; END IF;
END $$;

SELECT set_config('request.jwt.claims','{"sub":"a2000000-0000-0000-0000-00000000000d","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  IF (dv_comms_ai_settings_get()->>'enabled')::boolean THEN RAISE EXCEPTION 'FAIL 20: another firm inherited the switch'; END IF;
  BEGIN PERFORM dv_comms_ai_prepare('a1000000-2222-0000-0000-000000000001','a1000000-3333-0000-0000-000000000001','summary'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 21: another firm used AI on this firm''s case'; END IF;
END $$;

-- hourly cap
RESET ROLE;
INSERT INTO dv_comms_ai_log (organization_id, case_id, thread_id, user_id, kind)
SELECT 'a1000000-1111-0000-0000-000000000001','a1000000-2222-0000-0000-000000000001','a1000000-3333-0000-0000-000000000001','a1000000-0000-0000-0000-00000000000a','summary' FROM generate_series(1, 60);
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_comms_ai_prepare('a1000000-2222-0000-0000-000000000001','a1000000-3333-0000-0000-000000000001','summary'); EXCEPTION WHEN SQLSTATE '54000' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 22: hourly cap not enforced'; END IF;
END $$;

-- manager can switch it off again; log rows cannot be deleted
SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
SELECT dv_comms_ai_settings_set(false);
RESET ROLE;
DO $$ DECLARE ok boolean := false; BEGIN
  IF (SELECT enabled FROM dv_comms_ai_settings WHERE organization_id = 'a1000000-1111-0000-0000-000000000001') THEN RAISE EXCEPTION 'FAIL 23: switch-off did not stick'; END IF;
  IF (SELECT count(*) FROM dv_comms_ai_log WHERE user_id = 'a1000000-0000-0000-0000-00000000000a' AND kind = 'suggest_reply') <> 1 THEN RAISE EXCEPTION 'FAIL 24: use not logged'; END IF;
  BEGIN DELETE FROM dv_comms_ai_log; EXCEPTION WHEN OTHERS THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 25: log rows deleted'; END IF;
END $$;
SELECT 'ALL TESTS PASSED' AS result;
ROLLBACK;
