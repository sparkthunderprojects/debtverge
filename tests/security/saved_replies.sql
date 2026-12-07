-- saved_replies security test (Communications: firm-wide and personal saved replies)
-- Paste into the Supabase SQL editor / execute_sql. Runs in a transaction and rolls back.
-- Ends with 'ALL TESTS PASSED' or raises a named FAIL.
BEGIN;

INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at) VALUES
  ('a1000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-000000000000','authenticated','authenticated','sr-adv@test.invalid','x',now(),now()),
  ('a1000000-0000-0000-0000-00000000000b','00000000-0000-0000-0000-000000000000','authenticated','authenticated','sr-mgr@test.invalid','x',now(),now()),
  ('a2000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-000000000000','authenticated','authenticated','sr-other@test.invalid','x',now(),now())
ON CONFLICT (id) DO NOTHING;
INSERT INTO organizations (id, name, slug, owner_id) VALUES
  ('a1000000-1111-0000-0000-000000000001','SR Firm A','sr-firm-a','a1000000-0000-0000-0000-00000000000b'),
  ('a2000000-1111-0000-0000-000000000002','SR Firm B','sr-firm-b','a2000000-0000-0000-0000-00000000000d');
SELECT seed_debtverge_roles('a1000000-1111-0000-0000-000000000001');
SELECT seed_debtverge_roles('a2000000-1111-0000-0000-000000000002');
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'a1000000-1111-0000-0000-000000000001', u.id, r.id FROM (VALUES
  ('a1000000-0000-0000-0000-00000000000a'::uuid,'Advisor'),
  ('a1000000-0000-0000-0000-00000000000b'::uuid,'Team Manager')) u(id,rn)
JOIN rbac_roles r ON r.organization_id = 'a1000000-1111-0000-0000-000000000001' AND r.name = u.rn;
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'a2000000-1111-0000-0000-000000000002','a2000000-0000-0000-0000-00000000000d', r.id
  FROM rbac_roles r WHERE r.organization_id='a2000000-1111-0000-0000-000000000002' AND r.name='Team Manager';

-- anon is shut out
SET LOCAL ROLE anon;
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_reply_list(NULL); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 1: anon listed replies'; END IF;
END $$;
RESET ROLE;

-- manager (Firm A): shares a reply with the firm; unknown merge field refused
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000b","role":"authenticated"}',true);
DO $$ DECLARE id1 uuid; ok boolean := false; BEGIN
  id1 := dv_reply_save(NULL, 'Welcome', 'email', 'Hello {first_name}', 'Dear {client_name}, case {case_number}. {agent_name}', true);
  PERFORM set_config('sr.shared', id1::text, true);
  BEGIN PERFORM dv_reply_save(NULL, 'Typo', 'sms', NULL, 'Hi {clientname}', true); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 2: unknown merge field accepted'; END IF;
  ok := false;
  BEGIN PERFORM * FROM dv_saved_replies; EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 3: direct table read allowed'; END IF;
END $$;

-- adviser (Firm A): cannot share; makes a personal reply; sees shared + own; cannot edit the shared one
SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE id2 uuid; ok boolean := false; l jsonb; BEGIN
  BEGIN PERFORM dv_reply_save(NULL, 'Sneaky share', 'sms', NULL, 'Hi', true); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 4: adviser shared a reply with the firm'; END IF;
  id2 := dv_reply_save(NULL, 'My chase', 'sms', NULL, 'Hi {first_name}, please call us back.', false);
  PERFORM set_config('sr.personal', id2::text, true);
  l := dv_reply_list(NULL);
  IF jsonb_array_length(l) <> 2 THEN RAISE EXCEPTION 'FAIL 5: adviser should see 2 replies, saw %', jsonb_array_length(l); END IF;
  IF jsonb_array_length(dv_reply_list('sms')) <> 1 THEN RAISE EXCEPTION 'FAIL 6: channel filter wrong'; END IF;
  ok := false;
  BEGIN PERFORM dv_reply_save(current_setting('sr.shared')::uuid, 'Hacked', 'email', NULL, 'x', false); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 7: adviser edited a shared reply'; END IF;
  ok := false;
  BEGIN PERFORM dv_reply_archive(current_setting('sr.shared')::uuid); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 8: adviser archived a shared reply'; END IF;
  PERFORM dv_reply_save(id2, 'My chase v2', 'sms', NULL, 'Hi {first_name}, please ring us.', false);
  ok := false;
  BEGIN PERFORM dv_reply_save(id2, 'My chase v2', 'sms', NULL, 'Hi', true); EXCEPTION WHEN insufficient_privilege OR SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 9: personal reply was made shared by editing'; END IF;
END $$;

-- manager cannot see or touch the adviser's personal reply
SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000b","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  IF jsonb_array_length(dv_reply_list(NULL)) <> 1 THEN RAISE EXCEPTION 'FAIL 10: manager sees someone else''s personal reply'; END IF;
  BEGIN PERFORM dv_reply_archive(current_setting('sr.personal')::uuid); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 11: manager archived an adviser''s personal reply'; END IF;
END $$;

-- other firm: sees nothing of Firm A and cannot change it
SELECT set_config('request.jwt.claims','{"sub":"a2000000-0000-0000-0000-00000000000d","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  IF jsonb_array_length(dv_reply_list(NULL)) <> 0 THEN RAISE EXCEPTION 'FAIL 12: another firm sees replies'; END IF;
  BEGIN PERFORM dv_reply_save(current_setting('sr.shared')::uuid, 'Other firm', 'email', NULL, 'xx', true); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 13: another firm edited a reply'; END IF;
  ok := false;
  BEGIN PERFORM dv_reply_archive(current_setting('sr.shared')::uuid); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 14: another firm archived a reply'; END IF;
END $$;

-- manager archives the shared reply: it disappears, the row stays, delete is blocked
SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000b","role":"authenticated"}',true);
SELECT dv_reply_archive(current_setting('sr.shared')::uuid);
RESET ROLE;
DO $$ DECLARE ok boolean := false; BEGIN
  IF (SELECT count(*) FROM dv_saved_replies WHERE id = current_setting('sr.shared')::uuid AND NOT is_active) <> 1 THEN RAISE EXCEPTION 'FAIL 15: archived row missing'; END IF;
  BEGIN DELETE FROM dv_saved_replies WHERE id = current_setting('sr.shared')::uuid; EXCEPTION WHEN OTHERS THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 16: a reply was deleted'; END IF;
END $$;

SELECT 'ALL TESTS PASSED' AS result;
ROLLBACK;
