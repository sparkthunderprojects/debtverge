-- Client income and spending form (SFS) filled in through the portal, checked offline by an adviser, then accepted into the case's SFS.
-- The old SFS is kept: replaced rows are soft-deleted (history) and every accepted form is kept with who accepted it and when.

CREATE TABLE IF NOT EXISTS public.client_sfs_submissions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  case_id uuid NOT NULL REFERENCES public.debt_cases(id),
  review_id uuid REFERENCES public.case_reviews(id),
  status text NOT NULL DEFAULT 'draft' CHECK (status IN ('draft','submitted','accepted')),
  period_year int NOT NULL DEFAULT extract(year FROM now())::int,
  adults int NOT NULL DEFAULT 1 CHECK (adults BETWEEN 1 AND 10),
  children int NOT NULL DEFAULT 0 CHECK (children BETWEEN 0 AND 15),
  employment text CHECK (employment IN ('employed','self_employed','unemployed','retired','sick_or_disabled','carer','student','other')),
  client_note text CHECK (length(client_note) <= 1500),
  declared_at timestamptz, submitted_at timestamptz,
  return_note text CHECK (length(return_note) <= 1500), returned_at timestamptz,
  review_note text CHECK (length(review_note) <= 1500), accepted_by uuid, accepted_at timestamptz, superseded_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_sfs_one_draft ON public.client_sfs_submissions (case_id) WHERE status = 'draft';
