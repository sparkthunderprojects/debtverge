-- Appointment diary, offline annual reviews (an increase needs a call first), and a recorded history of payment plan changes.

CREATE TABLE IF NOT EXISTS public.case_reviews (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  case_id uuid NOT NULL REFERENCES public.debt_cases(id),
  due_on date NOT NULL,
  status text NOT NULL DEFAULT 'due' CHECK (status IN ('due','call_needed','call_booked','ready_to_complete','completed','cancelled')),
  statements_received_on date,
  current_payment numeric(12,2) CHECK (current_payment >= 0),
  proposed_payment numeric(12,2) CHECK (proposed_payment >= 0),
  findings text CHECK (length(findings) <= 4000),
  increase_proposed boolean NOT NULL DEFAULT false,
  call_appointment_id uuid,
  client_agreed boolean,
  outcome_note text CHECK (length(outcome_note) <= 2000),
  started_by uuid DEFAULT auth.uid(), created_at timestamptz NOT NULL DEFAULT now(),
  completed_by uuid, completed_at timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_case_reviews_one_open ON public.case_reviews (case_id) WHERE status NOT IN ('completed','cancelled');
CREATE INDEX IF NOT EXISTS idx_case_reviews_case ON public.case_reviews (case_id, due_on DESC);

CREATE TABLE IF NOT EXISTS public.case_appointments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  case_id uuid NOT NULL REFERENCES public.debt_cases(id),
  kind text NOT NULL DEFAULT 'general_call' CHECK (kind IN ('annual_review_call','payment_change_call','welfare_call','general_call','visit','other')),
  starts_at timestamptz NOT NULL,
  duration_minutes int NOT NULL DEFAULT 30 CHECK (duration_minutes BETWEEN 5 AND 480),
  assigned_to uuid NOT NULL,
  purpose text NOT NULL CHECK (length(btrim(purpose)) BETWEEN 3 AND 500),
  status text NOT NULL DEFAULT 'scheduled' CHECK (status IN ('scheduled','completed','cancelled','no_answer')),
  outcome_note text CHECK (length(outcome_note) <= 2000),
  review_id uuid REFERENCES public.case_reviews(id),
  attempts int NOT NULL DEFAULT 0,
  created_by uuid DEFAULT auth.uid(), created_at timestamptz NOT NULL DEFAULT now(),
  closed_by uuid, closed_at timestamptz
);
CREATE INDEX IF NOT EXISTS idx_case_appts_user ON public.case_appointments (assigned_to, starts_at) WHERE status = 'scheduled';
CREATE INDEX IF NOT EXISTS idx_case_appts_case ON public.case_appointments (case_id, starts_at DESC);
ALTER TABLE public.case_reviews ADD CONSTRAINT fk_case_reviews_call FOREIGN KEY (call_appointment_id) REFERENCES public.case_appointments(id);

