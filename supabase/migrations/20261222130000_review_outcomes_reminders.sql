-- Review outcomes with automatic follow-through, no-answer counting, overdue reviews, and client appointment reminders with a confirm / rearrange link.

ALTER TABLE public.case_appointments
  ADD COLUMN IF NOT EXISTS outcome text CHECK (outcome IN ('no_change','increase_agreed','increase_declined','circumstances_changed','other')),
  ADD COLUMN IF NOT EXISTS actual_minutes int CHECK (actual_minutes BETWEEN 1 AND 480),
  ADD COLUMN IF NOT EXISTS reminder_queued_at timestamptz,
  ADD COLUMN IF NOT EXISTS client_response text CHECK (client_response IN ('confirmed','rearrange')),
  ADD COLUMN IF NOT EXISTS client_response_at timestamptz,
  ADD COLUMN IF NOT EXISTS client_response_note text CHECK (length(client_response_note) <= 500),
  ADD COLUMN IF NOT EXISTS link_hash text;
CREATE UNIQUE INDEX IF NOT EXISTS uq_case_appts_link ON public.case_appointments (link_hash) WHERE link_hash IS NOT NULL;
ALTER TABLE public.comms_outbox ADD COLUMN IF NOT EXISTS appointment_id uuid REFERENCES public.case_appointments(id);
CREATE INDEX IF NOT EXISTS comms_outbox_appt_idx ON public.comms_outbox (appointment_id) WHERE appointment_id IS NOT NULL;

-- A changed time or a closed appointment makes any unsent reminder wrong: cancel it, and start the reminder cycle again for a new time.
CREATE OR REPLACE FUNCTION public.dv_appt_reminder_reset() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
  IF NEW.starts_at IS DISTINCT FROM OLD.starts_at THEN
    NEW.reminder_queued_at := NULL; NEW.client_response := NULL; NEW.client_response_at := NULL; NEW.client_response_note := NULL; NEW.link_hash := NULL;
  END IF;
  IF NEW.starts_at IS DISTINCT FROM OLD.starts_at OR NEW.status <> 'scheduled' THEN
    UPDATE comms_outbox SET status = 'cancelled', error = 'appointment changed' WHERE appointment_id = NEW.id AND status = 'queued';
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_appt_reminder_reset ON public.case_appointments;
CREATE TRIGGER trg_appt_reminder_reset BEFORE UPDATE ON public.case_appointments FOR EACH ROW EXECUTE FUNCTION public.dv_appt_reminder_reset();