CREATE UNIQUE INDEX IF NOT EXISTS uq_sfs_one_waiting ON public.client_sfs_submissions (case_id) WHERE status = 'submitted';
CREATE INDEX IF NOT EXISTS idx_sfs_case ON public.client_sfs_submissions (case_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.client_sfs_lines (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  submission_id uuid NOT NULL REFERENCES public.client_sfs_submissions(id) ON DELETE CASCADE,
  section text NOT NULL,
  item text NOT NULL CHECK (length(btrim(item)) BETWEEN 1 AND 80),
  entered_amount numeric(12,2) NOT NULL CHECK (entered_amount >= 0 AND entered_amount <= 1000000),
  frequency text NOT NULL CHECK (frequency IN ('weekly','fortnightly','four_weekly','monthly','quarterly','annual')),
  monthly numeric(12,2) NOT NULL CHECK (monthly >= 0),
  adviser_monthly numeric(12,2) CHECK (adviser_monthly >= 0 AND adviser_monthly <= 1000000),
  adviser_reason text CHECK (length(adviser_reason) <= 500),
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_sfs_lines_sub ON public.client_sfs_lines (submission_id);

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['client_sfs_submissions','client_sfs_lines'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', t);
    EXECUTE format('CREATE POLICY deny_all_clients ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false)', t);
  END LOOP;
END $$;
CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.client_sfs_submissions FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete();
CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.client_sfs_submissions FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row();
ALTER TABLE public.debt_sfs_entries ADD COLUMN IF NOT EXISTS submission_id uuid REFERENCES public.client_sfs_submissions(id);

-- ---------- helpers ----------
CREATE OR REPLACE FUNCTION public.dv_sfs_category(p_section text) RETURNS text LANGUAGE sql IMMUTABLE SET search_path TO 'public', 'pg_temp' AS $$
  SELECT CASE
    WHEN p_section IN ('inc_work','inc_benefits','inc_pensions','inc_other') THEN 'income'
    WHEN p_section IN ('housing','utilities','communications','insurance','transport','food','personal','children','ess_other') THEN 'essential_expense'
    WHEN p_section IN ('leisure','dis_other') THEN 'discretionary_expense'
    WHEN p_section = 'priority' THEN 'debt_repayment' END
$$;
CREATE OR REPLACE FUNCTION public.dv_sfs_monthly(p_amount numeric, p_freq text) RETURNS numeric LANGUAGE sql IMMUTABLE SET search_path TO 'public', 'pg_temp' AS $$
  SELECT round(p_amount * CASE p_freq WHEN 'weekly' THEN 52.0/12 WHEN 'fortnightly' THEN 26.0/12 WHEN 'four_weekly' THEN 13.0/12 WHEN 'monthly' THEN 1 WHEN 'quarterly' THEN 1.0/3 WHEN 'annual' THEN 1.0/12 END, 2)
$$;
CREATE OR REPLACE FUNCTION public.dv_sfs_totals(p_sub uuid) RETURNS jsonb LANGUAGE sql STABLE SET search_path TO 'public', 'pg_temp' AS $$
  WITH t AS (SELECT dv_sfs_category(section) c, sum(coalesce(adviser_monthly, monthly)) v, sum(monthly) cv FROM client_sfs_lines WHERE submission_id = p_sub GROUP BY 1)
  SELECT jsonb_build_object(
    'income', coalesce((SELECT v FROM t WHERE c = 'income'), 0), 'essential', coalesce((SELECT v FROM t WHERE c = 'essential_expense'), 0),
    'discretionary', coalesce((SELECT v FROM t WHERE c = 'discretionary_expense'), 0), 'priority', coalesce((SELECT v FROM t WHERE c = 'debt_repayment'), 0),
    'left', coalesce((SELECT v FROM t WHERE c = 'income'), 0) - coalesce((SELECT v FROM t WHERE c = 'essential_expense'), 0) - coalesce((SELECT v FROM t WHERE c = 'discretionary_expense'), 0) - coalesce((SELECT v FROM t WHERE c = 'debt_repayment'), 0),
    'client_left', coalesce((SELECT cv FROM t WHERE c = 'income'), 0) - coalesce((SELECT cv FROM t WHERE c = 'essential_expense'), 0) - coalesce((SELECT cv FROM t WHERE c = 'discretionary_expense'), 0) - coalesce((SELECT cv FROM t WHERE c = 'debt_repayment'), 0))
$$;

-- ---------- client (portal session) ----------
CREATE OR REPLACE FUNCTION public.portal_sfs_get(p_session text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session); s client_sfs_submissions;
BEGIN
  SELECT * INTO s FROM client_sfs_submissions WHERE case_id = a.case_id
   ORDER BY CASE status WHEN 'draft' THEN 0 WHEN 'submitted' THEN 1 ELSE 2 END, accepted_at DESC NULLS LAST, created_at DESC LIMIT 1;
  RETURN jsonb_build_object('state', coalesce(s.status, 'none'), 'id', s.id, 'year', s.period_year, 'adults', s.adults, 'children', s.children, 'employment', s.employment, 'note', s.client_note,
    'return_note', CASE WHEN s.status = 'draft' THEN s.return_note END, 'submitted_at', s.submitted_at, 'accepted_at', s.accepted_at,
    'lines', CASE WHEN s.id IS NULL THEN '[]'::jsonb ELSE coalesce((SELECT jsonb_agg(jsonb_build_object('section', l.section, 'item', l.item,
               'amount', CASE WHEN s.status = 'accepted' THEN coalesce(l.adviser_monthly, l.monthly) ELSE l.entered_amount END,
               'frequency', CASE WHEN s.status = 'accepted' THEN 'monthly' ELSE l.frequency END) ORDER BY l.created_at, l.id) FROM client_sfs_lines l WHERE l.submission_id = s.id), '[]') END,
    'current', CASE WHEN s.id IS NOT NULL THEN '[]'::jsonb ELSE coalesce((SELECT jsonb_agg(jsonb_build_object('category', e.category, 'label', e.label, 'amount', e.amount) ORDER BY e.category, e.label)
               FROM debt_sfs_entries e WHERE e.case_id = a.case_id AND e.deleted_at IS NULL), '[]') END);
END $$;

CREATE OR REPLACE FUNCTION public.portal_sfs_save(p_session text, p_household jsonb, p_note text, p_lines jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session); s client_sfs_submissions; e record; sec text; itm text; fq text; amt numeric; ad int; ch int; emp text;
BEGIN
  IF EXISTS (SELECT 1 FROM client_sfs_submissions WHERE case_id = a.case_id AND status = 'submitted') THEN RAISE EXCEPTION 'your budget form is with your adviser: you can change it if they send it back' USING ERRCODE = '22023'; END IF;
  IF jsonb_typeof(p_lines) IS DISTINCT FROM 'array' OR jsonb_array_length(p_lines) > 120 THEN RAISE EXCEPTION 'the form is too long' USING ERRCODE = '22023'; END IF;
  IF p_note IS NOT NULL AND length(p_note) > 1500 THEN RAISE EXCEPTION 'please keep your note under 1500 characters' USING ERRCODE = '22023'; END IF;
  BEGIN ad := coalesce((p_household->>'adults')::int, 1); ch := coalesce((p_household->>'children')::int, 0); EXCEPTION WHEN others THEN RAISE EXCEPTION 'check the numbers of adults and children' USING ERRCODE = '22023'; END;
  emp := nullif(p_household->>'employment', '');
  IF ad NOT BETWEEN 1 AND 10 OR ch NOT BETWEEN 0 AND 15 THEN RAISE EXCEPTION 'check the numbers of adults and children' USING ERRCODE = '22023'; END IF;
  IF emp IS NOT NULL AND emp NOT IN ('employed','self_employed','unemployed','retired','sick_or_disabled','carer','student','other') THEN RAISE EXCEPTION 'choose your work situation from the list' USING ERRCODE = '22023'; END IF;
  SELECT * INTO s FROM client_sfs_submissions WHERE case_id = a.case_id AND status = 'draft' FOR UPDATE;
  IF s.id IS NULL THEN
    INSERT INTO client_sfs_submissions (organization_id, case_id, adults, children, employment, client_note) VALUES (a.organization_id, a.case_id, ad, ch, emp, nullif(btrim(coalesce(p_note,'')), '')) RETURNING * INTO s;
  ELSE
    UPDATE client_sfs_submissions SET adults = ad, children = ch, employment = emp, client_note = nullif(btrim(coalesce(p_note,'')), ''), updated_at = now() WHERE id = s.id;
  END IF;
  DELETE FROM client_sfs_lines WHERE submission_id = s.id;
  FOR e IN SELECT value FROM jsonb_array_elements(p_lines) LOOP
    sec := e.value->>'section'; itm := btrim(coalesce(e.value->>'item', '')); fq := coalesce(e.value->>'frequency', 'monthly');
    BEGIN amt := (e.value->>'amount')::numeric; EXCEPTION WHEN others THEN RAISE EXCEPTION 'one of the amounts is not a number' USING ERRCODE = '22023'; END;
    IF dv_sfs_category(sec) IS NULL OR fq NOT IN ('weekly','fortnightly','four_weekly','monthly','quarterly','annual') OR length(itm) NOT BETWEEN 1 AND 80 OR amt IS NULL OR amt < 0 OR amt > 1000000 THEN RAISE EXCEPTION 'one of the lines is not valid' USING ERRCODE = '22023'; END IF;
    IF amt > 0 THEN INSERT INTO client_sfs_lines (submission_id, section, item, entered_amount, frequency, monthly) VALUES (s.id, sec, itm, amt, fq, dv_sfs_monthly(amt, fq)); END IF;
  END LOOP;
  RETURN s.id;
END $$;

CREATE OR REPLACE FUNCTION public.portal_sfs_submit(p_session text, p_declared boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session); s client_sfs_submissions; c debt_cases; rv uuid;
BEGIN
  IF p_declared IS NOT TRUE THEN RAISE EXCEPTION 'please tick the box to confirm the form is true and complete' USING ERRCODE = '22023'; END IF;
  SELECT * INTO s FROM client_sfs_submissions WHERE case_id = a.case_id AND status = 'draft' FOR UPDATE;
  IF s.id IS NULL THEN RAISE EXCEPTION 'there is no form to send' USING ERRCODE = '22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM client_sfs_lines WHERE submission_id = s.id) THEN RAISE EXCEPTION 'add your income and spending before you send the form' USING ERRCODE = '22023'; END IF;
  SELECT * INTO c FROM debt_cases WHERE id = a.case_id;
  SELECT id INTO rv FROM case_reviews WHERE case_id = a.case_id AND status NOT IN ('completed','cancelled') ORDER BY created_at DESC LIMIT 1;
  UPDATE client_sfs_submissions SET status = 'submitted', declared_at = now(), submitted_at = now(), updated_at = now(), review_id = rv, return_note = NULL WHERE id = s.id;
  INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key)
  VALUES (a.case_id, a.organization_id, 'Client sent their income and spending form: check it and accept it into the SFS', CASE WHEN rv IS NULL THEN 'task' ELSE 'review' END, current_date + 2, 'open', c.assigned_to, 'auto', 'sfs:' || s.id) ON CONFLICT DO NOTHING;
END $$;

-- ---------- staff ----------
CREATE OR REPLACE FUNCTION public.dv_sfs_subs(p_case uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
  IF NOT dv_can_read_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', s.id, 'status', s.status, 'year', s.period_year, 'submitted_at', s.submitted_at, 'accepted_at', s.accepted_at, 'superseded', s.superseded_at IS NOT NULL,
            'totals', dv_sfs_totals(s.id), 'lines', (SELECT count(*) FROM client_sfs_lines l WHERE l.submission_id = s.id)) ORDER BY s.created_at DESC)
          FROM client_sfs_submissions s WHERE s.case_id = p_case), '[]');