CREATE TABLE IF NOT EXISTS public.payment_plan_changes (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  case_id uuid NOT NULL REFERENCES public.debt_cases(id),
  changed_at timestamptz NOT NULL DEFAULT now(), changed_by uuid NOT NULL DEFAULT auth.uid(),
  reason text NOT NULL CHECK (reason IN ('initial_setup','annual_review','client_request','affordability_change','arrears_recovery','other')),
  note text CHECK (length(note) <= 1000),
  old_amount numeric(12,2), new_amount numeric(12,2) NOT NULL,
  old_frequency text, new_frequency text NOT NULL,
  old_day text, new_day text,
  old_next_due date, new_next_due date,
  review_id uuid REFERENCES public.case_reviews(id)
);
CREATE INDEX IF NOT EXISTS idx_plan_changes_case ON public.payment_plan_changes (case_id, changed_at DESC);

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['case_reviews','case_appointments','payment_plan_changes'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', t);
    EXECUTE format('CREATE POLICY deny_all_clients ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false)', t);
    EXECUTE format('CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete()', t);
    EXECUTE format('CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row()', t);
  END LOOP;
END $$;

-- ---------- appointments ----------
CREATE OR REPLACE FUNCTION public.dv_appt_create(p_case uuid, p_kind text, p_starts timestamptz, p_minutes int, p_assigned uuid, p_purpose text, p_review uuid DEFAULT NULL, p_force boolean DEFAULT false) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE c debt_cases; rid uuid; r case_reviews; who uuid := coalesce(p_assigned, auth.uid()); mins int := coalesce(p_minutes, 30);
BEGIN
  SELECT * INTO c FROM debt_cases WHERE id = p_case AND deleted_at IS NULL;
  IF c.id IS NULL OR NOT dv_can_edit_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = c.organization_id AND user_id = who) THEN RAISE EXCEPTION 'that adviser is not in your firm' USING ERRCODE = '22023'; END IF;
  IF p_starts IS NULL OR p_starts < now() - interval '15 minutes' THEN RAISE EXCEPTION 'choose a time in the future' USING ERRCODE = '22023'; END IF;
  IF p_starts > now() + interval '2 years' THEN RAISE EXCEPTION 'that date is too far ahead' USING ERRCODE = '22023'; END IF;
  IF mins < 5 OR mins > 480 THEN RAISE EXCEPTION 'length must be 5 to 480 minutes' USING ERRCODE = '22023'; END IF;
  IF p_review IS NOT NULL THEN
    SELECT * INTO r FROM case_reviews WHERE id = p_review AND case_id = p_case FOR UPDATE;
    IF r.id IS NULL OR r.status IN ('completed','cancelled') THEN RAISE EXCEPTION 'that review is not open' USING ERRCODE = '22023'; END IF;
  END IF;
  IF NOT coalesce(p_force, false) AND EXISTS (SELECT 1 FROM case_appointments a WHERE a.assigned_to = who AND a.status = 'scheduled' AND tstzrange(a.starts_at, a.starts_at + make_interval(mins => a.duration_minutes)) && tstzrange(p_starts, p_starts + make_interval(mins => mins))) THEN
    RAISE EXCEPTION 'CLASH: that adviser already has an appointment at that time' USING ERRCODE = '22023';
  END IF;
  INSERT INTO case_appointments (organization_id, case_id, kind, starts_at, duration_minutes, assigned_to, purpose, review_id)
  VALUES (c.organization_id, p_case, coalesce(p_kind,'general_call'), p_starts, mins, who, btrim(p_purpose), p_review) RETURNING id INTO rid;
  IF p_review IS NOT NULL THEN UPDATE case_reviews SET call_appointment_id = rid, status = 'call_booked' WHERE id = p_review AND status IN ('call_needed','call_booked','due'); END IF;
  RETURN rid;
END $$;