-- ---------- finish a call and record what came of it ----------
-- One step: closes the appointment, writes the case note, and (for a review call) completes or reopens the review and raises the follow-up tasks.
CREATE OR REPLACE FUNCTION public.dv_appt_outcome(p_id uuid, p_outcome text, p_note text, p_minutes int DEFAULT NULL, p_follow_up_days int DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a case_appointments; r case_reviews; c debt_cases; res text := 'none'; label text;
BEGIN
  SELECT * INTO a FROM case_appointments WHERE id = p_id FOR UPDATE;
  IF a.id IS NULL OR NOT dv_can_edit_case(a.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF a.status <> 'scheduled' THEN RAISE EXCEPTION 'this appointment is already closed' USING ERRCODE = '22023'; END IF;
  IF p_outcome IS NULL OR p_outcome NOT IN ('no_change','increase_agreed','increase_declined','circumstances_changed','other') THEN RAISE EXCEPTION 'choose how the call went' USING ERRCODE = '22023'; END IF;
  IF p_note IS NULL OR length(btrim(p_note)) < 5 THEN RAISE EXCEPTION 'record what was discussed and agreed' USING ERRCODE = '22023'; END IF;
  IF length(p_note) > 2000 THEN RAISE EXCEPTION 'keep the note under 2000 characters' USING ERRCODE = '22023'; END IF;
  IF p_minutes IS NOT NULL AND (p_minutes < 1 OR p_minutes > 480) THEN RAISE EXCEPTION 'call length must be 1 to 480 minutes' USING ERRCODE = '22023'; END IF;
  IF p_follow_up_days IS NOT NULL AND (p_follow_up_days < 1 OR p_follow_up_days > 90) THEN RAISE EXCEPTION 'follow up in 1 to 90 days' USING ERRCODE = '22023'; END IF;
  SELECT * INTO c FROM debt_cases WHERE id = a.case_id;
  IF a.review_id IS NOT NULL THEN SELECT * INTO r FROM case_reviews WHERE id = a.review_id FOR UPDATE; END IF;
  IF p_outcome IN ('increase_agreed','increase_declined') AND (r.id IS NULL OR NOT r.increase_proposed OR r.status IN ('completed','cancelled')) THEN
    RAISE EXCEPTION 'this call is not linked to an open review that proposes a higher payment' USING ERRCODE = '22023';
  END IF;
  IF p_outcome = 'no_change' AND r.id IS NOT NULL AND r.status NOT IN ('completed','cancelled') AND r.increase_proposed THEN
    RAISE EXCEPTION 'this review proposes a higher payment: say whether the client agreed or declined' USING ERRCODE = '22023';
  END IF;
  label := CASE p_outcome WHEN 'no_change' THEN 'Payment unchanged' WHEN 'increase_agreed' THEN 'Client agreed to a higher payment' WHEN 'increase_declined' THEN 'Client declined a higher payment'
                          WHEN 'circumstances_changed' THEN 'Circumstances have changed' ELSE 'Other' END;

  UPDATE case_appointments SET status = 'completed', outcome = p_outcome, outcome_note = btrim(p_note), actual_minutes = p_minutes, closed_by = auth.uid(), closed_at = now() WHERE id = p_id;
  INSERT INTO case_notes (organization_id, case_id, kind, body, direction, outcome, created_by)
  VALUES (a.organization_id, a.case_id, CASE WHEN a.kind = 'visit' THEN 'meeting' ELSE 'call' END, btrim(p_note), 'outbound', label, auth.uid());

  IF r.id IS NOT NULL AND r.status NOT IN ('completed','cancelled') THEN
    UPDATE case_reviews SET call_appointment_id = a.id WHERE id = r.id;
    IF p_outcome = 'increase_agreed' THEN
      PERFORM dv_review_complete(r.id, true, p_note); res := 'completed';
      INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
      VALUES (a.case_id, a.organization_id, 'Send the client written confirmation of the new payment they agreed on the call', 'task', current_date + 1, 'open', a.assigned_to, 'auto', 'appt:' || a.id || ':confirm', auth.uid()) ON CONFLICT DO NOTHING;
    ELSIF p_outcome = 'increase_declined' THEN
      PERFORM dv_review_complete(r.id, false, p_note); res := 'completed';
    ELSIF p_outcome = 'no_change' THEN
      IF r.proposed_payment IS NOT NULL AND r.status <> 'due' THEN PERFORM dv_review_complete(r.id, NULL, p_note); res := 'completed';
      ELSE UPDATE case_reviews SET status = 'due', call_appointment_id = NULL WHERE id = r.id; res := 'open'; END IF;
    ELSIF p_outcome = 'circumstances_changed' THEN
      UPDATE case_reviews SET status = 'due', call_appointment_id = NULL, proposed_payment = NULL, increase_proposed = false, client_agreed = NULL, due_on = least(due_on, current_date + 14) WHERE id = r.id;
      INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
      VALUES (a.case_id, a.organization_id, 'Circumstances changed on the call: update income and spending, then redo the review', 'task', current_date + 3, 'open', a.assigned_to, 'auto', 'appt:' || a.id || ':recheck', auth.uid()) ON CONFLICT DO NOTHING;
      res := 'open';
    ELSE
      UPDATE case_reviews SET call_appointment_id = NULL, status = CASE WHEN increase_proposed THEN 'call_needed' WHEN proposed_payment IS NOT NULL THEN 'ready_to_complete' ELSE 'due' END WHERE id = r.id;
      res := 'open';
    END IF;
  END IF;

  IF p_follow_up_days IS NOT NULL THEN
    INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
    VALUES (a.case_id, a.organization_id, 'Follow-up call arranged on the last call', 'call', current_date + p_follow_up_days, 'open', a.assigned_to, 'auto', 'appt:' || a.id || ':followup', auth.uid()) ON CONFLICT DO NOTHING;
  END IF;
  RETURN jsonb_build_object('review', res, 'follow_up', p_follow_up_days IS NOT NULL);
END $$;

-- No answer: counts the attempt, writes a case note, and tells the screen whether it is time to rebook or the third try has closed it.
CREATE OR REPLACE FUNCTION public.dv_appt_no_answer(p_id uuid, p_note text DEFAULT NULL) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a case_appointments;
BEGIN
  PERFORM dv_appt_update(p_id, 'no_answer', p_note, NULL);
  SELECT * INTO a FROM case_appointments WHERE id = p_id;
  INSERT INTO case_notes (organization_id, case_id, kind, body, direction, outcome, created_by)
  VALUES (a.organization_id, a.case_id, 'call', 'Rang the client: no answer (attempt ' || a.attempts || ' of 3).' || CASE WHEN nullif(btrim(coalesce(p_note,'')),'') IS NOT NULL THEN ' ' || btrim(p_note) ELSE '' END, 'outbound', 'No answer', auth.uid());
  RETURN jsonb_build_object('attempts', a.attempts, 'closed', a.status <> 'scheduled');
END $$;

-- ---------- overdue reviews ----------
CREATE OR REPLACE FUNCTION public.dv_reviews_overdue() RETURNS TABLE (id uuid, case_id uuid, case_number text, client text, due_on date, days_overdue int, status text, increase_proposed boolean, adviser text, adviser_id uuid, call_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org(); today date := (now() AT TIME ZONE 'Europe/London')::date;
BEGIN
  IF o IS NULL OR NOT dv_is_org_member(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  SELECT r.id, r.case_id, c.case_number, c.debtor_name, r.due_on, (today - r.due_on)::int, r.status, r.increase_proposed, coalesce(pr.full_name, pr.email), c.assigned_to,
         (SELECT x.starts_at FROM case_appointments x WHERE x.id = r.call_appointment_id AND x.status = 'scheduled')
    FROM case_reviews r JOIN debt_cases c ON c.id = r.case_id AND c.deleted_at IS NULL LEFT JOIN profiles pr ON pr.id = c.assigned_to
   WHERE r.organization_id = o AND r.status NOT IN ('completed','cancelled') AND r.due_on < today AND dv_can_read_case(c.id)
   ORDER BY r.due_on LIMIT 200;
END $$;

-- ---------- calendar feed now carries outcomes and what the client answered ----------
DROP FUNCTION IF EXISTS public.dv_calendar(timestamptz, timestamptz);
CREATE OR REPLACE FUNCTION public.dv_calendar(p_from timestamptz, p_to timestamptz)
RETURNS TABLE (id uuid, case_id uuid, case_number text, client text, kind text, starts_at timestamptz, duration_minutes int, assigned_to uuid, adviser text, purpose text, status text, review_id uuid, attempts int, busy boolean,
               outcome text, outcome_note text, client_response text, client_note text, reminder_queued_at timestamptz)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org();
BEGIN
  IF o IS NULL OR NOT dv_is_org_member(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_to - p_from > interval '45 days' THEN RAISE EXCEPTION 'choose a shorter range' USING ERRCODE = '22023'; END IF;
  RETURN QUERY
  SELECT a.id,
         CASE WHEN rd.ok THEN a.case_id END, CASE WHEN rd.ok THEN c.case_number END, CASE WHEN rd.ok THEN c.debtor_name END,
         a.kind, a.starts_at, a.duration_minutes, a.assigned_to, coalesce(pr.full_name, pr.email),
         CASE WHEN rd.ok THEN a.purpose END, a.status, CASE WHEN rd.ok THEN a.review_id END, a.attempts, NOT rd.ok,
         CASE WHEN rd.ok THEN a.outcome END, CASE WHEN rd.ok THEN a.outcome_note END, CASE WHEN rd.ok THEN a.client_response END, CASE WHEN rd.ok THEN a.client_response_note END, CASE WHEN rd.ok THEN a.reminder_queued_at END
    FROM case_appointments a
    JOIN debt_cases c ON c.id = a.case_id AND c.deleted_at IS NULL
    LEFT JOIN profiles pr ON pr.id = a.assigned_to
    CROSS JOIN LATERAL (SELECT dv_can_read_case(c.id) AS ok) rd
   WHERE a.organization_id = o AND a.status IN ('scheduled','completed','no_answer') AND a.starts_at >= p_from AND a.starts_at < p_to
   ORDER BY a.starts_at LIMIT 1500;
END $$;

-- ---------- the client's answer to a reminder (shared by the email link and the portal) ----------
CREATE OR REPLACE FUNCTION public.appt_apply_response(p_id uuid, p_action text, p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a case_appointments; note text := nullif(btrim(coalesce(p_note,'')), '');
BEGIN
  IF p_action NOT IN ('confirm','rearrange') THEN RAISE EXCEPTION 'unknown answer' USING ERRCODE = '22023'; END IF;
  IF note IS NOT NULL AND length(note) > 500 THEN RAISE EXCEPTION 'please keep your message under 500 characters' USING ERRCODE = '22023'; END IF;
  SELECT * INTO a FROM case_appointments WHERE id = p_id FOR UPDATE;
  IF a.id IS NULL OR a.status <> 'scheduled' OR a.starts_at < now() - interval '1 hour' THEN RAISE EXCEPTION 'this appointment is no longer booked: please call us' USING ERRCODE = '22023'; END IF;
  UPDATE case_appointments SET client_response = CASE p_action WHEN 'confirm' THEN 'confirmed' ELSE 'rearrange' END, client_response_at = now(), client_response_note = note WHERE id = a.id;
  IF p_action = 'rearrange' THEN
    INSERT INTO case_tasks (case_id, organization_id, title, notes, kind, due_date, status, assigned_to, source, auto_key)
    VALUES (a.case_id, a.organization_id, 'Client asked to rearrange their appointment: contact them to agree a new time', note, 'call', current_date, 'open', a.assigned_to, 'auto', 'appt:' || a.id || ':rearrange:' || extract(epoch FROM now())::bigint);
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.appt_link_view(p_token text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a case_appointments; c debt_cases; adv text;
BEGIN
  PERFORM dv_rate_check('appt_link_view', 30, 60);
  IF p_token IS NULL OR p_token !~ '^[a-f0-9]{64}$' THEN RETURN jsonb_build_object('state', 'gone'); END IF;
  SELECT * INTO a FROM case_appointments WHERE link_hash = portal_hash(p_token);
  IF a.id IS NULL OR a.status <> 'scheduled' OR a.starts_at < now() - interval '1 hour' THEN RETURN jsonb_build_object('state', 'gone'); END IF;
  SELECT * INTO c FROM debt_cases WHERE id = a.case_id;
  SELECT split_part(coalesce(pr.full_name, ''), ' ', 1) INTO adv FROM profiles pr WHERE pr.id = a.assigned_to;
  RETURN jsonb_build_object('state', 'ok', 'firm', (SELECT name FROM organizations WHERE id = a.organization_id), 'first_name', split_part(c.debtor_name, ' ', 1), 'adviser_first_name', nullif(adv, ''),
    'starts_at', a.starts_at, 'minutes', a.duration_minutes, 'visit', a.kind = 'visit', 'response', a.client_response);
END $$;

CREATE OR REPLACE FUNCTION public.appt_link_respond(p_token text, p_action text, p_note text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE aid uuid;
BEGIN
  PERFORM dv_rate_check('appt_link_respond', 10, 60);
  IF p_token IS NULL OR p_token !~ '^[a-f0-9]{64}$' THEN RAISE EXCEPTION 'this link is not valid: please call us' USING ERRCODE = '22023'; END IF;
  SELECT id INTO aid FROM case_appointments WHERE link_hash = portal_hash(p_token);
  IF aid IS NULL THEN RAISE EXCEPTION 'this link is not valid: please call us' USING ERRCODE = '22023'; END IF;
  PERFORM appt_apply_response(aid, p_action, p_note);
END $$;

CREATE OR REPLACE FUNCTION public.portal_appt_respond(p_session text, p_appt uuid, p_action text, p_note text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session);
BEGIN
  IF NOT EXISTS (SELECT 1 FROM case_appointments WHERE id = p_appt AND case_id = a.case_id) THEN RAISE EXCEPTION 'appointment not found' USING ERRCODE = '22023'; END IF;
  PERFORM appt_apply_response(p_appt, p_action, p_note);
END $$;

CREATE OR REPLACE FUNCTION public.portal_overview(p_session text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session); c debt_cases; paid numeric; mand text; bs jsonb; rev text; adv text;
BEGIN
  SELECT * INTO c FROM debt_cases WHERE id = a.case_id;
  SELECT coalesce(sum(amount),0) INTO paid FROM debt_payments WHERE case_id = c.id;
  SELECT status INTO mand FROM client_mandates WHERE case_id = c.id ORDER BY created_at DESC LIMIT 1;
  SELECT jsonb_build_object('starts_on', starts_on, 'ends_on', ends_on, 'kind', kind) INTO bs FROM case_breathing_space WHERE case_id = c.id AND status = 'active' ORDER BY created_at DESC LIMIT 1;
  SELECT status INTO rev FROM case_reviews WHERE case_id = c.id AND status NOT IN ('completed','cancelled') ORDER BY created_at DESC LIMIT 1;
  SELECT split_part(coalesce(pr.full_name, ''), ' ', 1) INTO adv FROM profiles pr WHERE pr.id = c.assigned_to;
  RETURN jsonb_build_object(
    'firm', (SELECT name FROM organizations WHERE id = c.organization_id),
    'first_name', split_part(c.debtor_name, ' ', 1), 'full_name', c.debtor_name, 'reference', c.case_number, 'adviser_first_name', nullif(adv, ''),
    'plan_type', c.plan_type, 'total_debt', c.total_debt, 'paid_to_date', paid, 'remaining', greatest(c.total_debt - paid, 0),
    'monthly_payment', c.installment_amount, 'frequency', c.payment_frequency, 'next_due', c.next_due_date, 'direct_debit', mand, 'breathing_space', bs,
    'review_in_progress', CASE WHEN rev IS NULL THEN NULL WHEN rev IN ('call_needed','call_booked') THEN 'call' ELSE 'working' END,
    'payments', coalesce((SELECT jsonb_agg(jsonb_build_object('due_date', t.due_date, 'amount_due', t.amount_due, 'amount_paid', t.amount_paid, 'status', t.status, 'cleared_date', t.cleared_date) ORDER BY t.due_date DESC)
                          FROM (SELECT * FROM debt_payment_transactions WHERE case_id = c.id ORDER BY due_date DESC LIMIT 24) t), '[]'),
    'creditors', coalesce((SELECT jsonb_agg(jsonb_build_object('name', d.creditor_name, 'balance', d.current_balance, 'monthly_share', d.pro_rata_amount, 'status', d.status,
                            'ref_end', right(coalesce(d.account_reference,''), 4), 'sold_from', CASE WHEN d.original_creditor_name IS DISTINCT FROM d.creditor_name THEN d.original_creditor_name END) ORDER BY d.current_balance DESC)
                          FROM debt_creditors d WHERE d.case_id = c.id AND d.status NOT IN ('paid_in_full','written_off','statute_barred','sold_on')), '[]'),
    'appointments', coalesce((SELECT jsonb_agg(jsonb_build_object('id', x.id, 'response', x.client_response, 'starts_at', x.starts_at, 'minutes', x.duration_minutes, 'what', CASE x.kind WHEN 'annual_review_call' THEN 'Phone call about your yearly review' WHEN 'payment_change_call' THEN 'Phone call about your payment' WHEN 'welfare_call' THEN 'Check-in call' WHEN 'visit' THEN 'Visit' ELSE 'Phone call' END) ORDER BY x.starts_at)
                              FROM case_appointments x WHERE x.case_id = c.id AND x.status = 'scheduled' AND x.starts_at > now() - interval '1 hour' AND x.starts_at < now() + interval '90 days'), '[]'),
    'documents', coalesce((SELECT jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'created_at', d.created_at) ORDER BY d.created_at DESC) FROM case_documents d WHERE d.case_id = c.id AND d.client_visible AND d.storage_path IS NOT NULL), '[]'),
    'uploads', coalesce((SELECT jsonb_agg(jsonb_build_object('name', d.name, 'category', u.category, 'uploaded_at', u.uploaded_at, 'seen', u.reviewed_at IS NOT NULL) ORDER BY u.uploaded_at DESC)
                         FROM (SELECT * FROM client_portal_uploads WHERE case_id = c.id ORDER BY uploaded_at DESC LIMIT 30) u JOIN case_documents d ON d.id = u.document_id), '[]'),
    'messages', coalesce((SELECT jsonb_agg(jsonb_build_object('direction', m.direction, 'kind', m.kind, 'body', m.body, 'created_at', m.created_at) ORDER BY m.created_at DESC)
                          FROM (SELECT * FROM client_portal_messages WHERE case_id = c.id ORDER BY created_at DESC LIMIT 30) m), '[]')
  );
END $$;

-- ---------- reminders: queued the day before, in the daytime, by email (or text if there is no email) ----------
-- Rows go into comms_outbox; the existing sender delivers them once the firm's email/SMS provider is set up. Wording never mentions debt.
CREATE OR REPLACE FUNCTION public.dv_queue_appt_reminders() RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a record; n int := 0; tok text; firm text; first text; adv text; when_txt text; link text; em text; mob text; txt text; hr int := extract(hour FROM (now() AT TIME ZONE 'Europe/London'))::int;
BEGIN
  UPDATE comms_outbox o SET status = 'cancelled', error = 'appointment no longer pending'
   WHERE o.trigger = 'reminder' AND o.status = 'queued' AND o.appointment_id IS NOT NULL
     AND NOT EXISTS (SELECT 1 FROM case_appointments x WHERE x.id = o.appointment_id AND x.status = 'scheduled' AND x.starts_at > now());
  IF hr < 9 OR hr >= 19 THEN RETURN 0; END IF;
  FOR a IN SELECT x.id, x.organization_id, x.case_id, x.starts_at, x.assigned_to, x.kind, c.debtor_name
             FROM case_appointments x JOIN debt_cases c ON c.id = x.case_id AND c.deleted_at IS NULL
            WHERE x.status = 'scheduled' AND x.reminder_queued_at IS NULL AND x.starts_at > now() + interval '2 hours' AND x.starts_at <= now() + interval '30 hours'
            ORDER BY x.starts_at LIMIT 200
  LOOP
    tok := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
    UPDATE case_appointments SET reminder_queued_at = now(), link_hash = portal_hash(tok) WHERE id = a.id;
    SELECT nullif(btrim(coalesce(primary_email,'')),''), nullif(btrim(coalesce(mobile_phone,'')),'') INTO em, mob FROM debt_customer_profiles WHERE case_id = a.case_id;
    IF em IS NULL AND mob IS NULL THEN CONTINUE; END IF;
    SELECT name INTO firm FROM organizations WHERE id = a.organization_id;
    SELECT split_part(coalesce(pr.full_name, ''), ' ', 1) INTO adv FROM profiles pr WHERE pr.id = a.assigned_to;
    first := split_part(a.debtor_name, ' ', 1);
    when_txt := to_char(a.starts_at AT TIME ZONE 'Europe/London', 'FMDay FMDD FMMonth') || ' at ' || to_char(a.starts_at AT TIME ZONE 'Europe/London', 'HH24:MI');
    link := 'https://app.debtverge.com/appt/' || tok;
    IF em IS NOT NULL THEN
      txt := 'Hello ' || first || E',\n\nThis is a reminder of your ' || CASE WHEN a.kind = 'visit' THEN 'visit' ELSE 'phone call' END || ' with ' || coalesce(nullif(adv, ''), 'your adviser') || ' at ' || coalesce(firm, 'us') || ' on ' || when_txt || E'.\n\n'
             || E'Please let us know it still suits you, or ask us to change it:\n' || link || E'\n\nIf you cannot use the link, just call us.\n\n' || coalesce(firm, '');
      INSERT INTO comms_outbox (organization_id, case_id, channel, to_address, subject, body, trigger, created_by, appointment_id)
      VALUES (a.organization_id, a.case_id, 'email', em, 'Reminder: your appointment on ' || to_char(a.starts_at AT TIME ZONE 'Europe/London', 'FMDay FMDD FMMonth'), txt, 'reminder', NULL, a.id);
    ELSE
      txt := 'Hi ' || first || ', a reminder of your ' || CASE WHEN a.kind = 'visit' THEN 'visit' ELSE 'call' END || ' with ' || coalesce(nullif(adv, ''), 'your adviser') || ' (' || coalesce(firm, 'us') || ') on ' || when_txt || '. Confirm or ask to change it: ' || link;
      INSERT INTO comms_outbox (organization_id, case_id, channel, to_address, subject, body, trigger, created_by, appointment_id)
      VALUES (a.organization_id, a.case_id, 'sms', mob, NULL, txt, 'reminder', NULL, a.id);
    END IF;
    n := n + 1;
  END LOOP;
  RETURN n;
END $$;

REVOKE ALL ON FUNCTION public.dv_appt_reminder_reset(), public.appt_apply_response(uuid,text,text), public.dv_queue_appt_reminders(), public.dv_appt_outcome(uuid,text,text,int,int), public.dv_appt_no_answer(uuid,text),
  public.dv_reviews_overdue(), public.dv_calendar(timestamptz,timestamptz), public.appt_link_view(text), public.appt_link_respond(text,text,text), public.portal_appt_respond(text,uuid,text,text), public.portal_overview(text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_appt_outcome(uuid,text,text,int,int), public.dv_appt_no_answer(uuid,text), public.dv_reviews_overdue(), public.dv_calendar(timestamptz,timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.appt_link_view(text), public.appt_link_respond(text,text,text), public.portal_appt_respond(text,uuid,text,text), public.portal_overview(text) TO anon;
GRANT EXECUTE ON FUNCTION public.dv_queue_appt_reminders() TO service_role;

DO $$ BEGIN
  IF EXISTS (SELECT 1 FROM pg_extension WHERE extname = 'pg_cron') THEN
    PERFORM cron.schedule('dv-appt-reminders', '*/30 * * * *', 'SELECT public.dv_queue_appt_reminders()');
  END IF;
END $$;
