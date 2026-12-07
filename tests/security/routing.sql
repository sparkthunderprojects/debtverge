-- routing security test (Communications: groups, availability, automatic and manual assignment, group queue)
-- Paste into the Supabase SQL editor / execute_sql. Runs in a transaction and rolls back.
-- Ends with 'ALL TESTS PASSED' or raises a named FAIL.
BEGIN;

INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at) VALUES
  ('c1000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rt-a@test.invalid','x',now(),now()),
  ('c1000000-0000-0000-0000-00000000000b','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rt-b@test.invalid','x',now(),now()),
  ('c1000000-0000-0000-0000-00000000000c','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rt-mgr@test.invalid','x',now(),now()),
  ('c2000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-000000000000','authenticated','authenticated','rt-other@test.invalid','x',now(),now())
ON CONFLICT (id) DO NOTHING;
INSERT INTO organizations (id, name, slug, owner_id) VALUES
  ('c1000000-1111-0000-0000-000000000001','RT Firm A','rt-firm-a','c1000000-0000-0000-0000-00000000000c'),
  ('c2000000-1111-0000-0000-000000000002','RT Firm B','rt-firm-b','c2000000-0000-0000-0000-00000000000d');
SELECT seed_debtverge_roles('c1000000-1111-0000-0000-000000000001');
SELECT seed_debtverge_roles('c2000000-1111-0000-0000-000000000002');
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'c1000000-1111-0000-0000-000000000001', u.id, r.id FROM (VALUES
  ('c1000000-0000-0000-0000-00000000000a'::uuid,'Advisor'),
  ('c1000000-0000-0000-0000-00000000000b'::uuid,'Advisor'),
  ('c1000000-0000-0000-0000-00000000000c'::uuid,'Team Manager')) u(id,rn)
JOIN rbac_roles r ON r.organization_id = 'c1000000-1111-0000-0000-000000000001' AND r.name = u.rn;
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'c2000000-1111-0000-0000-000000000002','c2000000-0000-0000-0000-00000000000d', r.id
  FROM rbac_roles r WHERE r.organization_id='c2000000-1111-0000-0000-000000000002' AND r.name='Team Manager';
INSERT INTO debt_cases (id, user_id, organization_id, assigned_to, case_number, debtor_name, is_restricted) VALUES
  ('c1000000-2222-0000-0000-000000000001','c1000000-0000-0000-0000-00000000000c','c1000000-1111-0000-0000-000000000001',NULL,'RT-1','RT Client 1',false),
  ('c1000000-2222-0000-0000-000000000002','c1000000-0000-0000-0000-00000000000c','c1000000-1111-0000-0000-000000000001',NULL,'RT-2','RT Client 2',false),
  ('c1000000-2222-0000-0000-000000000003','c1000000-0000-0000-0000-00000000000c','c1000000-1111-0000-0000-000000000001',NULL,'RT-3','RT Client 3',false);

-- anon is shut out
SET LOCAL ROLE anon;
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_routing_overview(); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 1: anon read routing'; END IF;
END $$;
RESET ROLE;

