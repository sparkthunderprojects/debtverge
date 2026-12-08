-- Links DeskVerge customers to DebtVerge clients for firms that run both products.
-- Everything goes through the core layer: DeskVerge never reads DebtVerge tables, and DebtVerge never reads DeskVerge tables.
-- Case and client access rules stay in charge: someone who cannot open a client in DebtVerge only learns that a restricted record exists.
ALTER TABLE public.desk_tickets ADD COLUMN IF NOT EXISTS dv_complaint_id uuid;

-- does this firm run any debt product at all?
CREATE OR REPLACE FUNCTION public.core_debt_available(p_org uuid) RETURNS boolean
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
  SELECT EXISTS (SELECT 1 FROM core_apps a WHERE a.product_key IS NOT NULL AND dv_org_has_product(p_org, a.product_key));
$$;

-- a small, safe summary of a client for the person asking (or only "restricted" when they may not open it)
CREATE OR REPLACE FUNCTION public.core_client_brief(p_client uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE c core_clients; k debt_cases;
BEGIN
  SELECT * INTO c FROM core_clients WHERE id = p_client AND deleted_at IS NULL AND erased_at IS NULL;
  IF NOT FOUND OR c.organization_id IS DISTINCT FROM dv_my_org() THEN RETURN NULL; END IF;
  IF NOT core_client_can_read(p_client) THEN RETURN jsonb_build_object('restricted', true); END IF;
  SELECT x.* INTO k FROM debt_cases x WHERE x.client_id = p_client AND x.deleted_at IS NULL AND x.erased_at IS NULL AND dv_can_read_case(x.id)
   ORDER BY x.created_at DESC LIMIT 1;
  RETURN jsonb_build_object('client_id', c.id, 'display_name', c.display_name, 'reference', c.reference, 'stage', c.current_stage,
    'case_id', k.id, 'case_number', k.case_number, 'plan_type', k.plan_type::text);
END $$;

-- find the client a person belongs to by email or phone (phones compare on their last 10 digits, so 07... and +44 7... match)
CREATE OR REPLACE FUNCTION public.core_find_client(p_email text, p_phone text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE o uuid := dv_my_org(); em text := lower(btrim(coalesce(p_email, ''))); ph text := right(regexp_replace(coalesce(p_phone, ''), '\D', '', 'g'), 10); res jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'sign in required' USING ERRCODE = '28000'; END IF;
  IF o IS NULL OR NOT dv_mfa_ok(o) THEN RETURN jsonb_build_object('available', false, 'matches', '[]'::jsonb); END IF;
  IF NOT core_debt_available(o) THEN RETURN jsonb_build_object('available', false, 'matches', '[]'::jsonb); END IF;
  IF em NOT LIKE '%@%' THEN em := ''; END IF;
  IF length(ph) < 9 THEN ph := ''; END IF;
  IF em = '' AND ph = '' THEN RETURN jsonb_build_object('available', true, 'matches', '[]'::jsonb); END IF;
  SELECT coalesce(jsonb_agg(core_client_brief(m.client_id)) FILTER (WHERE core_client_brief(m.client_id) IS NOT NULL), '[]'::jsonb) INTO res
    FROM (SELECT DISTINCT c.client_id FROM debt_customer_profiles p JOIN debt_cases c ON c.id = p.case_id
           WHERE c.organization_id = o AND c.deleted_at IS NULL AND c.erased_at IS NULL AND p.deleted_at IS NULL AND c.client_id IS NOT NULL
             AND ((em <> '' AND lower(btrim(p.primary_email)) = em)
               OR (ph <> '' AND ph IN (right(regexp_replace(coalesce(p.mobile_phone, ''), '\D', '', 'g'), 10), right(regexp_replace(coalesce(p.landline_phone, ''), '\D', '', 'g'), 10), right(regexp_replace(coalesce(p.work_phone, ''), '\D', '', 'g'), 10))))
           LIMIT 3) m;
  RETURN jsonb_build_object('available', true, 'matches', res);
END $$;

-- DeskVerge: what is known about the client behind this ticket
CREATE OR REPLACE FUNCTION public.desk_ticket_client(p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); t desk_tickets; c desk_contacts; fnd jsonb; ref text;
BEGIN
  SELECT * INTO t FROM desk_tickets WHERE id = p_ticket AND organization_id = o;
  IF NOT FOUND THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
  IF NOT core_debt_available(o) THEN RETURN jsonb_build_object('available', false); END IF;
  SELECT * INTO c FROM desk_contacts WHERE id = t.contact_id;
  IF t.dv_complaint_id IS NOT NULL THEN SELECT reference INTO ref FROM complaints WHERE id = t.dv_complaint_id; END IF;
  IF c.client_id IS NOT NULL THEN
    RETURN jsonb_build_object('available', true, 'contact_id', c.id, 'linked', core_client_brief(c.client_id), 'complaint_ref', ref, 'complaint_logged', t.dv_complaint_id IS NOT NULL);
  END IF;
  fnd := core_find_client(c.email, c.phone);
  RETURN jsonb_build_object('available', true, 'contact_id', c.id, 'linked', NULL, 'suggestions', coalesce(fnd->'matches', '[]'::jsonb), 'complaint_logged', false);
END $$;

-- DeskVerge: confirm (or remove) the link between a customer and a client
CREATE OR REPLACE FUNCTION public.desk_contact_link(p_contact uuid, p_client uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit');
BEGIN
  IF NOT EXISTS (SELECT 1 FROM desk_contacts WHERE id = p_contact AND organization_id = o) THEN RAISE EXCEPTION 'customer not found' USING ERRCODE = 'P0002'; END IF;
  IF p_client IS NOT NULL THEN
    IF NOT core_client_can_read(p_client) OR NOT EXISTS (SELECT 1 FROM core_clients WHERE id = p_client AND organization_id = o) THEN
      RAISE EXCEPTION 'you cannot link to that client' USING ERRCODE = '42501';
    END IF;
  END IF;
  UPDATE desk_contacts SET client_id = p_client, updated_at = now() WHERE id = p_contact;
END $$;

-- DebtVerge side: the helpdesk tickets of a client (only for firms with DeskVerge, and only for people who may use it)
CREATE OR REPLACE FUNCTION public.core_client_helpdesk(p_client uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org(); sts jsonb;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'sign in required' USING ERRCODE = '28000'; END IF;
  IF o IS NULL OR NOT dv_mfa_ok(o) OR NOT dv_org_has_product(o, 'deskverge') OR NOT core_has_perm(o, 'DESKVERGE', 'view') OR NOT core_client_can_read(p_client)
     OR NOT EXISTS (SELECT 1 FROM core_clients WHERE id = p_client AND organization_id = o) THEN
    RETURN jsonb_build_object('available', false);
  END IF;
  sts := desk_statuses_for(o);
  RETURN jsonb_build_object('available', true,
    'total', (SELECT count(*) FROM desk_tickets t JOIN desk_contacts c ON c.id = t.contact_id WHERE t.organization_id = o AND c.client_id = p_client),
    'open', (SELECT count(*) FROM desk_tickets t JOIN desk_contacts c ON c.id = t.contact_id WHERE t.organization_id = o AND c.client_id = p_client AND desk_status_category(o, t.status_key) IS DISTINCT FROM 'solved'),
    'tickets', coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'number', r.number, 'subject', r.subject, 'status_key', r.status_key, 'complaint', r.complaint_level,
        'solved', desk_status_category(o, r.status_key) = 'solved', 'last_message_at', r.last_message_at) ORDER BY r.last_message_at DESC)
      FROM (SELECT t.* FROM desk_tickets t JOIN desk_contacts c ON c.id = t.contact_id WHERE t.organization_id = o AND c.client_id = p_client ORDER BY t.last_message_at DESC LIMIT 8) r), '[]'::jsonb));
