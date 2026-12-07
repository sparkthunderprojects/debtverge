-- custom_fields security test (Communications: firm-defined fields on conversations and clients)
-- Paste into the Supabase SQL editor / execute_sql. Runs in a transaction and rolls back.
-- Ends with 'ALL TESTS PASSED' or raises a named FAIL.
BEGIN;

INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at) VALUES
  ('e1000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-000000000000','authenticated','authenticated','cf-a@test.invalid','x',now(),now()),
  ('e1000000-0000-0000-0000-00000000000c','00000000-0000-0000-0000-000000000000','authenticated','authenticated','cf-mgr@test.invalid','x',now(),now()),
  ('e2000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-000000000000','authenticated','authenticated','cf-other@test.invalid','x',now(),now())
ON CONFLICT (id) DO NOTHING;
INSERT INTO organizations (id, name, slug, owner_id) VALUES
  ('e1000000-1111-0000-0000-000000000001','CF Firm A','cf-firm-a','e1000000-0000-0000-0000-00000000000c'),
  ('e2000000-1111-0000-0000-000000000002','CF Firm B','cf-firm-b','e2000000-0000-0000-0000-00000000000d');
SELECT seed_debtverge_roles('e1000000-1111-0000-0000-000000000001');
SELECT seed_debtverge_roles('e2000000-1111-0000-0000-000000000002');
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'e1000000-1111-0000-0000-000000000001', u.id, r.id FROM (VALUES
  ('e1000000-0000-0000-0000-00000000000a'::uuid,'Advisor'),
  ('e1000000-0000-0000-0000-00000000000c'::uuid,'Team Manager')) u(id,rn)
JOIN rbac_roles r ON r.organization_id = 'e1000000-1111-0000-0000-000000000001' AND r.name = u.rn;
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'e2000000-1111-0000-0000-000000000002','e2000000-0000-0000-0000-00000000000d', r.id
  FROM rbac_roles r WHERE r.organization_id='e2000000-1111-0000-0000-000000000002' AND r.name='Team Manager';
INSERT INTO debt_cases (id, user_id, organization_id, assigned_to, case_number, debtor_name, is_restricted) VALUES
  ('e1000000-2222-0000-0000-000000000001','e1000000-0000-0000-0000-00000000000a','e1000000-1111-0000-0000-000000000001','e1000000-0000-0000-0000-00000000000a','CF-1','CF Client 1',false),
  ('e1000000-2222-0000-0000-000000000002','e1000000-0000-0000-0000-00000000000c','e1000000-1111-0000-0000-000000000001','e1000000-0000-0000-0000-00000000000c','CF-2','CF Restricted',true);
INSERT INTO debtverge_communications (case_id, thread_id, channel, direction, body) VALUES
  ('e1000000-2222-0000-0000-000000000001','e1000000-3333-0000-0000-000000000001','email','inbound','hello'),
  ('e1000000-2222-0000-0000-000000000002','e1000000-3333-0000-0000-000000000002','email','inbound','secret');

-- anon is shut out
SET LOCAL ROLE anon;
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_field_list(); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 1: anon listed fields'; END IF;
END $$;
RESET ROLE;

-- adviser cannot define fields
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"e1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_field_save('[{"target":"thread","label":"Sneaky","field_type":"text"}]'::jsonb); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 2: adviser defined a field'; END IF;
END $$;

