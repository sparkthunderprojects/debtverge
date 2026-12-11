-- Comprehensive creditors: a firm-wide directory (addresses, contacts, bank details with a two-person approval),
-- richer fields on each debt, and a recorded history when a debt is sold on to another creditor.

CREATE TABLE IF NOT EXISTS public.creditor_directory (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 200),
  kind text NOT NULL DEFAULT 'lender' CHECK (kind IN ('lender','debt_purchaser','collection_agent','utility','telecoms','council','hmrc','landlord','government','other')),
  trading_names text CHECK (length(trading_names) <= 500),
  address_line1 text CHECK (length(address_line1) <= 200), address_line2 text CHECK (length(address_line2) <= 200),
  town text CHECK (length(town) <= 100), county text CHECK (length(county) <= 100), postcode text CHECK (length(postcode) <= 12), country text NOT NULL DEFAULT 'United Kingdom',
  phone text CHECK (length(phone) <= 40), email text CHECK (length(email) <= 200), proposals_email text CHECK (length(proposals_email) <= 200), website text CHECK (length(website) <= 300),
  fca_reference text CHECK (length(fca_reference) <= 20), companies_house_no text CHECK (length(companies_house_no) <= 20),
  accepts_electronic_proposals boolean NOT NULL DEFAULT false,
  notes text CHECK (length(notes) <= 3000),
  active boolean NOT NULL DEFAULT true,
  created_by uuid DEFAULT auth.uid(), created_at timestamptz NOT NULL DEFAULT now(), updated_by uuid, updated_at timestamptz
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_creditor_directory_name ON public.creditor_directory (organization_id, lower(btrim(name)), coalesce(upper(replace(postcode,' ','')),''));
CREATE INDEX IF NOT EXISTS idx_creditor_directory_search ON public.creditor_directory (organization_id, lower(name));

CREATE TABLE IF NOT EXISTS public.creditor_contacts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  directory_id uuid NOT NULL REFERENCES public.creditor_directory(id),
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 150),
  role text CHECK (length(role) <= 100), department text CHECK (length(department) <= 100),
  phone text CHECK (length(phone) <= 40), email text CHECK (length(email) <= 200),
  notes text CHECK (length(notes) <= 1000),
  active boolean NOT NULL DEFAULT true,
  created_by uuid DEFAULT auth.uid(), created_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_creditor_contacts_dir ON public.creditor_contacts (directory_id, active);

-- Bank details are where payment-diversion fraud happens, so a change is requested by one person, checked by a phone call to a number we already hold,
-- and approved by a different manager. Only one approved account is current; earlier ones are kept.
CREATE TABLE IF NOT EXISTS public.creditor_bank_accounts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  directory_id uuid NOT NULL REFERENCES public.creditor_directory(id),
  payee_name text NOT NULL CHECK (length(btrim(payee_name)) BETWEEN 2 AND 200),
  bank_name text CHECK (length(bank_name) <= 150),
  sort_code text NOT NULL CHECK (sort_code ~ '^[0-9]{6}$'),
  account_number text NOT NULL CHECK (account_number ~ '^[0-9]{6,8}$'),
  payment_reference_format text CHECK (length(payment_reference_format) <= 200),
  status text NOT NULL DEFAULT 'pending' CHECK (status IN ('pending','approved','rejected','superseded')),
  callback_verified boolean NOT NULL DEFAULT false,
  verification_note text NOT NULL CHECK (length(btrim(verification_note)) >= 10 AND length(verification_note) <= 1000),
  requested_by uuid NOT NULL DEFAULT auth.uid(), requested_at timestamptz NOT NULL DEFAULT now(),
  decided_by uuid, decided_at timestamptz, decision_note text CHECK (length(decision_note) <= 1000),
  CHECK (status = 'pending' OR decided_by IS NOT NULL),
  CHECK (decided_by IS NULL OR decided_by <> requested_by)
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_creditor_bank_one_approved ON public.creditor_bank_accounts (directory_id) WHERE status = 'approved';
CREATE INDEX IF NOT EXISTS idx_creditor_bank_dir ON public.creditor_bank_accounts (directory_id, requested_at DESC);

