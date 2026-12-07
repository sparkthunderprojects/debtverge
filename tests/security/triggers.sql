-- triggers security test (Communications: automation rules with internal-only actions)
-- Paste into the Supabase SQL editor / execute_sql. Runs in a transaction and rolls back.
-- Ends with 'ALL TESTS PASSED' or raises a named FAIL.
BEGIN;

INSERT INTO auth.users (id, instance_id, aud, role, email, encrypted_password, created_at, updated_at) VALUES
  ('d1000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-000000000000','authenticated','authenticated','tg-a@test.invalid','x',now(),now()),
  ('d1000000-0000-0000-0000-00000000000c','00000000-0000-0000-0000-000000000000','authenticated','authenticated','tg-mgr@test.invalid','x',now(),now()),
  ('d2000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-000000000000','authenticated','authenticated','tg-other@test.invalid','x',now(),now())
ON CONFLICT (id) DO NOTHING;
INSERT INTO organizations (id, name, slug, owner_id) VALUES
  ('d1000000-1111-0000-0000-000000000001','TG Firm A','tg-firm-a','d1000000-0000-0000-0000-00000000000c'),
  ('d2000000-1111-0000-0000-000000000002','TG Firm B','tg-firm-b','d2000000-0000-0000-0000-00000000000d');
SELECT seed_debtverge_roles('d1000000-1111-0000-0000-000000000001');
SELECT seed_debtverge_roles('d2000000-1111-0000-0000-000000000002');
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'd1000000-1111-0000-0000-000000000001', u.id, r.id FROM (VALUES
  ('d1000000-0000-0000-0000-00000000000a'::uuid,'Advisor'),
  ('d1000000-0000-0000-0000-00000000000c'::uuid,'Team Manager')) u(id,rn)
JOIN rbac_roles r ON r.organization_id = 'd1000000-1111-0000-0000-000000000001' AND r.name = u.rn;
INSERT INTO organization_users (organization_id, user_id, role_id)
SELECT 'd2000000-1111-0000-0000-000000000002','d2000000-0000-0000-0000-00000000000d', r.id
  FROM rbac_roles r WHERE r.organization_id='d2000000-1111-0000-0000-000000000002' AND r.name='Team Manager';
INSERT INTO debt_cases (id, user_id, organization_id, assigned_to, case_number, debtor_name, is_restricted) VALUES
  ('d1000000-2222-0000-0000-000000000001','d1000000-0000-0000-0000-00000000000c','d1000000-1111-0000-0000-000000000001',NULL,'TG-1','TG Client 1',false),
  ('d2000000-2222-0000-0000-000000000002','d2000000-0000-0000-0000-00000000000d','d2000000-1111-0000-0000-000000000002',NULL,'TG-B1','TG Other Client',false);

-- anon is shut out
SET LOCAL ROLE anon;
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_trigger_list(); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 1: anon listed triggers'; END IF;
END $$;
RESET ROLE;

-- adviser cannot make or run triggers
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"d1000000-0000-0000-0000-00000000000a","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_trigger_save(NULL,'Sneaky',NULL,'inbound_message','all','[{"field":"unread","op":"yes"}]'::jsonb,'[{"type":"add_tag","value":"x"}]'::jsonb,true); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 2: adviser made a trigger'; END IF;
  ok := false;
  BEGIN PERFORM dv_triggers_run_now(); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 3: adviser ran triggers'; END IF;
END $$;

