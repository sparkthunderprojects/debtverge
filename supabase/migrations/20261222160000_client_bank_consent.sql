-- Open banking consent: the client agrees (and can withdraw) in the portal; the case shows the status.
-- Consent lasts 90 days and is then shown as expired until the client renews. Rows are never deleted.
CREATE TABLE IF NOT EXISTS public.client_bank_consents (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  case_id uuid NOT NULL REFERENCES public.debt_cases(id),
  status text NOT NULL DEFAULT 'accepted' CHECK (status IN ('accepted','withdrawn')),
  consent_version text NOT NULL DEFAULT 'v1',
  scope text NOT NULL DEFAULT 'accounts_balances_transactions',
  bank_name text CHECK (length(bank_name) <= 80),
  accepted_at timestamptz NOT NULL DEFAULT now(),
  expires_at timestamptz NOT NULL DEFAULT now() + interval '90 days',
  withdrawn_at timestamptz, withdrawn_reason text CHECK (length(withdrawn_reason) <= 200),
  provider text, provider_ref text, connected_at timestamptz,
  created_at timestamptz NOT NULL DEFAULT now()
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_bank_consent_one_live ON public.client_bank_consents (case_id) WHERE status = 'accepted';
CREATE INDEX IF NOT EXISTS idx_bank_consent_case ON public.client_bank_consents (case_id, created_at DESC);
ALTER TABLE public.client_bank_consents ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.client_bank_consents FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.client_bank_consents TO service_role;
CREATE POLICY deny_all_clients ON public.client_bank_consents AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false);
CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.client_bank_consents FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete();
CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.client_bank_consents FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row();

CREATE OR REPLACE FUNCTION public.dv_bank_state(p_case uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT coalesce((SELECT jsonb_build_object(
      'state', CASE WHEN c.status = 'withdrawn' THEN 'withdrawn' WHEN c.expires_at <= now() THEN 'expired' ELSE 'accepted' END,
      'accepted_at', c.accepted_at, 'expires_at', c.expires_at, 'withdrawn_at', c.withdrawn_at, 'bank_name', c.bank_name,
      'connected', c.connected_at IS NOT NULL, 'days_left', greatest(0, ceil(extract(epoch FROM (c.expires_at - now())) / 86400))::int)
    FROM client_bank_consents c WHERE c.case_id = p_case ORDER BY c.created_at DESC, c.id LIMIT 1), jsonb_build_object('state', 'none'))
$$;

CREATE OR REPLACE FUNCTION public.portal_bank_get(p_session text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session);
BEGIN RETURN dv_bank_state(a.case_id); END $$;

CREATE OR REPLACE FUNCTION public.portal_bank_accept(p_session text, p_agreed boolean, p_bank text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session);
BEGIN
  IF p_agreed IS NOT TRUE THEN RAISE EXCEPTION 'please tick the box to agree' USING ERRCODE = '22023'; END IF;
  IF p_bank IS NOT NULL AND length(btrim(p_bank)) > 80 THEN RAISE EXCEPTION 'the bank name is too long' USING ERRCODE = '22023'; END IF;
  PERFORM dv_rate_check('portal_bank_accept', 10, 3600);
  UPDATE client_bank_consents SET status = 'withdrawn', withdrawn_at = now(), withdrawn_reason = 'renewed' WHERE case_id = a.case_id AND status = 'accepted';
  INSERT INTO client_bank_consents (organization_id, case_id, bank_name) VALUES (a.organization_id, a.case_id, nullif(btrim(coalesce(p_bank, '')), ''));
  RETURN dv_bank_state(a.case_id);
END $$;

CREATE OR REPLACE FUNCTION public.portal_bank_withdraw(p_session text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE a client_portal_access := portal_ctx(p_session);
BEGIN
  UPDATE client_bank_consents SET status = 'withdrawn', withdrawn_at = now(), withdrawn_reason = 'client withdrew' WHERE case_id = a.case_id AND status = 'accepted';
  RETURN dv_bank_state(a.case_id);
END $$;

CREATE OR REPLACE FUNCTION public.dv_bank_consents(p_case uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
BEGIN
  IF NOT dv_can_read_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN jsonb_build_object('current', dv_bank_state(p_case),
    'history', coalesce((SELECT jsonb_agg(jsonb_build_object('accepted_at', c.accepted_at, 'expires_at', c.expires_at, 'withdrawn_at', c.withdrawn_at, 'reason', c.withdrawn_reason, 'bank_name', c.bank_name) ORDER BY c.created_at DESC)
      FROM client_bank_consents c WHERE c.case_id = p_case), '[]'));
END $$;

REVOKE ALL ON FUNCTION public.dv_bank_state(uuid), public.portal_bank_get(text), public.portal_bank_accept(text,boolean,text), public.portal_bank_withdraw(text), public.dv_bank_consents(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.portal_bank_get(text), public.portal_bank_accept(text,boolean,text), public.portal_bank_withdraw(text) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_bank_consents(uuid) TO authenticated;