CREATE TABLE IF NOT EXISTS public.creditor_bank_access_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL, bank_account_id uuid NOT NULL REFERENCES public.creditor_bank_accounts(id),
  user_id uuid NOT NULL DEFAULT auth.uid(), viewed_at timestamptz NOT NULL DEFAULT now()
);

-- More about each debt
ALTER TABLE public.debt_creditors
  ADD COLUMN IF NOT EXISTS directory_id uuid REFERENCES public.creditor_directory(id),
  ADD COLUMN IF NOT EXISTS collection_agent_id uuid REFERENCES public.creditor_directory(id),
  ADD COLUMN IF NOT EXISTS original_creditor_name text,
  ADD COLUMN IF NOT EXISTS status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','proposal_sent','accepted','rejected','disputed','settled','paid_in_full','written_off','statute_barred','sold_on')),
  ADD COLUMN IF NOT EXISTS account_opened_on date,
  ADD COLUMN IF NOT EXISTS default_date date,
  ADD COLUMN IF NOT EXISTS arrears_amount numeric(12,2) CHECK (arrears_amount >= 0),
  ADD COLUMN IF NOT EXISTS credit_limit numeric(12,2) CHECK (credit_limit >= 0),
  ADD COLUMN IF NOT EXISTS joint_debt boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS joint_with text CHECK (length(joint_with) <= 200),
  ADD COLUMN IF NOT EXISTS interest_frozen_on date,
  ADD COLUMN IF NOT EXISTS charges_frozen boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS proposal_sent_on date,
  ADD COLUMN IF NOT EXISTS response_received_on date,
  ADD COLUMN IF NOT EXISTS cca_requested_on date,
  ADD COLUMN IF NOT EXISTS cca_received_on date,
  ADD COLUMN IF NOT EXISTS payment_reference text CHECK (length(payment_reference) <= 100),
  ADD COLUMN IF NOT EXISTS debt_notes text CHECK (length(debt_notes) <= 3000);
CREATE INDEX IF NOT EXISTS idx_debt_creditors_directory ON public.debt_creditors (directory_id) WHERE directory_id IS NOT NULL;

-- When a debt is sold on, the old holder stays on record
CREATE TABLE IF NOT EXISTS public.debt_assignments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  debt_id uuid NOT NULL REFERENCES public.debt_creditors(id),
  case_id uuid NOT NULL REFERENCES public.debt_cases(id),
  from_directory_id uuid REFERENCES public.creditor_directory(id), from_name text NOT NULL,
  to_directory_id uuid NOT NULL REFERENCES public.creditor_directory(id), to_name text NOT NULL,
  from_reference text, to_reference text,
  effective_on date NOT NULL, notified_on date,
  balance_at_transfer numeric(12,2),
  note text CHECK (length(note) <= 1000),
  recorded_by uuid NOT NULL DEFAULT auth.uid(), recorded_at timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_debt_assignments_debt ON public.debt_assignments (debt_id, recorded_at DESC);

DO $$ DECLARE t text; BEGIN
  FOREACH t IN ARRAY ARRAY['creditor_directory','creditor_contacts','creditor_bank_accounts','creditor_bank_access_log','debt_assignments'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', t);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', t);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', t);
    EXECUTE format('CREATE POLICY deny_all_clients ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false)', t);
    EXECUTE format('CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete()', t);
  END LOOP;
  FOREACH t IN ARRAY ARRAY['creditor_directory','creditor_contacts','creditor_bank_accounts','debt_assignments'] LOOP
    EXECUTE format('CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row()', t);
  END LOOP;
END $$;

