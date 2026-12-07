-- comms_report security + correctness test. Paste into execute_sql; runs in a transaction and rolls back.
BEGIN;
INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at) VALUES
  ('f1000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rp-a@test.invalid','x',now(),now()),
  ('f1000000-0000-0000-0000-00000000000c','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rp-mgr@test.invalid','x',now(),now()),
  ('f2000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rp-other@test.invalid','x',now(),now())
ON CONFLICT (id) DO NOTHING;
INSERT INTO organizations (id, name, slug, owner_id) VALUES
  ('f1000000-1111-0000-0000-000000000001','RP Firm A','rp-firm-a','f1000000-0000-0000-0000-00000000000c'),
  ('f2000000-1111-0000-0000-000000000002','RP Firm B','rp-firm-b','f2000000-0000-0000-0000-00000000000d');
SELECT seed_debtverge_roles('f1000000-1111-0000-0000-000000000001');
SELECT seed_debtverge_roles('f2000000-1111-0000-0000-000000000002');
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'f1000000-1111-0000-0000-000000000001', u.id, r.id FROM (VALUES
  ('f1000000-0000-0000-0000-00000000000a'::uuid,'Advisor'),
  ('f1000000-0000-0000-0000-00000000000c'::uuid,'Team Manager')) u(id,rn)
JOIN rbac_roles r ON r.organization_id = 'f1000000-1111-0000-0000-000000000001' AND r.name = u.rn;
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'f2000000-1111-0000-0000-000000000002','f2000000-0000-0000-0000-00000000000d', r.id
  FROM rbac_roles r WHERE r.organization_id='f2000000-1111-0000-0000-000000000002' AND r.name='Team Manager';
INSERT INTO debt_cases (id, user_id, organization_id, assigned_to, case_number, debtor_name) VALUES
  ('f1000000-2222-0000-0000-000000000001','f1000000-0000-0000-0000-00000000000a','f1000000-1111-0000-0000-000000000001','f1000000-0000-0000-0000-00000000000a','RP-1','RP Client 1'),
  ('f2000000-2222-0000-0000-000000000002','f2000000-0000-0000-0000-00000000000d','f2000000-1111-0000-0000-000000000002','f2000000-0000-0000-0000-00000000000d','RP-2','RP Client 2');
INSERT INTO debtverge_communications (case_id, thread_id, channel, direction, sender_type, agent_name, body, status, created_at) VALUES
  ('f1000000-2222-0000-0000-000000000001','f1000000-3333-0000-0000-000000000001','email','inbound','client',NULL,'q1','delivered','2026-12-01 09:00+00'),
  ('f1000000-2222-0000-0000-000000000001','f1000000-3333-0000-0000-000000000001','email','outbound','agent','Alice','a1','delivered','2026-12-01 09:30+00'),
  ('f1000000-2222-0000-0000-000000000001','f1000000-3333-0000-0000-000000000001','email','inbound','client',NULL,'q2','delivered','2026-12-01 14:00+00'),
  ('f1000000-2222-0000-0000-000000000001','f1000000-3333-0000-0000-000000000001','email','outbound','agent','Alice','a-failed','failed','2026-12-01 14:05+00'),
  ('f1000000-2222-0000-0000-000000000001','f1000000-3333-0000-0000-000000000002','sms','inbound','client',NULL,'q3','delivered','2026-12-01 10:00+00'),
  ('f1000000-2222-0000-0000-000000000001','f1000000-3333-0000-0000-000000000002','sms','outbound','agent','Bob','a3','delivered','2026-12-01 10:10+00'),
  ('f1000000-2222-0000-0000-000000000001','f1000000-3333-0000-0000-000000000002','internal_note','outbound','agent','Alice','private','read','2026-12-01 10:20+00'),
  ('f2000000-2222-0000-0000-000000000002','f2000000-3333-0000-0000-000000000003','email','inbound','client',NULL,'other firm','delivered','2026-12-01 09:00+00');

SET LOCAL ROLE anon;
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_comms_report('2026-12-01','2026-12-01'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 1: anon ran the report'; END IF;
END $$;
RESET ROLE;

SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"f1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_comms_report('2026-12-01','2026-12-01'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 2: adviser ran the report'; END IF;
END $$;

SELECT set_config('request.jwt.claims','{"sub":"f1000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
DO $$ DECLARE r jsonb; t jsonb; ok boolean := false; BEGIN
  r := dv_comms_report('2026-12-01','2026-12-01'); t := r->'totals';
  IF (t->>'new_conversations')::int <> 2 THEN RAISE EXCEPTION 'FAIL 3: new conversations %', t; END IF;
  IF (t->>'client_messages')::int <> 3 THEN RAISE EXCEPTION 'FAIL 4: client messages %', t; END IF;
  IF (t->>'agent_replies')::int <> 2 THEN RAISE EXCEPTION 'FAIL 5: replies should be 2 (failed and notes excluded) %', t; END IF;
  IF (t->>'answered_pct')::numeric <> 66.7 THEN RAISE EXCEPTION 'FAIL 6: answered pct %', t; END IF;
  IF (t->>'avg_response_minutes')::numeric <> 20.0 THEN RAISE EXCEPTION 'FAIL 7: avg response %', t; END IF;
  IF (t->>'first_reply_within_1h_pct')::numeric <> 100.0 THEN RAISE EXCEPTION 'FAIL 8: first reply 1h %', t; END IF;
  IF jsonb_array_length(r->'teammates') <> 2 THEN RAISE EXCEPTION 'FAIL 9: teammates %', r->'teammates'; END IF;
  IF (SELECT (e->>'avg_response_minutes')::numeric FROM jsonb_array_elements(r->'teammates') e WHERE e->>'name' = 'Alice') <> 30.0 THEN RAISE EXCEPTION 'FAIL 10: Alice avg'; END IF;
  IF (SELECT sum((e->>'n')::int) FROM jsonb_array_elements(r->'heat') e) <> 3 THEN RAISE EXCEPTION 'FAIL 11: heat total'; END IF;
  IF NOT EXISTS (SELECT 1 FROM jsonb_array_elements(r->'heat') e WHERE (e->>'dow')::int = 1 AND (e->>'band')::int = 4 AND (e->>'n')::int = 1) THEN RAISE EXCEPTION 'FAIL 12: Tuesday 08-10 band missing'; END IF;
  IF (SELECT (e->>'n')::int FROM jsonb_array_elements(r->'tags') e WHERE e->>'tag' = '(no tag)') <> 2 THEN RAISE EXCEPTION 'FAIL 13: untagged count'; END IF;
  -- bad ranges refused
  BEGIN PERFORM dv_comms_report('2026-12-05','2026-12-01'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 14: reversed range accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_comms_report('2024-01-01','2026-12-01'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 15: multi-year range accepted'; END IF;
  -- a range with nothing in it gives zeros, not an error
  IF (dv_comms_report('2026-06-01','2026-06-02')->'totals'->>'client_messages')::int <> 0 THEN RAISE EXCEPTION 'FAIL 16: empty range'; END IF;
END $$;

SELECT set_config('request.jwt.claims','{"sub":"f2000000-0000-0000-0000-00000000000d","role":"authenticated"}',true);
DO $$ DECLARE r jsonb; BEGIN
  r := dv_comms_report('2026-12-01','2026-12-01');
  IF (r->'totals'->>'client_messages')::int <> 1 OR jsonb_array_length(r->'teammates') <> 0 THEN RAISE EXCEPTION 'FAIL 17: other firm sees % ', r; END IF;
END $$;
RESET ROLE;
SELECT 'ALL TESTS PASSED' AS result;
ROLLBACK;