SET LOCAL ROLE authenticated;
-- adviser cannot make groups
SELECT set_config('request.jwt.claims','{"sub":"c1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_routing_group_save(NULL,'Sneaky','auto','[]'::jsonb,true); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 2: adviser made a group'; END IF;
END $$;

-- manager: makes groups; bad input refused; direct table read refused
SELECT set_config('request.jwt.claims','{"sub":"c1000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
DO $$ DECLARE g1 uuid; g2 uuid; ok boolean := false; BEGIN
  g1 := dv_routing_group_save(NULL,'Front line','auto','[{"user_id":"c1000000-0000-0000-0000-00000000000a","priority":5},{"user_id":"c1000000-0000-0000-0000-00000000000b","priority":9}]'::jsonb,true);
  g2 := dv_routing_group_save(NULL,'Specialist','manual','[{"user_id":"c1000000-0000-0000-0000-00000000000a","priority":5}]'::jsonb,true);
  PERFORM set_config('rt.g1', g1::text, true); PERFORM set_config('rt.g2', g2::text, true);
  BEGIN PERFORM dv_routing_group_save(NULL,'Bad pri','auto','[{"user_id":"c1000000-0000-0000-0000-00000000000a","priority":99}]'::jsonb,true); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 3: priority 99 accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_routing_group_save(NULL,'Outsider','auto','[{"user_id":"c2000000-0000-0000-0000-00000000000d","priority":5}]'::jsonb,true); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 4: a member from another firm was accepted'; END IF;
  ok := false;
  BEGIN PERFORM * FROM dv_routing_groups; EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 5: direct table read allowed'; END IF;
END $$;

-- availability: own only (managers may set others); bad hours refused
SELECT set_config('request.jwt.claims','{"sub":"c1000000-0000-0000-0000-00000000000b","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  PERFORM dv_availability_set(NULL, false, 25, NULL, NULL, '{1,2,3,4,5}');
  BEGIN PERFORM dv_availability_set('c1000000-0000-0000-0000-00000000000a', false, 25, NULL, NULL, '{1}'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 6: adviser changed a colleague''s availability'; END IF;
  ok := false;
  BEGIN PERFORM dv_availability_set(NULL, true, 25, '18:00', '09:00', '{1}'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 7: end before start accepted'; END IF;
END $$;

-- adviser A takes only 1 open case at a time
SELECT set_config('request.jwt.claims','{"sub":"c1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
SELECT dv_availability_set(NULL, true, 1, NULL, NULL, '{1,2,3,4,5,6,7}');

-- manager routes case 1 to Front line: B is highest priority but not accepting, so A gets it
SELECT set_config('request.jwt.claims','{"sub":"c1000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
DO $$ DECLARE r jsonb; BEGIN
  r := dv_route_case('c1000000-2222-0000-0000-000000000001', current_setting('rt.g1')::uuid);
  IF (r->>'queued')::boolean OR (r->>'assigned_to') <> 'c1000000-0000-0000-0000-00000000000a' THEN RAISE EXCEPTION 'FAIL 8: case 1 should go to A, got %', r; END IF;
  -- A is now at their limit of 1, B is switched off: case 2 waits in the queue
  r := dv_route_case('c1000000-2222-0000-0000-000000000002', current_setting('rt.g1')::uuid);
  IF NOT (r->>'queued')::boolean THEN RAISE EXCEPTION 'FAIL 9: case 2 should be queued, got %', r; END IF;
  -- manual group never assigns by itself
  r := dv_route_case('c1000000-2222-0000-0000-000000000003', current_setting('rt.g2')::uuid);
  IF NOT (r->>'queued')::boolean THEN RAISE EXCEPTION 'FAIL 10: manual group assigned a case'; END IF;
END $$;

-- adviser A sees the queue (2 cases); B (not in manual group, but in Front line) sees 1; claim respects the limit
SELECT set_config('request.jwt.claims','{"sub":"c1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  IF jsonb_array_length(dv_route_queue()) <> 2 THEN RAISE EXCEPTION 'FAIL 11: A should see 2 queued cases'; END IF;
  BEGIN PERFORM dv_route_claim('c1000000-2222-0000-0000-000000000002'); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 12: A claimed past their limit'; END IF;
  PERFORM dv_availability_set(NULL, true, 5, NULL, NULL, '{1,2,3,4,5,6,7}');
  PERFORM dv_route_claim('c1000000-2222-0000-0000-000000000002');
  IF jsonb_array_length(dv_route_queue()) <> 1 THEN RAISE EXCEPTION 'FAIL 13: claim did not take the case off the queue'; END IF;
  ok := false;
  BEGIN PERFORM dv_route_claim('c1000000-2222-0000-0000-000000000002'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 14: a case was claimed twice'; END IF;
END $$;

-- B is not a member of the manual group, so cannot claim from it, and cannot see it
SELECT set_config('request.jwt.claims','{"sub":"c1000000-0000-0000-0000-00000000000b","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_route_claim('c1000000-2222-0000-0000-000000000003'); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 15: a non-member claimed from a group'; END IF;
  ok := false;
  BEGIN PERFORM dv_route_case('c1000000-2222-0000-0000-000000000003', current_setting('rt.g1')::uuid); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 16: an adviser with no rights routed a case'; END IF;
END $$;

-- other firm sees and touches nothing
SELECT set_config('request.jwt.claims','{"sub":"c2000000-0000-0000-0000-00000000000d","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  IF jsonb_array_length(dv_routing_overview()->'groups') <> 0 THEN RAISE EXCEPTION 'FAIL 17: another firm sees groups'; END IF;
  IF jsonb_array_length(dv_route_queue()) <> 0 THEN RAISE EXCEPTION 'FAIL 18: another firm sees the queue'; END IF;
  BEGIN PERFORM dv_route_case('c1000000-2222-0000-0000-000000000003', current_setting('rt.g1')::uuid); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 19: another firm routed a case'; END IF;
END $$;

-- removing a member keeps the row (switched off); deleting a group is blocked
SELECT set_config('request.jwt.claims','{"sub":"c1000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
SELECT dv_routing_group_save(current_setting('rt.g1')::uuid,'Front line','auto','[{"user_id":"c1000000-0000-0000-0000-00000000000a","priority":5}]'::jsonb,true);
RESET ROLE;
DO $$ DECLARE ok boolean := false; BEGIN
  IF (SELECT count(*) FROM dv_routing_members WHERE group_id = current_setting('rt.g1')::uuid AND user_id = 'c1000000-0000-0000-0000-00000000000b' AND NOT is_active) <> 1 THEN RAISE EXCEPTION 'FAIL 20: removed member row missing'; END IF;
  BEGIN DELETE FROM dv_routing_groups WHERE id = current_setting('rt.g1')::uuid; EXCEPTION WHEN OTHERS THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 21: a group was deleted'; END IF;
END $$;

SELECT 'ALL TESTS PASSED' AS result;
ROLLBACK;