-- manager: bad definitions refused (unknown condition, no conditions, unknown status, client-facing action, other firm's adviser), then two good triggers
SELECT set_config('request.jwt.claims','{"sub":"d1000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
DO $$ DECLARE t1 uuid; t2 uuid; ok boolean := false; BEGIN
  BEGIN PERFORM dv_trigger_save(NULL,'Bad field',NULL,'timed','all','[{"field":"password","op":"is","value":"x"}]'::jsonb,'[{"type":"add_tag","value":"x"}]'::jsonb,true); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 4: unknown condition accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_trigger_save(NULL,'No rules',NULL,'timed','all','[]'::jsonb,'[{"type":"add_tag","value":"x"}]'::jsonb,true); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 5: a trigger with no conditions was accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_trigger_save(NULL,'Bad status',NULL,'timed','all','[{"field":"unread","op":"yes"}]'::jsonb,'[{"type":"set_status","value":"nonsense"}]'::jsonb,true); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 6: unknown status accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_trigger_save(NULL,'Send email',NULL,'timed','all','[{"field":"unread","op":"yes"}]'::jsonb,'[{"type":"send_email","value":"hi"}]'::jsonb,true); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 7: a client-facing action was accepted'; END IF;
  ok := false;
  BEGIN PERFORM dv_trigger_save(NULL,'Outsider',NULL,'timed','all','[{"field":"unread","op":"yes"}]'::jsonb,'[{"type":"assign","value":"d2000000-0000-0000-0000-00000000000d"}]'::jsonb,true); EXCEPTION WHEN SQLSTATE '22023' THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 8: assigning to another firm was accepted'; END IF;
  ok := false;
  BEGIN PERFORM * FROM dv_triggers; EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 9: direct table read allowed'; END IF;
  t1 := dv_trigger_save(NULL,'Escalate new mail','On every client message','inbound_message','all','[{"field":"channel","op":"is","value":"email"}]'::jsonb,
    '[{"type":"set_status","value":"escalated"},{"type":"add_tag","value":"urgent"},{"type":"add_note","value":"auto note"}]'::jsonb,true);
  t2 := dv_trigger_save(NULL,'Stale inbound',NULL,'timed','all','[{"field":"hours_since_update","op":"more_than","value":"24"},{"field":"last_direction","op":"is","value":"inbound"}]'::jsonb,
    '[{"type":"add_tag","value":"stale"}]'::jsonb,true);
  PERFORM set_config('tg.t1', t1::text, true); PERFORM set_config('tg.t2', t2::text, true);
END $$;
RESET ROLE;

-- a client email arrives: the inbound trigger acts once and sends nothing to the client
INSERT INTO debtverge_communications (id, case_id, thread_id, channel, direction, sender_name, sender_type, body, status)
VALUES ('d1000000-4444-0000-0000-000000000001','d1000000-2222-0000-0000-000000000001','d1000000-3333-0000-0000-000000000001','email','inbound','Client','client','hello','delivered');
DO $$ BEGIN
  IF (SELECT status_key FROM dv_thread_labels WHERE thread_id = 'd1000000-3333-0000-0000-000000000001') IS DISTINCT FROM 'escalated' THEN RAISE EXCEPTION 'FAIL 10: status not set'; END IF;
  IF NOT coalesce((SELECT 'urgent' = ANY (tags) FROM dv_thread_labels WHERE thread_id = 'd1000000-3333-0000-0000-000000000001'), false) THEN RAISE EXCEPTION 'FAIL 11: tag not added'; END IF;
  IF (SELECT count(*) FROM debtverge_communications WHERE thread_id = 'd1000000-3333-0000-0000-000000000001' AND channel = 'internal_note' AND body = 'auto note') <> 1 THEN RAISE EXCEPTION 'FAIL 12: note not added'; END IF;
  IF (SELECT times_used FROM dv_triggers WHERE id = current_setting('tg.t1')::uuid) <> 1 THEN RAISE EXCEPTION 'FAIL 13: times_used wrong'; END IF;
  IF (SELECT count(*) FROM debtverge_communications WHERE thread_id = 'd1000000-3333-0000-0000-000000000001' AND direction = 'outbound' AND channel <> 'internal_note') <> 0 THEN RAISE EXCEPTION 'FAIL 14: a trigger sent something to the client'; END IF;
END $$;

-- time passes: the timed trigger fires once for this message, not twice; the private note did not reset the clock
UPDATE debtverge_communications SET created_at = now() - interval '2 days' WHERE id = 'd1000000-4444-0000-0000-000000000001';
SET LOCAL ROLE authenticated;
SELECT set_config('request.jwt.claims','{"sub":"d1000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
DO $$ DECLARE n1 int; n2 int; BEGIN
  n1 := dv_triggers_run_now(); n2 := dv_triggers_run_now();
  IF n1 <> 1 THEN RAISE EXCEPTION 'FAIL 15: timed run should act once, acted %', n1; END IF;
  IF n2 <> 0 THEN RAISE EXCEPTION 'FAIL 16: timed run repeated itself, acted %', n2; END IF;
  IF jsonb_array_length(dv_trigger_log(current_setting('tg.t2')::uuid)) <> 1 THEN RAISE EXCEPTION 'FAIL 17: log should hold 1 entry'; END IF;
END $$;

-- other firm: sees none, cannot read the log or change a trigger
SELECT set_config('request.jwt.claims','{"sub":"d2000000-0000-0000-0000-00000000000d","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  IF jsonb_array_length(dv_trigger_list()->'triggers') <> 0 THEN RAISE EXCEPTION 'FAIL 18: another firm sees triggers'; END IF;
  IF jsonb_array_length(dv_trigger_log(current_setting('tg.t2')::uuid)) <> 0 THEN RAISE EXCEPTION 'FAIL 19: another firm reads the log'; END IF;
  BEGIN PERFORM dv_trigger_save(current_setting('tg.t1')::uuid,'Hijack',NULL,'timed','all','[{"field":"unread","op":"yes"}]'::jsonb,'[{"type":"add_tag","value":"x"}]'::jsonb,true); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 20: another firm edited a trigger'; END IF;
END $$;

-- the all-firms runner is not callable by clients; triggers cannot be deleted
SELECT set_config('request.jwt.claims','{"sub":"d1000000-0000-0000-0000-00000000000c","role":"authenticated"}',true);
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN PERFORM dv_triggers_run_timed(NULL); EXCEPTION WHEN insufficient_privilege THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 21: the all-firms runner is callable by clients'; END IF;
END $$;
RESET ROLE;
DO $$ DECLARE ok boolean := false; BEGIN
  BEGIN DELETE FROM dv_triggers WHERE id = current_setting('tg.t1')::uuid; EXCEPTION WHEN OTHERS THEN ok := true; END;
  IF NOT ok THEN RAISE EXCEPTION 'FAIL 22: a trigger was deleted'; END IF;
END $$;

SELECT 'ALL TESTS PASSED' AS result;
ROLLBACK;
