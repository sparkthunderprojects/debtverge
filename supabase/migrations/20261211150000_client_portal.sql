-- Client portal: a private link per client, unlocked with their date of birth, then a session. Clients never get a Supabase login.
-- Everything a client can reach goes through the functions below, scoped to the one case their link belongs to.

CREATE TABLE IF NOT EXISTS public.client_portal_access (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  case_id uuid NOT NULL REFERENCES public.debt_cases(id),
  token_hash text NOT NULL UNIQUE,
  created_by uuid DEFAULT auth.uid(), created_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT now() + interval '90 days',
  revoked_at timestamptz,
  failed_attempts int NOT NULL DEFAULT 0, locked_until timestamptz,
  last_login_at timestamptz
);
CREATE INDEX IF NOT EXISTS idx_portal_access_case ON public.client_portal_access (case_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.client_portal_sessions (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  access_id uuid NOT NULL REFERENCES public.client_portal_access(id),
  token_hash text NOT NULL UNIQUE,
  created_at timestamptz NOT NULL DEFAULT now(), last_seen_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT now() + interval '8 hours',
  ended_at timestamptz
);

CREATE TABLE IF NOT EXISTS public.client_portal_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  case_id uuid NOT NULL REFERENCES public.debt_cases(id),
  direction text NOT NULL CHECK (direction IN ('from_client','from_adviser')),
  kind text NOT NULL DEFAULT 'message' CHECK (kind IN ('message','income_change','spending_change','circumstances','call_me')),
  body text NOT NULL CHECK (length(btrim(body)) BETWEEN 2 AND 3000),
  created_at timestamptz NOT NULL DEFAULT now(), created_by uuid,
  handled_at timestamptz, handled_by uuid
);
CREATE INDEX IF NOT EXISTS idx_portal_msgs_case ON public.client_portal_messages (case_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.client_portal_uploads (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  case_id uuid NOT NULL REFERENCES public.debt_cases(id),
  document_id uuid NOT NULL REFERENCES public.case_documents(id),
  category text NOT NULL CHECK (category IN ('bank_statement','payslip','id','benefits','bill','other')),
  uploaded_at timestamptz NOT NULL DEFAULT now(),
  reviewed_at timestamptz, reviewed_by uuid
);
CREATE INDEX IF NOT EXISTS idx_portal_uploads_case ON public.client_portal_uploads (case_id, uploaded_at DESC);

ALTER TABLE public.case_documents ADD COLUMN IF NOT EXISTS client_visible boolean NOT NULL DEFAULT false;

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['client_portal_access','client_portal_sessions','client_portal_messages','client_portal_uploads'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', t);
    EXECUTE format('CREATE POLICY deny_all_clients ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false)', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['client_portal_access','client_portal_messages','client_portal_uploads'] LOOP
    EXECUTE format('CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete()', t);
    EXECUTE format('CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row()', t);
  END LOOP;
END $$;

-- ---------- helpers (never callable from the browser) ----------
CREATE OR REPLACE FUNCTION public.portal_hash(p text) RETURNS text LANGUAGE sql IMMUTABLE AS $$ SELECT encode(sha256(convert_to(coalesce(p,''), 'UTF8')), 'hex') $$;

-- Checks a session (idle 30 minutes, 8 hours at most) and returns the access row. Raises 28000 when it is no longer valid.
CREATE OR REPLACE FUNCTION public.portal_ctx(p_session text) RETURNS public.client_portal_access
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE s client_portal_sessions; a client_portal_access;
BEGIN
  SELECT * INTO s FROM client_portal_sessions WHERE token_hash = portal_hash(p_session) FOR UPDATE;
  IF s.id IS NULL OR s.ended_at IS NOT NULL OR s.expires_at < now() OR s.last_seen_at < now() - interval '30 minutes' THEN
    RAISE EXCEPTION 'session expired' USING ERRCODE = '28000';
  END IF;
  SELECT * INTO a FROM client_portal_access WHERE id = s.access_id;
  IF a.id IS NULL OR a.revoked_at IS NOT NULL OR a.expires_at < now() THEN RAISE EXCEPTION 'session expired' USING ERRCODE = '28000'; END IF;
  IF NOT EXISTS (SELECT 1 FROM debt_cases WHERE id = a.case_id AND deleted_at IS NULL) THEN RAISE EXCEPTION 'session expired' USING ERRCODE = '28000'; END IF;
  UPDATE client_portal_sessions SET last_seen_at = now() WHERE id = s.id;
  RETURN a;
END $$;

-- ---------- adviser side ----------
CREATE OR REPLACE FUNCTION public.dv_portal_invite(p_case uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE c debt_cases; tok text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', '');
BEGIN
  SELECT * INTO c FROM debt_cases WHERE id = p_case AND deleted_at IS NULL;
  IF c.id IS NULL OR NOT dv_can_edit_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF NOT EXISTS (SELECT 1 FROM debt_customer_profiles WHERE case_id = p_case AND date_of_birth IS NOT NULL) THEN
    RAISE EXCEPTION 'add the client''s date of birth in their profile first: it is how they unlock the portal' USING ERRCODE = '22023';
  END IF;
  UPDATE client_portal_access SET revoked_at = now() WHERE case_id = p_case AND revoked_at IS NULL;
  INSERT INTO client_portal_access (organization_id, case_id, token_hash) VALUES (c.organization_id, p_case, portal_hash(tok));
  RETURN tok;
END $$;

CREATE OR REPLACE FUNCTION public.dv_portal_revoke(p_case uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
  IF NOT dv_can_edit_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  UPDATE client_portal_access SET revoked_at = now() WHERE case_id = p_case AND revoked_at IS NULL;
  UPDATE client_portal_sessions SET ended_at = now() WHERE ended_at IS NULL AND access_id IN (SELECT id FROM client_portal_access WHERE case_id = p_case);
END $$;

CREATE OR REPLACE FUNCTION public.dv_portal_status(p_case uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access;
BEGIN
  IF NOT dv_can_read_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT * INTO a FROM client_portal_access WHERE case_id = p_case ORDER BY created_at DESC LIMIT 1;
  IF a.id IS NULL THEN RETURN jsonb_build_object('has_link', false); END IF;
  RETURN jsonb_build_object('has_link', true, 'active', a.revoked_at IS NULL AND a.expires_at > now(), 'created_at', a.created_at, 'expires_at', a.expires_at, 'revoked_at', a.revoked_at,
    'last_login_at', a.last_login_at, 'locked', a.locked_until IS NOT NULL AND a.locked_until > now(), 'has_dob', EXISTS (SELECT 1 FROM debt_customer_profiles WHERE case_id = p_case AND date_of_birth IS NOT NULL));
END $$;

CREATE OR REPLACE FUNCTION public.dv_portal_messages(p_case uuid) RETURNS TABLE (id uuid, direction text, kind text, body text, created_at timestamptz, handled_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT m.id, m.direction, m.kind, m.body, m.created_at, m.handled_at FROM client_portal_messages m WHERE m.case_id = p_case AND dv_can_read_case(p_case) ORDER BY m.created_at DESC LIMIT 100
$$;

CREATE OR REPLACE FUNCTION public.dv_portal_reply(p_case uuid, p_body text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE c debt_cases; rid uuid;
BEGIN
  SELECT * INTO c FROM debt_cases WHERE id = p_case AND deleted_at IS NULL;
  IF c.id IS NULL OR NOT dv_can_edit_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_body IS NULL OR length(btrim(p_body)) < 2 THEN RAISE EXCEPTION 'write a reply' USING ERRCODE = '22023'; END IF;
  INSERT INTO client_portal_messages (organization_id, case_id, direction, kind, body, created_by) VALUES (c.organization_id, p_case, 'from_adviser', 'message', btrim(p_body), auth.uid()) RETURNING id INTO rid;
  UPDATE client_portal_messages SET handled_at = now(), handled_by = auth.uid() WHERE case_id = p_case AND direction = 'from_client' AND handled_at IS NULL;
  RETURN rid;
END $$;

CREATE OR REPLACE FUNCTION public.dv_portal_message_done(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE m client_portal_messages;
BEGIN
  SELECT * INTO m FROM client_portal_messages WHERE id = p_id;
  IF m.id IS NULL OR NOT dv_can_edit_case(m.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  UPDATE client_portal_messages SET handled_at = now(), handled_by = auth.uid() WHERE id = p_id AND handled_at IS NULL;
END $$;

CREATE OR REPLACE FUNCTION public.dv_portal_uploads(p_case uuid) RETURNS TABLE (id uuid, document_id uuid, name text, category text, uploaded_at timestamptz, reviewed_at timestamptz, storage_path text, size_bytes bigint)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT u.id, u.document_id, d.name, u.category, u.uploaded_at, u.reviewed_at, d.storage_path, d.size_bytes FROM client_portal_uploads u JOIN case_documents d ON d.id = u.document_id WHERE u.case_id = p_case AND dv_can_read_case(p_case) ORDER BY u.uploaded_at DESC LIMIT 200
$$;

CREATE OR REPLACE FUNCTION public.dv_portal_upload_reviewed(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE u client_portal_uploads;
BEGIN
  SELECT * INTO u FROM client_portal_uploads WHERE id = p_id;
  IF u.id IS NULL OR NOT dv_can_edit_case(u.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  UPDATE client_portal_uploads SET reviewed_at = now(), reviewed_by = auth.uid() WHERE id = p_id AND reviewed_at IS NULL;
END $$;

CREATE OR REPLACE FUNCTION public.dv_portal_share_document(p_doc uuid, p_share boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE d case_documents;
BEGIN
  SELECT * INTO d FROM case_documents WHERE id = p_doc;
  IF d.id IS NULL OR NOT dv_can_edit_case(d.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF d.storage_path IS NULL THEN RAISE EXCEPTION 'only files can be shared with the client' USING ERRCODE = '22023'; END IF;
  UPDATE case_documents SET client_visible = coalesce(p_share, false) WHERE id = p_doc;
END $$;

-- ---------- client side (anon) ----------
CREATE OR REPLACE FUNCTION public.portal_login(p_token text, p_dob date) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access; dob date; sess text := replace(gen_random_uuid()::text || gen_random_uuid()::text, '-', ''); attempts_left int;
BEGIN
  PERFORM dv_rate_check('portal_login', 300, 60);
  IF p_token IS NULL OR p_token !~ '^[a-f0-9]{64}$' THEN RETURN jsonb_build_object('ok', false, 'error', 'invalid_link'); END IF;
  SELECT * INTO a FROM client_portal_access WHERE token_hash = portal_hash(p_token) FOR UPDATE;
  IF a.id IS NULL OR a.revoked_at IS NOT NULL OR a.expires_at < now() THEN RETURN jsonb_build_object('ok', false, 'error', 'invalid_link'); END IF;
  IF a.locked_until IS NOT NULL AND a.locked_until > now() THEN RETURN jsonb_build_object('ok', false, 'error', 'locked'); END IF;
  SELECT date_of_birth INTO dob FROM debt_customer_profiles WHERE case_id = a.case_id;
  IF dob IS NULL THEN RETURN jsonb_build_object('ok', false, 'error', 'invalid_link'); END IF;
  IF p_dob IS NULL OR p_dob <> dob THEN
    UPDATE client_portal_access SET failed_attempts = failed_attempts + 1, locked_until = CASE WHEN failed_attempts + 1 >= 5 THEN now() + interval '30 minutes' ELSE locked_until END WHERE id = a.id;
    attempts_left := greatest(5 - (a.failed_attempts + 1), 0);
    RETURN jsonb_build_object('ok', false, 'error', CASE WHEN attempts_left = 0 THEN 'locked' ELSE 'wrong' END, 'attempts_left', attempts_left);
  END IF;
  UPDATE client_portal_access SET failed_attempts = 0, locked_until = NULL, last_login_at = now() WHERE id = a.id;
  INSERT INTO client_portal_sessions (access_id, token_hash) VALUES (a.id, portal_hash(sess));
  RETURN jsonb_build_object('ok', true, 'session', sess);
END $$;

CREATE OR REPLACE FUNCTION public.portal_logout(p_session text) RETURNS void
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$ UPDATE client_portal_sessions SET ended_at = now() WHERE token_hash = portal_hash(p_session) AND ended_at IS NULL $$;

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
    'appointments', coalesce((SELECT jsonb_agg(jsonb_build_object('starts_at', x.starts_at, 'minutes', x.duration_minutes, 'what', CASE x.kind WHEN 'annual_review_call' THEN 'Phone call about your yearly review' WHEN 'payment_change_call' THEN 'Phone call about your payment' WHEN 'welfare_call' THEN 'Check-in call' WHEN 'visit' THEN 'Visit' ELSE 'Phone call' END) ORDER BY x.starts_at)
                              FROM case_appointments x WHERE x.case_id = c.id AND x.status = 'scheduled' AND x.starts_at > now() - interval '1 hour' AND x.starts_at < now() + interval '90 days'), '[]'),
    'documents', coalesce((SELECT jsonb_agg(jsonb_build_object('id', d.id, 'name', d.name, 'created_at', d.created_at) ORDER BY d.created_at DESC) FROM case_documents d WHERE d.case_id = c.id AND d.client_visible AND d.storage_path IS NOT NULL), '[]'),
    'uploads', coalesce((SELECT jsonb_agg(jsonb_build_object('name', d.name, 'category', u.category, 'uploaded_at', u.uploaded_at, 'seen', u.reviewed_at IS NOT NULL) ORDER BY u.uploaded_at DESC)
                         FROM (SELECT * FROM client_portal_uploads WHERE case_id = c.id ORDER BY uploaded_at DESC LIMIT 30) u JOIN case_documents d ON d.id = u.document_id), '[]'),
    'messages', coalesce((SELECT jsonb_agg(jsonb_build_object('direction', m.direction, 'kind', m.kind, 'body', m.body, 'created_at', m.created_at) ORDER BY m.created_at DESC)
                          FROM (SELECT * FROM client_portal_messages WHERE case_id = c.id ORDER BY created_at DESC LIMIT 30) m), '[]')
  );
END $$;

CREATE OR REPLACE FUNCTION public.portal_send_message(p_session text, p_kind text, p_body text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session); c debt_cases; mid uuid; k text := coalesce(p_kind, 'message'); title text;
BEGIN
  IF k NOT IN ('message','income_change','spending_change','circumstances','call_me') THEN RAISE EXCEPTION 'unknown type' USING ERRCODE = '22023'; END IF;
  IF p_body IS NULL OR length(btrim(p_body)) < 2 OR length(p_body) > 3000 THEN RAISE EXCEPTION 'please write a message (up to 3000 characters)' USING ERRCODE = '22023'; END IF;
  IF (SELECT count(*) FROM client_portal_messages WHERE case_id = a.case_id AND direction = 'from_client' AND created_at > now() - interval '1 day') >= 10 THEN RAISE EXCEPTION 'you have sent a lot of messages today: we will reply soon' USING ERRCODE = '54000'; END IF;
  SELECT * INTO c FROM debt_cases WHERE id = a.case_id;
  INSERT INTO client_portal_messages (organization_id, case_id, direction, kind, body) VALUES (a.organization_id, a.case_id, 'from_client', k, btrim(p_body)) RETURNING id INTO mid;
  title := CASE k WHEN 'income_change' THEN 'Client says their income has changed: consider bringing the review forward' WHEN 'spending_change' THEN 'Client says their spending has changed: check the budget'
                  WHEN 'circumstances' THEN 'Client reported a change in circumstances: read and respond' WHEN 'call_me' THEN 'Client asked for a call back' ELSE 'Client sent a message through the portal' END;
  INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key)
  VALUES (a.case_id, a.organization_id, title, CASE WHEN k = 'call_me' THEN 'call' ELSE 'task' END, current_date, 'open', c.assigned_to, 'auto', 'portal:msg:' || mid) ON CONFLICT DO NOTHING;
END $$;

-- A one-hour link into the existing secure bank set-up page, so the client can change their bank account. Nothing is collected here.
CREATE OR REPLACE FUNCTION public.portal_payment_link(p_session text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session); c debt_cases; tok text;
BEGIN
  SELECT * INTO c FROM debt_cases WHERE id = a.case_id;
  IF (SELECT count(*) FROM payment_links WHERE case_id = a.case_id AND channel = 'portal' AND created_at > now() - interval '1 day') >= 5 THEN RAISE EXCEPTION 'please try again later' USING ERRCODE = '54000'; END IF;
  INSERT INTO payment_links (organization_id, case_id, amount, reason, expires_at, channel, created_by)
  VALUES (a.organization_id, a.case_id, greatest(coalesce(c.installment_amount, 0), 1), 'Change bank details', now() + interval '1 hour', 'portal', NULL) RETURNING token INTO tok;
  RETURN tok;
END $$;

-- ---------- service role only: used by the file edge function ----------
CREATE OR REPLACE FUNCTION public.portal_session_service(p_session text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session);
BEGIN RETURN jsonb_build_object('case_id', a.case_id, 'organization_id', a.organization_id, 'uploads_today', (SELECT count(*) FROM client_portal_uploads WHERE case_id = a.case_id AND uploaded_at > now() - interval '1 day')); END $$;

CREATE OR REPLACE FUNCTION public.portal_record_upload(p_session text, p_category text, p_name text, p_path text, p_mime text, p_size bigint) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session); c debt_cases; did uuid; uid uuid;
BEGIN
  IF p_category NOT IN ('bank_statement','payslip','id','benefits','bill','other') THEN RAISE EXCEPTION 'choose what the file is' USING ERRCODE = '22023'; END IF;
  IF split_part(p_path, '/', 1) <> a.case_id::text THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT * INTO c FROM debt_cases WHERE id = a.case_id;
  INSERT INTO case_documents (case_id, organization_id, name, category, storage_path, mime_type, size_bytes, created_by) VALUES (a.case_id, a.organization_id, left(p_name, 200), 'client_upload', p_path, p_mime, p_size, NULL) RETURNING id INTO did;
  INSERT INTO client_portal_uploads (organization_id, case_id, document_id, category) VALUES (a.organization_id, a.case_id, did, p_category) RETURNING id INTO uid;
  INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key)
  VALUES (a.case_id, a.organization_id, 'Client sent documents through the portal: open them in Documents & Letters', 'task', current_date, 'open', c.assigned_to, 'auto', 'portal:upload:' || a.case_id || ':' || current_date) ON CONFLICT DO NOTHING;
  RETURN did;
END $$;

CREATE OR REPLACE FUNCTION public.portal_doc_path(p_session text, p_doc uuid) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session); p text;
BEGIN
  SELECT d.storage_path INTO p FROM case_documents d WHERE d.id = p_doc AND d.case_id = a.case_id AND d.storage_path IS NOT NULL
     AND (d.client_visible OR EXISTS (SELECT 1 FROM client_portal_uploads u WHERE u.document_id = d.id));
  RETURN p;
END $$;

REVOKE ALL ON FUNCTION public.portal_hash(text), public.portal_ctx(text), public.dv_portal_invite(uuid), public.dv_portal_revoke(uuid), public.dv_portal_status(uuid), public.dv_portal_messages(uuid), public.dv_portal_reply(uuid,text),
  public.dv_portal_message_done(uuid), public.dv_portal_uploads(uuid), public.dv_portal_upload_reviewed(uuid), public.dv_portal_share_document(uuid,boolean),
  public.portal_login(text,date), public.portal_logout(text), public.portal_overview(text), public.portal_send_message(text,text,text), public.portal_payment_link(text),
  public.portal_session_service(text), public.portal_record_upload(text,text,text,text,text,bigint), public.portal_doc_path(text,uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_portal_invite(uuid), public.dv_portal_revoke(uuid), public.dv_portal_status(uuid), public.dv_portal_messages(uuid), public.dv_portal_reply(uuid,text),
  public.dv_portal_message_done(uuid), public.dv_portal_uploads(uuid), public.dv_portal_upload_reviewed(uuid), public.dv_portal_share_document(uuid,boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.portal_login(text,date), public.portal_logout(text), public.portal_overview(text), public.portal_send_message(text,text,text), public.portal_payment_link(text) TO anon;
GRANT EXECUTE ON FUNCTION public.portal_hash(text), public.portal_ctx(text), public.portal_session_service(text), public.portal_record_upload(text,text,text,text,text,bigint), public.portal_doc_path(text,uuid) TO service_role;
-- Client uploads are stored in the existing private case-documents bucket (first path segment = case id), so staff open them like any other document.