END $$;

-- DeskVerge to DebtVerge: an agent logs a ticket as a formal complaint on the client's case.
-- DebtVerge's own process then runs (reference, acknowledgement to the client, deadlines), so this is always a person's decision.
CREATE OR REPLACE FUNCTION public.desk_complaint_to_debtverge(p_ticket uuid, p_summary text) RETURNS text
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); t desk_tickets; c desk_contacts; k uuid; cid uuid; ref text; sm text := btrim(coalesce(p_summary, '')); ch text;
BEGIN
  SELECT * INTO t FROM desk_tickets WHERE id = p_ticket AND organization_id = o FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
  IF t.dv_complaint_id IS NOT NULL THEN RAISE EXCEPTION 'this ticket has already been logged as a complaint' USING ERRCODE = '22023'; END IF;
  IF length(sm) < 10 OR length(sm) > 2000 THEN RAISE EXCEPTION 'describe the complaint in 10 to 2,000 characters' USING ERRCODE = '22023'; END IF;
  SELECT * INTO c FROM desk_contacts WHERE id = t.contact_id;
  IF c.client_id IS NULL THEN RAISE EXCEPTION 'link this customer to a DebtVerge client first' USING ERRCODE = '22023'; END IF;
  SELECT x.id INTO k FROM debt_cases x WHERE x.client_id = c.client_id AND x.deleted_at IS NULL AND x.erased_at IS NULL AND dv_can_edit_case(x.id) ORDER BY x.created_at DESC LIMIT 1;
  IF k IS NULL THEN RAISE EXCEPTION 'you do not have access to a case for this client' USING ERRCODE = '42501'; END IF;
  ch := CASE t.channel WHEN 'email' THEN 'email' WHEN 'phone' THEN 'phone' ELSE 'portal' END;
  cid := dv_log_complaint(k, c.name, sm, 'other', ch, coalesce(t.complaint_at::date, t.created_at::date), false, NULL);
  SELECT reference INTO ref FROM complaints WHERE id = cid;
  UPDATE desk_tickets SET dv_complaint_id = cid, updated_at = now() WHERE id = p_ticket;
  INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery, created_at)
  VALUES (o, p_ticket, 'system', desk_person(auth.uid()), 'Logged in DebtVerge as complaint ' || coalesce(ref, ''), 'saved', clock_timestamp());
  RETURN ref;
END $$;

REVOKE ALL ON FUNCTION public.core_debt_available(uuid), public.core_client_brief(uuid), public.core_find_client(text, text), public.desk_ticket_client(uuid),
  public.desk_contact_link(uuid, uuid), public.core_client_helpdesk(uuid), public.desk_complaint_to_debtverge(uuid, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.core_find_client(text, text), public.desk_ticket_client(uuid), public.desk_contact_link(uuid, uuid),
  public.core_client_helpdesk(uuid), public.desk_complaint_to_debtverge(uuid, text) TO authenticated;

-- DebtVerge asks by case (it knows the case, not the client)
CREATE OR REPLACE FUNCTION public.core_case_helpdesk(p_case uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE cl uuid;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'sign in required' USING ERRCODE = '28000'; END IF;
  IF NOT dv_can_read_case(p_case) THEN RETURN jsonb_build_object('available', false); END IF;
  SELECT client_id INTO cl FROM debt_cases WHERE id = p_case;
  IF cl IS NULL THEN RETURN jsonb_build_object('available', false); END IF;
  RETURN core_client_helpdesk(cl);
END $$;
REVOKE ALL ON FUNCTION public.core_case_helpdesk(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.core_case_helpdesk(uuid) TO authenticated;