-- Who may use the directory: any signed-in member of the firm (second step passed)
CREATE OR REPLACE FUNCTION public.dv_dir_org() RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org();
BEGIN
  IF o IS NULL OR NOT dv_is_org_member(o) OR NOT dv_mfa_ok(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN o;
END $$;

CREATE OR REPLACE FUNCTION public.dv_creditor_dir_search(p_q text DEFAULT NULL)
RETURNS TABLE (id uuid, name text, kind text, town text, postcode text, phone text, proposals_email text, has_bank boolean)
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_dir_org(); q text := btrim(coalesce(p_q,''));
BEGIN
  RETURN QUERY SELECT d.id, d.name, d.kind, d.town, d.postcode, d.phone, d.proposals_email,
         EXISTS (SELECT 1 FROM creditor_bank_accounts b WHERE b.directory_id = d.id AND b.status = 'approved')
    FROM creditor_directory d
   WHERE d.organization_id = o AND d.active AND (q = '' OR d.name ILIKE '%' || replace(replace(q,'%','\%'),'_','\_') || '%' OR coalesce(d.trading_names,'') ILIKE '%' || replace(replace(q,'%','\%'),'_','\_') || '%')
   ORDER BY d.name LIMIT 25;
END $$;

-- One directory record with contacts and bank accounts (account numbers masked)
CREATE OR REPLACE FUNCTION public.dv_creditor_dir_get(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_dir_org(); d creditor_directory;
BEGIN
  SELECT * INTO d FROM creditor_directory WHERE id = p_id AND organization_id = o;
  IF d.id IS NULL THEN RETURN NULL; END IF;
  RETURN jsonb_build_object(
    'directory', to_jsonb(d) - 'organization_id',
    'contacts', coalesce((SELECT jsonb_agg(to_jsonb(c) - 'organization_id' ORDER BY c.name) FROM creditor_contacts c WHERE c.directory_id = d.id AND c.active), '[]'),
    'bank_accounts', coalesce((SELECT jsonb_agg(jsonb_build_object('id', b.id, 'payee_name', b.payee_name, 'bank_name', b.bank_name, 'sort_code_masked', '••-••-' || right(b.sort_code,2),
        'account_masked', '••••' || right(b.account_number,4), 'payment_reference_format', b.payment_reference_format, 'status', b.status, 'callback_verified', b.callback_verified,
        'verification_note', b.verification_note, 'requested_by', b.requested_by, 'requested_at', b.requested_at, 'decided_at', b.decided_at, 'decision_note', b.decision_note,
        'can_decide', (b.status = 'pending' AND dv_is_manager(o) AND b.requested_by <> auth.uid())) ORDER BY b.requested_at DESC) FROM creditor_bank_accounts b WHERE b.directory_id = d.id), '[]'),
    'debts_linked', (SELECT count(*) FROM debt_creditors x JOIN debt_cases c ON c.id = x.case_id WHERE x.directory_id = d.id AND c.organization_id = o AND c.deleted_at IS NULL));
END $$;

CREATE OR REPLACE FUNCTION public.dv_creditor_dir_save(p_id uuid, p jsonb) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_dir_org(); rid uuid := p_id; k text;
BEGIN
  FOR k IN SELECT jsonb_object_keys(p) LOOP
    IF k NOT IN ('name','kind','trading_names','address_line1','address_line2','town','county','postcode','country','phone','email','proposals_email','website','fca_reference','companies_house_no','accepts_electronic_proposals','notes') THEN
      RAISE EXCEPTION 'unknown field %', k USING ERRCODE = '22023'; END IF;
  END LOOP;
  IF p_id IS NULL THEN
    INSERT INTO creditor_directory (organization_id, name, kind, trading_names, address_line1, address_line2, town, county, postcode, country, phone, email, proposals_email, website, fca_reference, companies_house_no, accepts_electronic_proposals, notes)
    VALUES (o, btrim(p->>'name'), coalesce(nullif(p->>'kind',''),'lender'), nullif(btrim(p->>'trading_names'),''), nullif(btrim(p->>'address_line1'),''), nullif(btrim(p->>'address_line2'),''), nullif(btrim(p->>'town'),''), nullif(btrim(p->>'county'),''),
            nullif(btrim(p->>'postcode'),''), coalesce(nullif(btrim(p->>'country'),''),'United Kingdom'), nullif(btrim(p->>'phone'),''), nullif(btrim(p->>'email'),''), nullif(btrim(p->>'proposals_email'),''), nullif(btrim(p->>'website'),''),
            nullif(btrim(p->>'fca_reference'),''), nullif(btrim(p->>'companies_house_no'),''), coalesce((p->>'accepts_electronic_proposals')::boolean,false), nullif(btrim(p->>'notes'),''))
    RETURNING id INTO rid;
  ELSE
    PERFORM 1 FROM creditor_directory WHERE id = p_id AND organization_id = o FOR UPDATE;
    IF NOT FOUND THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
    UPDATE creditor_directory SET
      name = coalesce(nullif(btrim(p->>'name'),''), name), kind = coalesce(nullif(p->>'kind',''), kind),
      trading_names = CASE WHEN p ? 'trading_names' THEN nullif(btrim(p->>'trading_names'),'') ELSE trading_names END,
      address_line1 = CASE WHEN p ? 'address_line1' THEN nullif(btrim(p->>'address_line1'),'') ELSE address_line1 END,
      address_line2 = CASE WHEN p ? 'address_line2' THEN nullif(btrim(p->>'address_line2'),'') ELSE address_line2 END,
      town = CASE WHEN p ? 'town' THEN nullif(btrim(p->>'town'),'') ELSE town END,
      county = CASE WHEN p ? 'county' THEN nullif(btrim(p->>'county'),'') ELSE county END,
      postcode = CASE WHEN p ? 'postcode' THEN nullif(btrim(p->>'postcode'),'') ELSE postcode END,
      country = coalesce(nullif(btrim(p->>'country'),''), country),
      phone = CASE WHEN p ? 'phone' THEN nullif(btrim(p->>'phone'),'') ELSE phone END,
      email = CASE WHEN p ? 'email' THEN nullif(btrim(p->>'email'),'') ELSE email END,
      proposals_email = CASE WHEN p ? 'proposals_email' THEN nullif(btrim(p->>'proposals_email'),'') ELSE proposals_email END,
      website = CASE WHEN p ? 'website' THEN nullif(btrim(p->>'website'),'') ELSE website END,
      fca_reference = CASE WHEN p ? 'fca_reference' THEN nullif(btrim(p->>'fca_reference'),'') ELSE fca_reference END,
      companies_house_no = CASE WHEN p ? 'companies_house_no' THEN nullif(btrim(p->>'companies_house_no'),'') ELSE companies_house_no END,
      accepts_electronic_proposals = coalesce((p->>'accepts_electronic_proposals')::boolean, accepts_electronic_proposals),
      notes = CASE WHEN p ? 'notes' THEN nullif(btrim(p->>'notes'),'') ELSE notes END,
      updated_by = auth.uid(), updated_at = now()
    WHERE id = p_id;
  END IF;
  RETURN rid;
END $$;

CREATE OR REPLACE FUNCTION public.dv_creditor_contact_save(p_dir uuid, p_id uuid, p_name text, p_role text, p_department text, p_phone text, p_email text, p_notes text, p_active boolean DEFAULT true) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_dir_org(); rid uuid := p_id;
BEGIN
  PERFORM 1 FROM creditor_directory WHERE id = p_dir AND organization_id = o;
  IF NOT FOUND THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_name IS NULL OR btrim(p_name) = '' THEN RAISE EXCEPTION 'enter the contact''s name' USING ERRCODE = '22023'; END IF;
  IF p_id IS NULL THEN
    INSERT INTO creditor_contacts (organization_id, directory_id, name, role, department, phone, email, notes) VALUES (o, p_dir, btrim(p_name), nullif(btrim(p_role),''), nullif(btrim(p_department),''), nullif(btrim(p_phone),''), nullif(btrim(p_email),''), nullif(btrim(p_notes),'')) RETURNING id INTO rid;
  ELSE
    UPDATE creditor_contacts SET name = btrim(p_name), role = nullif(btrim(p_role),''), department = nullif(btrim(p_department),''), phone = nullif(btrim(p_phone),''), email = nullif(btrim(p_email),''), notes = nullif(btrim(p_notes),''), active = coalesce(p_active, active)
     WHERE id = p_id AND directory_id = p_dir AND organization_id = o;
    IF NOT FOUND THEN RAISE EXCEPTION 'contact not found' USING ERRCODE = '22023'; END IF;
  END IF;
  RETURN rid;
END $$;

CREATE OR REPLACE FUNCTION public.dv_creditor_bank_request(p_dir uuid, p_payee text, p_bank text, p_sort text, p_account text, p_ref_format text, p_callback boolean, p_note text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_dir_org(); rid uuid; sc text := regexp_replace(coalesce(p_sort,''), '[^0-9]', '', 'g'); ac text := regexp_replace(coalesce(p_account,''), '[^0-9]', '', 'g');
BEGIN
  PERFORM 1 FROM creditor_directory WHERE id = p_dir AND organization_id = o;
  IF NOT FOUND THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF sc !~ '^[0-9]{6}$' THEN RAISE EXCEPTION 'a sort code has 6 digits' USING ERRCODE = '22023'; END IF;
  IF ac !~ '^[0-9]{6,8}$' THEN RAISE EXCEPTION 'an account number has 6 to 8 digits' USING ERRCODE = '22023'; END IF;
  IF NOT coalesce(p_callback, false) THEN RAISE EXCEPTION 'confirm you phoned the creditor on a number you already hold to check these details' USING ERRCODE = '22023'; END IF;
  IF p_note IS NULL OR length(btrim(p_note)) < 10 THEN RAISE EXCEPTION 'record who you spoke to, the number you called and when (at least 10 characters)' USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM creditor_bank_accounts WHERE directory_id = p_dir AND status = 'pending') THEN RAISE EXCEPTION 'a change is already waiting for approval' USING ERRCODE = '22023'; END IF;
  INSERT INTO creditor_bank_accounts (organization_id, directory_id, payee_name, bank_name, sort_code, account_number, payment_reference_format, callback_verified, verification_note)
  VALUES (o, p_dir, btrim(p_payee), nullif(btrim(p_bank),''), sc, ac, nullif(btrim(p_ref_format),''), true, btrim(p_note)) RETURNING id INTO rid;
  RETURN rid;
END $$;

CREATE OR REPLACE FUNCTION public.dv_creditor_bank_decide(p_id uuid, p_approve boolean, p_note text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_dir_org(); b creditor_bank_accounts;
BEGIN
  SELECT * INTO b FROM creditor_bank_accounts WHERE id = p_id AND organization_id = o FOR UPDATE;
  IF b.id IS NULL OR NOT dv_is_manager(o) THEN RAISE EXCEPTION 'managers only' USING ERRCODE = '42501'; END IF;
  IF b.status <> 'pending' THEN RAISE EXCEPTION 'this change has already been decided' USING ERRCODE = '22023'; END IF;
  IF b.requested_by = auth.uid() THEN RAISE EXCEPTION 'a different manager must approve this change' USING ERRCODE = '42501'; END IF;
  IF NOT p_approve AND (p_note IS NULL OR length(btrim(p_note)) < 5) THEN RAISE EXCEPTION 'say why it is rejected' USING ERRCODE = '22023'; END IF;
  IF p_approve THEN UPDATE creditor_bank_accounts SET status = 'superseded', decided_by = auth.uid(), decided_at = now() WHERE directory_id = b.directory_id AND status = 'approved'; END IF;
  UPDATE creditor_bank_accounts SET status = CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END, decided_by = auth.uid(), decided_at = now(), decision_note = left(nullif(btrim(coalesce(p_note,'')),''),1000) WHERE id = p_id;
END $$;

-- Full details, only for someone who is allowed to use the account, and every view is logged
CREATE OR REPLACE FUNCTION public.dv_creditor_bank_reveal(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_dir_org(); b creditor_bank_accounts;
BEGIN
  SELECT * INTO b FROM creditor_bank_accounts WHERE id = p_id AND organization_id = o;
  IF b.id IS NULL THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  INSERT INTO creditor_bank_access_log (organization_id, bank_account_id) VALUES (o, b.id);
  RETURN jsonb_build_object('sort_code', substr(b.sort_code,1,2) || '-' || substr(b.sort_code,3,2) || '-' || substr(b.sort_code,5,2), 'account_number', b.account_number);
END $$;

-- Tie a debt to a directory record (and optionally a collection agent)
CREATE OR REPLACE FUNCTION public.dv_debt_link_directory(p_debt uuid, p_dir uuid, p_agent uuid DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_dir_org(); x debt_creditors; d creditor_directory;
BEGIN
  SELECT * INTO x FROM debt_creditors WHERE id = p_debt FOR UPDATE;
  IF x.id IS NULL OR NOT dv_can_edit_case(x.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_dir IS NOT NULL THEN
    SELECT * INTO d FROM creditor_directory WHERE id = p_dir AND organization_id = o;
    IF d.id IS NULL THEN RAISE EXCEPTION 'that creditor is not in your directory' USING ERRCODE = '22023'; END IF;
  END IF;
  IF p_agent IS NOT NULL AND NOT EXISTS (SELECT 1 FROM creditor_directory WHERE id = p_agent AND organization_id = o) THEN RAISE EXCEPTION 'that collection agent is not in your directory' USING ERRCODE = '22023'; END IF;
  UPDATE debt_creditors SET directory_id = p_dir, collection_agent_id = p_agent, creditor_name = coalesce(d.name, creditor_name) WHERE id = p_debt;
END $$;

-- The debt has been sold on: record it, move the debt to the new holder, keep the old holder on record, and raise the follow-up work
CREATE OR REPLACE FUNCTION public.dv_debt_reassign(p_debt uuid, p_to_dir uuid, p_effective date, p_notified date DEFAULT NULL, p_new_ref text DEFAULT NULL, p_note text DEFAULT NULL) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_dir_org(); x debt_creditors; c debt_cases; nd creditor_directory; aid uuid; has_bank boolean;
BEGIN
  SELECT * INTO x FROM debt_creditors WHERE id = p_debt FOR UPDATE;
  IF x.id IS NULL THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT * INTO c FROM debt_cases WHERE id = x.case_id AND deleted_at IS NULL;
  IF c.id IS NULL OR c.organization_id <> o OR NOT dv_can_edit_case(c.id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT * INTO nd FROM creditor_directory WHERE id = p_to_dir AND organization_id = o;
  IF nd.id IS NULL THEN RAISE EXCEPTION 'choose the new holder from your creditor directory (add them first if they are new)' USING ERRCODE = '22023'; END IF;
  IF x.directory_id = p_to_dir THEN RAISE EXCEPTION 'the debt is already with that creditor' USING ERRCODE = '22023'; END IF;
  IF p_effective IS NULL OR p_effective > current_date THEN RAISE EXCEPTION 'the date of the sale cannot be in the future' USING ERRCODE = '22023'; END IF;
  IF p_effective < current_date - 3650 THEN RAISE EXCEPTION 'that date is too far back' USING ERRCODE = '22023'; END IF;
  INSERT INTO debt_assignments (organization_id, debt_id, case_id, from_directory_id, from_name, to_directory_id, to_name, from_reference, to_reference, effective_on, notified_on, balance_at_transfer, note)
  VALUES (o, x.id, x.case_id, x.directory_id, x.creditor_name, nd.id, nd.name, x.account_reference, coalesce(nullif(btrim(p_new_ref),''), x.account_reference), p_effective, p_notified, x.current_balance, left(nullif(btrim(coalesce(p_note,'')),''),1000))
  RETURNING id INTO aid;
  UPDATE debt_creditors SET original_creditor_name = coalesce(original_creditor_name, x.creditor_name), directory_id = nd.id, creditor_name = nd.name,
         account_reference = coalesce(nullif(btrim(p_new_ref),''), account_reference), collection_agent_id = NULL, status = CASE WHEN status = 'sold_on' THEN 'active' ELSE status END WHERE id = x.id;
  SELECT EXISTS (SELECT 1 FROM creditor_bank_accounts WHERE directory_id = nd.id AND status = 'approved') INTO has_bank;
  INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
  VALUES (c.id, o, left('Debt sold on to ' || nd.name || ': get proof of assignment, update the account reference and tell the client', 100), 'task', current_date + 3, 'open', coalesce(c.assigned_to, auth.uid()), 'auto', 'assign:' || aid || ':proof', auth.uid());
  IF NOT has_bank THEN
    INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
    VALUES (c.id, o, left('Add and verify ' || nd.name || '''s bank details before paying them', 100), 'task', current_date + 3, 'open', coalesce(c.assigned_to, auth.uid()), 'auto', 'assign:' || aid || ':bank', auth.uid());
  END IF;
  RETURN aid;
END $$;

CREATE OR REPLACE FUNCTION public.dv_debt_history(p_debt uuid) RETURNS TABLE (id uuid, from_name text, to_name text, from_reference text, to_reference text, effective_on date, notified_on date, balance_at_transfer numeric, note text, recorded_at timestamptz)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT a.id, a.from_name, a.to_name, a.from_reference, a.to_reference, a.effective_on, a.notified_on, a.balance_at_transfer, a.note, a.recorded_at
    FROM debt_assignments a WHERE a.debt_id = p_debt AND dv_can_read_case(a.case_id) ORDER BY a.effective_on DESC, a.recorded_at DESC
$$;

-- What a debt's holder looks like on the case: the directory record plus whether payable (approved bank details)
CREATE OR REPLACE FUNCTION public.dv_debt_holder_summary(p_case uuid) RETURNS TABLE (debt_id uuid, directory_id uuid, has_address boolean, has_contact boolean, bank_status text)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT x.id, x.directory_id,
         d.id IS NOT NULL AND d.address_line1 IS NOT NULL,
         d.id IS NOT NULL AND (d.email IS NOT NULL OR d.proposals_email IS NOT NULL OR d.phone IS NOT NULL OR EXISTS (SELECT 1 FROM creditor_contacts c WHERE c.directory_id = d.id AND c.active)),
         CASE WHEN d.id IS NULL THEN 'none'
              WHEN EXISTS (SELECT 1 FROM creditor_bank_accounts b WHERE b.directory_id = d.id AND b.status = 'approved') THEN 'approved'
              WHEN EXISTS (SELECT 1 FROM creditor_bank_accounts b WHERE b.directory_id = d.id AND b.status = 'pending') THEN 'pending' ELSE 'none' END
    FROM debt_creditors x LEFT JOIN creditor_directory d ON d.id = x.directory_id
   WHERE x.case_id = p_case AND dv_can_read_case(p_case)
$$;

REVOKE ALL ON FUNCTION public.dv_dir_org(), public.dv_creditor_dir_search(text), public.dv_creditor_dir_get(uuid), public.dv_creditor_dir_save(uuid,jsonb),
  public.dv_creditor_contact_save(uuid,uuid,text,text,text,text,text,text,boolean), public.dv_creditor_bank_request(uuid,text,text,text,text,text,boolean,text),
  public.dv_creditor_bank_decide(uuid,boolean,text), public.dv_creditor_bank_reveal(uuid), public.dv_debt_link_directory(uuid,uuid,uuid),
  public.dv_debt_reassign(uuid,uuid,date,date,text,text), public.dv_debt_history(uuid), public.dv_debt_holder_summary(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_creditor_dir_search(text), public.dv_creditor_dir_get(uuid), public.dv_creditor_dir_save(uuid,jsonb),
  public.dv_creditor_contact_save(uuid,uuid,text,text,text,text,text,text,boolean), public.dv_creditor_bank_request(uuid,text,text,text,text,text,boolean,text),
  public.dv_creditor_bank_decide(uuid,boolean,text), public.dv_creditor_bank_reveal(uuid), public.dv_debt_link_directory(uuid,uuid,uuid),
  public.dv_debt_reassign(uuid,uuid,date,date,text,text), public.dv_debt_history(uuid), public.dv_debt_holder_summary(uuid) TO authenticated;
