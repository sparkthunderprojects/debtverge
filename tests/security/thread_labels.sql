-- thread_labels security test (Communications: thread status and tags)
-- Paste into the Supabase SQL editor / execute_sql. Runs in a transaction and rolls back.
-- Ends with 'ALL TESTS PASSED' or raises a named FAIL.
BEGIN;

INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at) VALUES
  ('b1000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-000000000000','authenticated','authenticated','tl-adv@test.invalid','x',now(),now()),
  ('b1000000-0000-0000-0000-00000000000b','00000000-0000-0000-0000-000000000000','authenticated','authenticated','tl-mgr@test.invalid','x',now(),now()),
  ('b2000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-000000000000','authenticated','authenticated','tl-other@test.invalid','x',now(),now())
ON CONFLICT (id) DO NOTHING;
INSERT INTO organizations (id, name, slug, owner_id) VALUES
  ('b1000000-1111-0000-0000-000000000001','TL Firm A','tl-firm-a','b1000000-0000-0000-0000-00000000000b'),
  ('b2000000-1111-0000-0000-000000000002','TL Firm B','tl-firm-b','b2000000-0000-0000-0000-00000000000d');
SELECT seed_debtverge_roles('b1000000-1111-0000-0000-000000000001');
SELECT seed_debtverge_roles('b2000000-1111-0000-0000-000000000002');
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'b1000000-1111-0000-0000-000000000001', u.id, r.id FROM (VALUES
  ('b1000000-0000-0000-0000-00000000000a'::uuid,'Advisor'),
  ('b1000000-0000-0000-0000-00000000000b'::uuid,'Team Manager')) u(id,rn)
JOIN rbac_roles r ON r.organization_id = 'b1000000-1111-0000-0000-000000000001' AND r.name = u.rn;
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'b2000000-1111-0000-0000-000000000002','b2000000-0000-0000-0000-00000000000d', r.id
  FROM rbac_roles r WHERE r.organization_id='b2000000-1111-0000-0000-000000000002' AND r.name='Team Manager';

INSERT INTO debt_cases (id, user_id, organization_id, assigned_to, case_number, debtor_name, is_restricted) VALUES
  ('b1000000-2222-0000-0000-000000000001','b1000000-0000-0000-0000-00000000000a','b1000000-1111-0000-0000-000000000001','b1000000-0000-0000-0000-00000000000a','TL-A1','TL Client A1',false),
  ('b1000000-2222-0000-0000-000000000002','b1000000-0000-0000-0000-00000000000b','b1000000-1111-0000-0000-000000000001','b1000000-0000-0000-0000-00000000000b','TL-A2','TL Restricted',true);
INSERT INTO debtverge_communications (case_id, thread_id, channel, direction, body) VALUES
  ('b1000000-2222-0000-0000-000000000001','b1000000-3333-0000-0000-000000000001','email','inbound','hello'),
  ('b1000000-2222-0000-0000-000000000002','b1000000-3333-0000-0000-000000000002','email','inbound','private');

SET LOCAL ROLE anon;
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_thread_labels_list(); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 1: anon listed labels'; END IF;
END $$;
RESET ROLE;

-- adviser: default statuses; sets status and tags (tidied); bad input refused
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"b1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; l jsonb; BEGIN
  IF (dv_thread_status_list()->>'is_default')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'FAIL 2: expected default statuses'; END IF;
  PERFORM dv_thread_label_set('b1000000-3333-0000-0000-000000000001', 'waiting_on_client', ARRAY['  Priority ','priority','Hardship']);
  l := dv_thread_labels_list();
  IF jsonb_array_length(l) <> 1 OR l->0->>'status' <> 'waiting_on_client' OR jsonb_array_length(l->0->'tags') <> 2 THEN RAISE EXCEPTION 'FAIL 3: labels not stored tidy: %', l; END IF;
  BEGIN PERFORM dv_thread_label_set('b1000000-3333-0000-0000-000000000001', 'made_up', '{}'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 4: unknown status accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_thread_label_set('b1000000-3333-0000-0000-000000000001', 'open', ARRAY['bad!tag']); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 5: bad tag accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_thread_label_set('b1000000-3333-0000-0000-000000000001', 'open', ARRAY['a','b','c','d','e','f','g','h','i','j','k']); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 6: more than 10 tags accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_thread_label_set('b1000000-3333-0000-0000-000000000002', 'open', '{}'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 7: adviser labelled a restricted case thread'; END IF;
  ok := false;
  BEGIN PERFORM dv_thread_status_save('[{"label":"Mine"}]'::jsonb); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 8: adviser changed the status list'; END IF;
  ok := false;
  BEGIN PERFORM * FROM dv_thread_labels; EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 9: direct table read allowed'; END IF;
END $$;

-- manager: sets a custom list; the old default keys are no longer selectable; restricted thread can be labelled by its owner
SELECT set_config('request.jwt.claims','{"sub":"b1000000-0000-0000-0000-00000000000b","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  PERFORM dv_thread_status_save('[{"key":"chase","label":"Chasing documents","tone":"amber"},{"label":"Done","tone":"emerald"}]'::jsonb);
  IF jsonb_array_length(dv_thread_status_list()->'statuses') <> 2 THEN RAISE EXCEPTION 'FAIL 10: custom list not saved'; END IF;
  PERFORM dv_thread_label_set('b1000000-3333-0000-0000-000000000002', 'chase', ARRAY['private']);
  PERFORM dv_thread_label_set('b1000000-3333-0000-0000-000000000001', 'chase', '{}');
  BEGIN PERFORM dv_thread_label_set('b1000000-3333-0000-0000-000000000001', 'open', '{}'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 11: a status no longer in the list was accepted'; END IF;
END $$;

-- adviser still cannot see the restricted thread's labels
SELECT set_config('request.jwt.claims','{"sub":"b1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ BEGIN
  IF jsonb_array_length(dv_thread_labels_list()) <> 1 THEN RAISE EXCEPTION 'FAIL 12: adviser sees labels of a restricted case'; END IF;
END $$;

-- other firm: sees nothing, cannot label Firm A's thread
SELECT set_config('request.jwt.claims','{"sub":"b2000000-0000-0000-0000-00000000000d","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  IF jsonb_array_length(dv_thread_labels_list()) <> 0 THEN RAISE EXCEPTION 'FAIL 13: another firm sees labels'; END IF;
  IF (dv_thread_status_list()->>'is_default')::boolean IS NOT TRUE THEN RAISE EXCEPTION 'FAIL 14: another firm got Firm A''s statuses'; END IF;
  BEGIN PERFORM dv_thread_label_set('b1000000-3333-0000-0000-000000000001', 'open', '{}'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 15: another firm labelled a thread'; END IF;
END $$;

RESET ROLE;
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN DELETE FROM dv_thread_labels; EXCEPTION WHEN OTHERS THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 16: labels were deleted'; END IF;
END $$;

SELECT 'ALL TESTS PASSED' AS result;
ROLLBACK;
