-- saved_views security test (Communications: personal and firm-wide inbox views)
-- Paste into the Supabase SQL editor / execute_sql. Runs in a transaction and rolls back.
-- Ends with 'ALL TESTS PASSED' or raises a named FAIL.
BEGIN;

INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at) VALUES
  ('a1000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-000000000000','authenticated','authenticated','sv-adv@test.invalid','x',now(),now()),
  ('a1000000-0000-0000-0000-00000000000b','00000000-0000-0000-0000-000000000000','authenticated','authenticated','sv-mgr@test.invalid','x',now(),now()),
  ('a2000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-000000000000','authenticated','authenticated','sv-other@test.invalid','x',now(),now())
ON CONFLICT (id) DO NOTHING;
INSERT INTO organizations (id, name, slug, owner_id) VALUES
  ('a1000000-1111-0000-0000-000000000001','SV Firm A','sv-firm-a','a1000000-0000-0000-0000-00000000000b'),
  ('a2000000-1111-0000-0000-000000000002','SV Firm B','sv-firm-b','a2000000-0000-0000-0000-00000000000d');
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
  BEGIN PERFORM dv_view_list(); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 1: anon listed views'; END IF;
END $$;
RESET ROLE;

-- manager: shares a view; bad conditions and direct table read refused
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000b","role":"authenticated"}',true);
DO $$ DECLARE id1 uuid; ok boolean := false; BEGIN
  id1 := dv_view_save(NULL, 'Urgent unassigned', 'all', '[{"field":"assignee","op":"unassigned"},{"field":"vulnerable","op":"yes"}]'::jsonb, true, true, 1);
  PERFORM set_config('sv.shared', id1::text, true);
  BEGIN PERFORM dv_view_save(NULL, 'Bad field', 'all', '[{"field":"password","op":"is","value":"x"}]'::jsonb, false, false, 0); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 2: unknown field accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_view_save(NULL, 'Bad op', 'all', '[{"field":"channel","op":"is","value":"fax"}]'::jsonb, false, false, 0); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 3: bad channel value accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_view_save(NULL, 'Bad match', 'some', '[]'::jsonb, false, false, 0); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 4: bad match accepted'; END IF;
  ok := false;
  BEGIN PERFORM * FROM dv_saved_views; EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 5: direct table read allowed'; END IF;
END $$;

-- adviser: cannot share; makes a personal view; sees shared + own; cannot edit or archive the shared one
SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE id2 uuid; ok boolean := false; BEGIN
  BEGIN PERFORM dv_view_save(NULL, 'Sneaky share', 'all', '[]'::jsonb, false, true, 0); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 6: adviser shared a view'; END IF;
  id2 := dv_view_save(NULL, 'Stale emails', 'any', '[{"field":"channel","op":"is","value":"email"},{"field":"hours_since_update","op":"more_than","value":"48"}]'::jsonb, true, false, 2);
  PERFORM set_config('sv.personal', id2::text, true);
  IF jsonb_array_length(dv_view_list()) <> 2 THEN RAISE EXCEPTION 'FAIL 7: adviser should see 2 views'; END IF;
  ok := false;
  BEGIN PERFORM dv_view_save(current_setting('sv.shared')::uuid, 'Hacked', 'all', '[]'::jsonb, false, true, 0); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 8: adviser edited a shared view'; END IF;
  ok := false;
  BEGIN PERFORM dv_view_archive(current_setting('sv.shared')::uuid); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 9: adviser archived a shared view'; END IF;
  PERFORM dv_view_save(id2, 'Stale emails v2', 'any', '[{"field":"unread","op":"yes"}]'::jsonb, false, false, 3);
  ok := false;
  BEGIN PERFORM dv_view_save(id2, 'Stale emails v2', 'all', '[]'::jsonb, false, true, 3); EXCEPTION WHEN insufficient_privilege OR SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 10: personal view became shared by editing'; END IF;
END $$;

-- manager cannot see or touch the adviser's personal view
SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000b","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  IF jsonb_array_length(dv_view_list()) <> 1 THEN RAISE EXCEPTION 'FAIL 11: manager sees a personal view'; END IF;
  BEGIN PERFORM dv_view_archive(current_setting('sv.personal')::uuid); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 12: manager archived a personal view'; END IF;
END $$;

-- other firm: sees nothing and cannot change Firm A's views
SELECT set_config('request.jwt.claims','{"sub":"a2000000-0000-0000-0000-00000000000d","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  IF jsonb_array_length(dv_view_list()) <> 0 THEN RAISE EXCEPTION 'FAIL 13: another firm sees views'; END IF;
  BEGIN PERFORM dv_view_save(current_setting('sv.shared')::uuid, 'Other firm', 'all', '[]'::jsonb, false, true, 0); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 14: another firm edited a view'; END IF;
  ok := false;
  BEGIN PERFORM dv_view_archive(current_setting('sv.shared')::uuid); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 15: another firm archived a view'; END IF;
END $$;

-- manager archives the shared view: row stays, delete is blocked
SELECT set_config('request.jwt.claims','{"sub":"a1000000-0000-0000-0000-00000000000b","role":"authenticated"}',true);
SELECT dv_view_archive(current_setting('sv.shared')::uuid);
RESET ROLE;
DO $$ DECLARE ok boolean := false; BEGIN
  IF (SELECT count(*) FROM dv_saved_views WHERE id = current_setting('sv.shared')::uuid AND NOT is_active) <> 1 THEN RAISE EXCEPTION 'FAIL 16: archived row missing'; END IF;
  BEGIN DELETE FROM dv_saved_views WHERE id = current_setting('sv.shared')::uuid; EXCEPTION WHEN OTHERS THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 17: a view was deleted'; END IF;
END $$;

SELECT 'ALL TESTS PASSED' AS result;
ROLLBACK;