-- action: complete | cancel | no_answer | reschedule
CREATE OR REPLACE FUNCTION public.dv_appt_update(p_id uuid, p_action text, p_note text DEFAULT NULL, p_new_start timestamptz DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a case_appointments;
BEGIN
  SELECT * INTO a FROM case_appointments WHERE id = p_id FOR UPDATE;
  IF a.id IS NULL OR NOT dv_can_edit_case(a.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF a.status <> 'scheduled' THEN RAISE EXCEPTION 'this appointment is already closed' USING ERRCODE = '22023'; END IF;
  IF p_action = 'complete' THEN
    IF p_note IS NULL OR length(btrim(p_note)) < 5 THEN RAISE EXCEPTION 'record what was discussed and agreed' USING ERRCODE = '22023'; END IF;
    UPDATE case_appointments SET status = 'completed', outcome_note = btrim(p_note), closed_by = auth.uid(), closed_at = now() WHERE id = p_id;
  ELSIF p_action = 'cancel' THEN
    IF p_note IS NULL OR length(btrim(p_note)) < 3 THEN RAISE EXCEPTION 'say why it was cancelled' USING ERRCODE = '22023'; END IF;
    UPDATE case_appointments SET status = 'cancelled', outcome_note = btrim(p_note), closed_by = auth.uid(), closed_at = now() WHERE id = p_id;
    IF a.review_id IS NOT NULL THEN UPDATE case_reviews SET status = 'call_needed', call_appointment_id = NULL WHERE id = a.review_id AND status = 'call_booked'; END IF;
  ELSIF p_action = 'no_answer' THEN
    UPDATE case_appointments SET attempts = attempts + 1, outcome_note = coalesce(nullif(btrim(coalesce(p_note,'')),''), 'No answer') WHERE id = p_id;
    IF a.attempts + 1 >= 3 THEN
      UPDATE case_appointments SET status = 'no_answer', closed_by = auth.uid(), closed_at = now() WHERE id = p_id;
      IF a.review_id IS NOT NULL THEN UPDATE case_reviews SET status = 'call_needed', call_appointment_id = NULL WHERE id = a.review_id AND status = 'call_booked'; END IF;
      INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
      VALUES (a.case_id, a.organization_id, 'Three calls unanswered: write to the client and try another way to reach them', 'task', current_date + 1, 'open', a.assigned_to, 'auto', 'appt:' || a.id || ':noanswer', auth.uid());
    END IF;
  ELSIF p_action = 'reschedule' THEN
    IF p_new_start IS NULL OR p_new_start < now() - interval '15 minutes' THEN RAISE EXCEPTION 'choose a time in the future' USING ERRCODE = '22023'; END IF;
    UPDATE case_appointments SET starts_at = p_new_start, outcome_note = nullif(btrim(coalesce(p_note,'')),'') WHERE id = p_id;
  ELSE RAISE EXCEPTION 'unknown action' USING ERRCODE = '22023'; END IF;
END $$;

CREATE OR REPLACE FUNCTION public.dv_appts_for_case(p_case uuid) RETURNS TABLE (id uuid, kind text, starts_at timestamptz, duration_minutes int, assigned_to uuid, adviser text, purpose text, status text, outcome_note text, attempts int, review_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT a.id, a.kind, a.starts_at, a.duration_minutes, a.assigned_to, coalesce(pr.full_name, pr.email), a.purpose, a.status, a.outcome_note, a.attempts, a.review_id
    FROM case_appointments a LEFT JOIN profiles pr ON pr.id = a.assigned_to WHERE a.case_id = p_case AND dv_can_read_case(p_case) ORDER BY a.starts_at DESC LIMIT 200
$$;

-- Dashboard feed. Advisers see their own; managers can ask for everyone's.
CREATE OR REPLACE FUNCTION public.dv_appts_mine(p_from timestamptz, p_to timestamptz, p_everyone boolean DEFAULT false) RETURNS TABLE (id uuid, case_id uuid, case_number text, client text, kind text, starts_at timestamptz, duration_minutes int, adviser text, purpose text, attempts int, review_id uuid, is_overdue boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org();
BEGIN
  IF o IS NULL OR NOT dv_is_org_member(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  SELECT a.id, a.case_id, c.case_number, c.debtor_name, a.kind, a.starts_at, a.duration_minutes, coalesce(pr.full_name, pr.email), a.purpose, a.attempts, a.review_id,
         (a.starts_at + make_interval(mins => a.duration_minutes) < now())
    FROM case_appointments a JOIN debt_cases c ON c.id = a.case_id AND c.deleted_at IS NULL LEFT JOIN profiles pr ON pr.id = a.assigned_to
   WHERE a.organization_id = o AND a.status = 'scheduled' AND a.starts_at BETWEEN p_from AND p_to AND dv_can_read_case(c.id)
     AND (a.assigned_to = auth.uid() OR (coalesce(p_everyone,false) AND dv_is_manager(o)))
   ORDER BY a.starts_at LIMIT 300;
END $$;

-- Appointments that should have happened but are still open
CREATE OR REPLACE FUNCTION public.dv_appts_missed(p_everyone boolean DEFAULT false) RETURNS TABLE (id uuid, case_id uuid, case_number text, client text, kind text, starts_at timestamptz, adviser text, purpose text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org();
BEGIN
  IF o IS NULL OR NOT dv_is_org_member(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  SELECT a.id, a.case_id, c.case_number, c.debtor_name, a.kind, a.starts_at, coalesce(pr.full_name, pr.email), a.purpose
    FROM case_appointments a JOIN debt_cases c ON c.id = a.case_id AND c.deleted_at IS NULL LEFT JOIN profiles pr ON pr.id = a.assigned_to
   WHERE a.organization_id = o AND a.status = 'scheduled' AND a.starts_at + make_interval(mins => a.duration_minutes) < now() AND dv_can_read_case(c.id)
     AND (a.assigned_to = auth.uid() OR (coalesce(p_everyone,false) AND dv_is_manager(o)))
   ORDER BY a.starts_at LIMIT 100;
END $$;

-- ---------- reviews ----------
CREATE OR REPLACE FUNCTION public.dv_review_start(p_case uuid, p_due date DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE c debt_cases; rid uuid;
BEGIN
  SELECT * INTO c FROM debt_cases WHERE id = p_case AND deleted_at IS NULL;
  IF c.id IS NULL OR NOT dv_can_edit_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF EXISTS (SELECT 1 FROM case_reviews WHERE case_id = p_case AND status NOT IN ('completed','cancelled')) THEN RAISE EXCEPTION 'a review is already open on this case' USING ERRCODE = '22023'; END IF;
  INSERT INTO case_reviews (organization_id, case_id, due_on, current_payment) VALUES (c.organization_id, p_case, coalesce(p_due, current_date), c.installment_amount) RETURNING id INTO rid;
  RETURN rid;
END $$;

CREATE OR REPLACE FUNCTION public.dv_review_record(p_id uuid, p_statements date, p_proposed numeric, p_findings text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE r case_reviews; c debt_cases; inc boolean; st text;
BEGIN
  SELECT * INTO r FROM case_reviews WHERE id = p_id FOR UPDATE;
  IF r.id IS NULL OR NOT dv_can_edit_case(r.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF r.status IN ('completed','cancelled') THEN RAISE EXCEPTION 'this review is closed' USING ERRCODE = '22023'; END IF;
  IF p_proposed IS NULL OR p_proposed < 0 THEN RAISE EXCEPTION 'enter the monthly payment the review supports' USING ERRCODE = '22023'; END IF;
  IF p_findings IS NULL OR length(btrim(p_findings)) < 10 THEN RAISE EXCEPTION 'write up what the review found (at least 10 characters)' USING ERRCODE = '22023'; END IF;
  IF p_statements IS NOT NULL AND p_statements > current_date THEN RAISE EXCEPTION 'the statements date cannot be in the future' USING ERRCODE = '22023'; END IF;
  SELECT * INTO c FROM debt_cases WHERE id = r.case_id;
  inc := p_proposed > coalesce(c.installment_amount, 0);
  st := CASE WHEN inc THEN CASE WHEN r.call_appointment_id IS NOT NULL AND EXISTS (SELECT 1 FROM case_appointments WHERE id = r.call_appointment_id AND status IN ('scheduled','completed')) THEN 'call_booked' ELSE 'call_needed' END ELSE 'ready_to_complete' END;
  UPDATE case_reviews SET statements_received_on = p_statements, current_payment = c.installment_amount, proposed_payment = p_proposed, findings = btrim(p_findings), increase_proposed = inc, status = st, client_agreed = CASE WHEN inc THEN NULL ELSE client_agreed END WHERE id = p_id;
  IF inc THEN
    INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
    VALUES (r.case_id, r.organization_id, 'Review shows the payment can go up: phone the client to discuss before changing anything', 'call', current_date + 2, 'open', coalesce(c.assigned_to, auth.uid()), 'auto', 'review:' || r.id || ':call', auth.uid())
    ON CONFLICT DO NOTHING;
  END IF;
  RETURN st;
END $$;

CREATE OR REPLACE FUNCTION public.dv_review_complete(p_id uuid, p_client_agreed boolean, p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE r case_reviews; c debt_cases; ok boolean;
BEGIN
  SELECT * INTO r FROM case_reviews WHERE id = p_id FOR UPDATE;
  IF r.id IS NULL OR NOT dv_can_edit_case(r.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF r.status IN ('completed','cancelled') THEN RAISE EXCEPTION 'this review is closed' USING ERRCODE = '22023'; END IF;
  IF r.proposed_payment IS NULL OR r.status = 'due' THEN RAISE EXCEPTION 'record the review findings first' USING ERRCODE = '22023'; END IF;
  IF p_note IS NULL OR length(btrim(p_note)) < 5 THEN RAISE EXCEPTION 'add a note on the outcome' USING ERRCODE = '22023'; END IF;
  SELECT * INTO c FROM debt_cases WHERE id = r.case_id;
  IF r.increase_proposed THEN
    SELECT EXISTS (SELECT 1 FROM case_appointments WHERE id = r.call_appointment_id AND status = 'completed') INTO ok;
    IF NOT ok THEN RAISE EXCEPTION 'this review proposes a higher payment: hold the call with the client and mark it completed first' USING ERRCODE = '22023'; END IF;
    IF p_client_agreed IS NULL THEN RAISE EXCEPTION 'record whether the client agreed to the new payment' USING ERRCODE = '22023'; END IF;
  END IF;
  UPDATE case_reviews SET status = 'completed', client_agreed = CASE WHEN r.increase_proposed THEN p_client_agreed ELSE NULL END, outcome_note = btrim(p_note), completed_by = auth.uid(), completed_at = now() WHERE id = p_id;
  IF r.increase_proposed AND p_client_agreed THEN
    INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
    VALUES (r.case_id, r.organization_id, 'Client agreed to £' || to_char(r.proposed_payment, 'FM999,999,990.00') || ' a month: update the payment schedule', 'task', current_date, 'open', coalesce(c.assigned_to, auth.uid()), 'auto', 'review:' || r.id || ':schedule', auth.uid())
    ON CONFLICT DO NOTHING;
  END IF;
  INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
  VALUES (r.case_id, r.organization_id, 'Next annual review is due', 'review', (current_date + interval '1 year')::date, 'open', coalesce(c.assigned_to, auth.uid()), 'auto', 'review:' || r.id || ':next', auth.uid())
  ON CONFLICT DO NOTHING;
END $$;

CREATE OR REPLACE FUNCTION public.dv_reviews_for_case(p_case uuid) RETURNS SETOF public.case_reviews
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT * FROM case_reviews WHERE case_id = p_case AND dv_can_read_case(p_case) ORDER BY due_on DESC, created_at DESC LIMIT 50
$$;

-- Dashboard: reviews waiting on the adviser (their own cases), or everyone's for managers
CREATE OR REPLACE FUNCTION public.dv_reviews_open(p_everyone boolean DEFAULT false) RETURNS TABLE (id uuid, case_id uuid, case_number text, client text, due_on date, status text, increase_proposed boolean, adviser text)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org();
BEGIN
  IF o IS NULL OR NOT dv_is_org_member(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN QUERY
  SELECT r.id, r.case_id, c.case_number, c.debtor_name, r.due_on, r.status, r.increase_proposed, coalesce(pr.full_name, pr.email)
    FROM case_reviews r JOIN debt_cases c ON c.id = r.case_id AND c.deleted_at IS NULL LEFT JOIN profiles pr ON pr.id = c.assigned_to
   WHERE r.organization_id = o AND r.status NOT IN ('completed','cancelled') AND dv_can_read_case(c.id)
     AND (c.assigned_to = auth.uid() OR (coalesce(p_everyone,false) AND dv_is_manager(o)))
   ORDER BY r.due_on LIMIT 200;
END $$;

-- ---------- payment plan changes ----------
CREATE OR REPLACE FUNCTION public.dv_payment_plan_change(p_case uuid, p_amount numeric, p_frequency text, p_day text, p_next_due date, p_reason text, p_note text DEFAULT NULL, p_review uuid DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE c debt_cases; rid uuid; r case_reviews; old numeric;
BEGIN
  SELECT * INTO c FROM debt_cases WHERE id = p_case AND deleted_at IS NULL FOR UPDATE;
  IF c.id IS NULL OR NOT dv_can_edit_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_amount IS NULL OR p_amount < 0 OR p_amount > 1000000 THEN RAISE EXCEPTION 'enter a valid payment amount' USING ERRCODE = '22023'; END IF;
  IF p_frequency NOT IN ('weekly','fortnightly','four_weekly','monthly','specific_date') THEN RAISE EXCEPTION 'unknown frequency' USING ERRCODE = '22023'; END IF;
  IF p_next_due IS NULL THEN RAISE EXCEPTION 'choose the next payment date' USING ERRCODE = '22023'; END IF;
  old := c.installment_amount;
  IF c.payment_frequency IS NOT NULL AND p_reason = 'initial_setup' THEN RAISE EXCEPTION 'a schedule already exists: choose the reason for the change' USING ERRCODE = '22023'; END IF;
  IF c.payment_frequency IS NULL THEN p_reason := 'initial_setup'; END IF;
  IF p_reason NOT IN ('initial_setup','annual_review','client_request','affordability_change','arrears_recovery','other') THEN RAISE EXCEPTION 'choose a reason' USING ERRCODE = '22023'; END IF;
  IF c.payment_frequency IS NOT NULL AND (p_note IS NULL OR length(btrim(p_note)) < 5) THEN RAISE EXCEPTION 'add a note explaining the change' USING ERRCODE = '22023'; END IF;
  -- Raising what the client pays needs the client's agreement on record
  IF old IS NOT NULL AND p_amount > old THEN
    IF p_review IS NOT NULL THEN
      SELECT * INTO r FROM case_reviews WHERE id = p_review AND case_id = p_case;
      IF r.id IS NULL OR r.status <> 'completed' OR r.client_agreed IS DISTINCT FROM true THEN RAISE EXCEPTION 'an increase needs a completed review where the client agreed after a call' USING ERRCODE = '22023'; END IF;
    ELSIF p_reason <> 'client_request' OR p_note IS NULL OR length(btrim(p_note)) < 15 THEN
      RAISE EXCEPTION 'an increase needs either a completed review the client agreed to, or "client request" with a note of at least 15 characters saying how they asked' USING ERRCODE = '22023';
    END IF;
  END IF;
  INSERT INTO payment_plan_changes (organization_id, case_id, reason, note, old_amount, new_amount, old_frequency, new_frequency, old_day, new_day, old_next_due, new_next_due, review_id)
  VALUES (c.organization_id, p_case, p_reason, nullif(btrim(coalesce(p_note,'')),''), old, p_amount, c.payment_frequency, p_frequency, c.preferred_payment_day, p_day, c.next_due_date, p_next_due, p_review) RETURNING id INTO rid;
  UPDATE debt_cases SET installment_amount = p_amount, payment_frequency = p_frequency, preferred_payment_day = p_day, next_due_date = p_next_due WHERE id = p_case;
  RETURN rid;
END $$;

CREATE OR REPLACE FUNCTION public.dv_payment_plan_history(p_case uuid) RETURNS TABLE (id uuid, changed_at timestamptz, who text, reason text, note text, old_amount numeric, new_amount numeric, old_frequency text, new_frequency text, old_day text, new_day text, review_id uuid)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT h.id, h.changed_at, coalesce(pr.full_name, pr.email), h.reason, h.note, h.old_amount, h.new_amount, h.old_frequency, h.new_frequency, h.old_day, h.new_day, h.review_id
    FROM payment_plan_changes h LEFT JOIN profiles pr ON pr.id = h.changed_by WHERE h.case_id = p_case AND dv_can_read_case(p_case) ORDER BY h.changed_at DESC LIMIT 100
$$;

REVOKE ALL ON FUNCTION public.dv_appt_create(uuid,text,timestamptz,int,uuid,text,uuid,boolean), public.dv_appt_update(uuid,text,text,timestamptz), public.dv_appts_for_case(uuid), public.dv_appts_mine(timestamptz,timestamptz,boolean), public.dv_appts_missed(boolean),
  public.dv_review_start(uuid,date), public.dv_review_record(uuid,date,numeric,text), public.dv_review_complete(uuid,boolean,text), public.dv_reviews_for_case(uuid), public.dv_reviews_open(boolean),
  public.dv_payment_plan_change(uuid,numeric,text,text,date,text,text,uuid), public.dv_payment_plan_history(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_appt_create(uuid,text,timestamptz,int,uuid,text,uuid,boolean), public.dv_appt_update(uuid,text,text,timestamptz), public.dv_appts_for_case(uuid), public.dv_appts_mine(timestamptz,timestamptz,boolean), public.dv_appts_missed(boolean),
  public.dv_review_start(uuid,date), public.dv_review_record(uuid,date,numeric,text), public.dv_review_complete(uuid,boolean,text), public.dv_reviews_for_case(uuid), public.dv_reviews_open(boolean),
  public.dv_payment_plan_change(uuid,numeric,text,text,date,text,text,uuid), public.dv_payment_plan_history(uuid) TO authenticated;