-- manager: bad definitions refused, then a good set
SELECT set_config('request.jwt.claims','{"sub":"e1000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_field_save('[{"target":"thread","label":"Odd","field_type":"blob"}]'::jsonb); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 3: unknown type accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_field_save('[{"target":"thread","label":"Empty choice","field_type":"dropdown","options":[]}]'::jsonb); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 4: dropdown without choices accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_field_save('[{"target":"thread","key":"dup","label":"One","field_type":"text"},{"target":"thread","key":"dup","label":"Two","field_type":"text"}]'::jsonb); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 5: duplicate key accepted'; END IF;
  ok := false;
  BEGIN PERFORM * FROM dv_custom_fields; EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 6: direct table read allowed'; END IF;
  PERFORM dv_field_save('[
    {"target":"thread","key":"priority","label":"Priority","field_type":"dropdown","options":["Low","High"]},
    {"target":"thread","key":"followup","label":"Follow up on","field_type":"date"},
    {"target":"thread","key":"ref","label":"Reference number","field_type":"number"},
    {"target":"case","key":"language","label":"Preferred language","field_type":"text"}]'::jsonb);
END $$;
RESET ROLE;
-- look the field ids up as the owner (clients cannot read the tables directly)
DO $$ BEGIN
  PERFORM set_config('cf.priority', (SELECT id::text FROM dv_custom_fields WHERE key = 'priority' AND organization_id = 'e1000000-1111-0000-0000-000000000001'), true);
  PERFORM set_config('cf.followup', (SELECT id::text FROM dv_custom_fields WHERE key = 'followup' AND organization_id = 'e1000000-1111-0000-0000-000000000001'), true);
  PERFORM set_config('cf.ref', (SELECT id::text FROM dv_custom_fields WHERE key = 'ref' AND organization_id = 'e1000000-1111-0000-0000-000000000001'), true);
  PERFORM set_config('cf.language', (SELECT id::text FROM dv_custom_fields WHERE key = 'language' AND organization_id = 'e1000000-1111-0000-0000-000000000001'), true);
END $$;

-- adviser: sees the fields, records valid values, invalid ones refused
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"e1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; v jsonb; BEGIN
  IF jsonb_array_length(dv_field_list()->'fields') <> 4 THEN RAISE EXCEPTION 'FAIL 7: adviser should see 4 fields'; END IF;
  PERFORM dv_field_value_set(current_setting('cf.priority')::uuid, 'e1000000-3333-0000-0000-000000000001', 'e1000000-2222-0000-0000-000000000001', 'High');
  PERFORM dv_field_value_set(current_setting('cf.language')::uuid, NULL, 'e1000000-2222-0000-0000-000000000001', 'Welsh');
  PERFORM dv_field_value_set(current_setting('cf.followup')::uuid, 'e1000000-3333-0000-0000-000000000001', 'e1000000-2222-0000-0000-000000000001', '2026-12-31');
  v := dv_field_values_get('e1000000-3333-0000-0000-000000000001', 'e1000000-2222-0000-0000-000000000001');
  IF v->>current_setting('cf.priority') <> 'High' OR v->>current_setting('cf.language') <> 'Welsh' THEN RAISE EXCEPTION 'FAIL 8: values not read back, got %', v; END IF;
  BEGIN PERFORM dv_field_value_set(current_setting('cf.priority')::uuid, 'e1000000-3333-0000-0000-000000000001', 'e1000000-2222-0000-0000-000000000001', 'Urgent'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 9: a choice that is not listed was accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_field_value_set(current_setting('cf.ref')::uuid, 'e1000000-3333-0000-0000-000000000001', 'e1000000-2222-0000-0000-000000000001', 'abc'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 10: text in a number field accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_field_value_set(current_setting('cf.followup')::uuid, 'e1000000-3333-0000-0000-000000000001', 'e1000000-2222-0000-0000-000000000001', '2026-13-45'); EXCEPTION WHEN OTHERS THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 11: an impossible date was accepted'; END IF;
  ok := false;
  -- a thread value on a thread that belongs to another case is refused
  BEGIN PERFORM dv_field_value_set(current_setting('cf.priority')::uuid, 'e1000000-3333-0000-0000-000000000002', 'e1000000-2222-0000-0000-000000000001', 'Low'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 12: a value was set on a thread of another case'; END IF;
  -- empty clears
  PERFORM dv_field_value_set(current_setting('cf.priority')::uuid, 'e1000000-3333-0000-0000-000000000001', 'e1000000-2222-0000-0000-000000000001', '');
  IF coalesce(dv_field_values_get('e1000000-3333-0000-0000-000000000001', 'e1000000-2222-0000-0000-000000000001')->>current_setting('cf.priority'), '') <> '' THEN RAISE EXCEPTION 'FAIL 13: empty did not clear'; END IF;
END $$;

-- adviser cannot read or write on a restricted case they have no access to
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_field_values_get('e1000000-3333-0000-0000-000000000002', 'e1000000-2222-0000-0000-000000000002'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 14: adviser read a restricted case'; END IF;
  ok := false;
  BEGIN PERFORM dv_field_value_set(current_setting('cf.language')::uuid, NULL, 'e1000000-2222-0000-0000-000000000002', 'Welsh'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 15: adviser wrote to a restricted case'; END IF;
END $$;

-- manager: a field with recorded values cannot change type; dropping a field switches it off, never removes it
SELECT set_config('request.jwt.claims','{"sub":"e1000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_field_save('[{"target":"case","key":"language","label":"Preferred language","field_type":"number"}]'::jsonb); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 16: type changed on a field with values'; END IF;
  PERFORM dv_field_save('[{"target":"case","key":"language","label":"Preferred language","field_type":"text"}]'::jsonb);
  IF jsonb_array_length(dv_field_list()->'fields') <> 4 THEN RAISE EXCEPTION 'FAIL 17: manager should still see the 4 fields (3 switched off)'; END IF;
END $$;
SELECT set_config('request.jwt.claims','{"sub":"e1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  IF jsonb_array_length(dv_field_list()->'fields') <> 1 THEN RAISE EXCEPTION 'FAIL 18: adviser should see only the 1 active field'; END IF;
  BEGIN PERFORM dv_field_value_set(current_setting('cf.priority')::uuid, 'e1000000-3333-0000-0000-000000000001', 'e1000000-2222-0000-0000-000000000001', 'Low'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 19: a switched-off field accepted a value'; END IF;
END $$;

-- other firm sees and touches nothing
SELECT set_config('request.jwt.claims','{"sub":"e2000000-0000-0000-0000-00000000000d","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  IF jsonb_array_length(dv_field_list()->'fields') <> 0 THEN RAISE EXCEPTION 'FAIL 20: another firm sees fields'; END IF;
  BEGIN PERFORM dv_field_values_get('e1000000-3333-0000-0000-000000000001', 'e1000000-2222-0000-0000-000000000001'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 21: another firm read values'; END IF;
  ok := false;
  BEGIN PERFORM dv_field_value_set(current_setting('cf.language')::uuid, NULL, 'e1000000-2222-0000-0000-000000000001', 'x'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 22: another firm wrote a value'; END IF;
END $$;

-- rows are kept: fields switched off remain, values remain, delete is blocked
RESET ROLE;
DO $$ DECLARE ok boolean := false; BEGIN
  IF (SELECT count(*) FROM dv_custom_fields WHERE organization_id = 'e1000000-1111-0000-0000-000000000001' AND NOT is_active) <> 3 THEN RAISE EXCEPTION 'FAIL 23: switched-off fields missing'; END IF;
  BEGIN DELETE FROM dv_custom_field_values WHERE case_id = 'e1000000-2222-0000-0000-000000000001'; EXCEPTION WHEN OTHERS THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 24: values were deleted'; END IF;
END $$;

SELECT 'ALL TESTS PASSED' AS result;
ROLLBACK;