END $$;

CREATE OR REPLACE FUNCTION public.dv_sfs_sub_get(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE s client_sfs_submissions;
BEGIN
  SELECT * INTO s FROM client_sfs_submissions WHERE id = p_id;
  IF s.id IS NULL OR NOT dv_can_read_case(s.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF s.status = 'draft' THEN RAISE EXCEPTION 'the client is still filling this in' USING ERRCODE = '22023'; END IF;
  RETURN jsonb_build_object('id', s.id, 'status', s.status, 'year', s.period_year, 'adults', s.adults, 'children', s.children, 'employment', s.employment, 'client_note', s.client_note,
    'submitted_at', s.submitted_at, 'accepted_at', s.accepted_at, 'review_note', s.review_note, 'totals', dv_sfs_totals(s.id),
    'lines', coalesce((SELECT jsonb_agg(jsonb_build_object('id', l.id, 'section', l.section, 'category', dv_sfs_category(l.section), 'item', l.item, 'amount', l.entered_amount, 'frequency', l.frequency, 'monthly', l.monthly,
               'adviser_monthly', l.adviser_monthly, 'adviser_reason', l.adviser_reason) ORDER BY l.created_at, l.id) FROM client_sfs_lines l WHERE l.submission_id = s.id), '[]'),
    'current', coalesce((SELECT jsonb_agg(jsonb_build_object('category', e.category, 'label', e.label, 'amount', e.amount) ORDER BY e.category, e.label) FROM debt_sfs_entries e WHERE e.case_id = s.case_id AND e.deleted_at IS NULL), '[]'),
    'current_totals', (SELECT jsonb_build_object(
        'income', coalesce(sum(amount) FILTER (WHERE category = 'income'), 0), 'essential', coalesce(sum(amount) FILTER (WHERE category = 'essential_expense'), 0),
        'discretionary', coalesce(sum(amount) FILTER (WHERE category = 'discretionary_expense'), 0), 'priority', coalesce(sum(amount) FILTER (WHERE category = 'debt_repayment'), 0),
        'left', coalesce(sum(amount) FILTER (WHERE category = 'income'), 0) - coalesce(sum(amount) FILTER (WHERE category <> 'income'), 0))
      FROM debt_sfs_entries e WHERE e.case_id = s.case_id AND e.deleted_at IS NULL));
END $$;

CREATE OR REPLACE FUNCTION public.dv_sfs_line_adjust(p_line uuid, p_monthly numeric, p_reason text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE l client_sfs_lines; s client_sfs_submissions;
BEGIN
  SELECT * INTO l FROM client_sfs_lines WHERE id = p_line;
  SELECT * INTO s FROM client_sfs_submissions WHERE id = l.submission_id;
  IF l.id IS NULL OR NOT dv_can_edit_case(s.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF s.status <> 'submitted' THEN RAISE EXCEPTION 'only a form waiting for review can be adjusted' USING ERRCODE = '22023'; END IF;
  IF p_monthly IS NULL THEN UPDATE client_sfs_lines SET adviser_monthly = NULL, adviser_reason = NULL WHERE id = p_line; RETURN; END IF;
  IF p_monthly < 0 OR p_monthly > 1000000 THEN RAISE EXCEPTION 'enter a valid monthly amount' USING ERRCODE = '22023'; END IF;
  IF p_reason IS NULL OR length(btrim(p_reason)) < 5 THEN RAISE EXCEPTION 'say why you changed it (for example: payslip shows a different figure)' USING ERRCODE = '22023'; END IF;
  UPDATE client_sfs_lines SET adviser_monthly = round(p_monthly, 2), adviser_reason = btrim(p_reason) WHERE id = p_line;
END $$;

CREATE OR REPLACE FUNCTION public.dv_sfs_return(p_id uuid, p_note text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE s client_sfs_submissions;
BEGIN
  SELECT * INTO s FROM client_sfs_submissions WHERE id = p_id FOR UPDATE;
  IF s.id IS NULL OR NOT dv_can_edit_case(s.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF s.status <> 'submitted' THEN RAISE EXCEPTION 'this form is not waiting for review' USING ERRCODE = '22023'; END IF;
  IF p_note IS NULL OR length(btrim(p_note)) < 5 THEN RAISE EXCEPTION 'tell the client what to check or add' USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM client_sfs_submissions WHERE case_id = s.case_id AND status = 'draft') THEN RAISE EXCEPTION 'the client has started a new form already' USING ERRCODE = '22023'; END IF;
  UPDATE client_sfs_lines SET adviser_monthly = NULL, adviser_reason = NULL WHERE submission_id = s.id;
  UPDATE client_sfs_submissions SET status = 'draft', return_note = btrim(p_note), returned_at = now(), submitted_at = NULL, declared_at = NULL, updated_at = now() WHERE id = s.id;
  INSERT INTO client_portal_messages (organization_id, case_id, direction, kind, body, created_by) VALUES (s.organization_id, s.case_id, 'from_adviser', 'message', 'We have looked at your budget form and need you to check something: ' || btrim(p_note), auth.uid());
  UPDATE case_tasks SET status = 'done', completed_by = auth.uid(), completed_at = now() WHERE case_id = s.case_id AND auto_key = 'sfs:' || s.id AND status = 'open';
END $$;

CREATE OR REPLACE FUNCTION public.dv_sfs_accept(p_id uuid, p_note text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE s client_sfs_submissions; c debt_cases; n int; tot jsonb; rv uuid;
BEGIN
  SELECT * INTO s FROM client_sfs_submissions WHERE id = p_id FOR UPDATE;
  IF s.id IS NULL OR NOT dv_can_edit_case(s.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF s.status <> 'submitted' THEN RAISE EXCEPTION 'this form is not waiting for review' USING ERRCODE = '22023'; END IF;
  IF p_note IS NULL OR length(btrim(p_note)) < 5 THEN RAISE EXCEPTION 'write a short note on what you checked' USING ERRCODE = '22023'; END IF;
  SELECT * INTO c FROM debt_cases WHERE id = s.case_id AND deleted_at IS NULL;
  IF c.id IS NULL THEN RAISE EXCEPTION 'case not found' USING ERRCODE = '22023'; END IF;
  -- the SFS on file is retired (kept as history), then the checked figures become the SFS
  DELETE FROM debt_sfs_entries WHERE case_id = s.case_id AND deleted_at IS NULL;
  INSERT INTO debt_sfs_entries (case_id, category, label, amount, is_recurring, submission_id)
  SELECT s.case_id, dv_sfs_category(l.section)::debt_sfs_category, l.item, coalesce(l.adviser_monthly, l.monthly), true, s.id FROM client_sfs_lines l WHERE l.submission_id = s.id AND coalesce(l.adviser_monthly, l.monthly) > 0;
  GET DIAGNOSTICS n = ROW_COUNT;
  UPDATE client_sfs_submissions SET superseded_at = now() WHERE case_id = s.case_id AND status = 'accepted' AND superseded_at IS NULL;
  UPDATE client_sfs_submissions SET status = 'accepted', accepted_at = now(), accepted_by = auth.uid(), review_note = btrim(p_note), updated_at = now() WHERE id = s.id;
  tot := dv_sfs_totals(s.id);
  UPDATE case_tasks SET status = 'done', completed_by = auth.uid(), completed_at = now() WHERE case_id = s.case_id AND auto_key = 'sfs:' || s.id AND status = 'open';
  SELECT id INTO rv FROM case_reviews WHERE case_id = s.case_id AND status NOT IN ('completed','cancelled') ORDER BY created_at DESC LIMIT 1;
  IF rv IS NOT NULL THEN
    INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
    VALUES (s.case_id, s.organization_id, 'New budget accepted: record the review findings and check the monthly payment against it', 'review', current_date, 'open', coalesce(c.assigned_to, auth.uid()), 'auto', 'sfs:' || s.id || ':review', auth.uid()) ON CONFLICT DO NOTHING;
  END IF;
  INSERT INTO client_portal_messages (organization_id, case_id, direction, kind, body, created_by) VALUES (s.organization_id, s.case_id, 'from_adviser', 'message', 'Thank you. We have checked your budget form and updated your records.', auth.uid());
  RETURN jsonb_build_object('entries', n, 'totals', tot);
END $$;

REVOKE ALL ON FUNCTION public.dv_sfs_category(text), public.dv_sfs_monthly(numeric,text), public.dv_sfs_totals(uuid), public.portal_sfs_get(text), public.portal_sfs_save(text,jsonb,text,jsonb), public.portal_sfs_submit(text,boolean),
  public.dv_sfs_subs(uuid), public.dv_sfs_sub_get(uuid), public.dv_sfs_line_adjust(uuid,numeric,text), public.dv_sfs_return(uuid,text), public.dv_sfs_accept(uuid,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_sfs_get(text), public.portal_sfs_save(text,jsonb,text,jsonb), public.portal_sfs_submit(text,boolean) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_sfs_subs(uuid), public.dv_sfs_sub_get(uuid), public.dv_sfs_line_adjust(uuid,numeric,text), public.dv_sfs_return(uuid,text), public.dv_sfs_accept(uuid,text) TO authenticated;
