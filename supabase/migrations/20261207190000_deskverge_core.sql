/*
  DeskVerge phase 1: a customer service desk that works on its own (no case needed).

  - Product `deskverge`, app `deskverge`, permission module DESKVERGE (view / edit / manage).
  - Tickets, messages, contacts, teams, statuses, saved views and web forms. Everything belongs to a firm.
  - Closed to direct access like the rest of the app: every read and write goes through a function that checks
    sign-in, MFA, the firm's licence and the person's role. Rows are never deleted; every change is audited.
  - Saved replies reuse the existing dv_reply_* functions.
  - Not in this migration: sending email out, receiving email, the help centre, automation, service targets, reports, chat.
*/

-- ---------- product, app and permissions ----------
ALTER TABLE public.rbac_permissions DROP CONSTRAINT IF EXISTS rbac_permissions_module_check;
ALTER TABLE public.rbac_permissions ADD CONSTRAINT rbac_permissions_module_check CHECK (module = ANY (ARRAY['VAULT','PROJECTS','SIGN','AGENT','SOCIAL','MAIL','PAY','PULSE','REWARDS','TALENT','DEBTVERGE','DRAFTVERGE','IVAVERGE','LEADVERGE','STORMCALL','COMPLIANCE','KNOWLEDGE','QUALIFY','STORMVERGE','STORMTALK','STORMTASKS','STORMDRIVE','STORMWORD','DESKVERGE']::text[]));

INSERT INTO public.dv_products (key, name, description, is_active, display_order) VALUES
  ('deskverge', 'DeskVerge', 'Customer service desk: tickets, shared inbox, teams, saved replies and a web form', true, 80)
ON CONFLICT (key) DO NOTHING;

INSERT INTO public.core_apps (app_id, name, product_key, rbac_module, stage, display_order) VALUES
  ('deskverge', 'DeskVerge', 'deskverge', 'DESKVERGE', NULL, 80)
ON CONFLICT (app_id) DO NOTHING;

INSERT INTO public.rbac_permissions (module, action)
SELECT 'DESKVERGE', a FROM unnest(ARRAY['view','edit','manage']) AS a
 WHERE NOT EXISTS (SELECT 1 FROM public.rbac_permissions p WHERE p.module = 'DESKVERGE' AND p.action = a);

-- ---------- tables ----------
CREATE TABLE IF NOT EXISTS public.desk_counters (
  organization_id uuid PRIMARY KEY, last_no bigint NOT NULL DEFAULT 0);

CREATE TABLE IF NOT EXISTS public.desk_contacts (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 1 AND 120),
  email text CHECK (email IS NULL OR (length(email) <= 254 AND email ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$')),
  phone text CHECK (phone IS NULL OR length(phone) <= 40),
  company text CHECK (company IS NULL OR length(company) <= 120),
  notes text CHECK (notes IS NULL OR length(notes) <= 4000),
  client_id uuid,  -- optional link to a DMPVerge client, used when a firm runs both products
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE UNIQUE INDEX IF NOT EXISTS desk_contacts_email_uq ON public.desk_contacts (organization_id, lower(email)) WHERE email IS NOT NULL;
CREATE INDEX IF NOT EXISTS desk_contacts_name_idx ON public.desk_contacts (organization_id, lower(name));

CREATE TABLE IF NOT EXISTS public.desk_groups (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 40), is_active boolean NOT NULL DEFAULT true,
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organization_id, name));
CREATE TABLE IF NOT EXISTS public.desk_group_members (
  organization_id uuid NOT NULL, group_id uuid NOT NULL REFERENCES public.desk_groups(id), user_id uuid NOT NULL,
  is_active boolean NOT NULL DEFAULT true, updated_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (group_id, user_id));

CREATE TABLE IF NOT EXISTS public.desk_statuses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL,
  key text NOT NULL CHECK (key ~ '^[a-z][a-z0-9_]{1,30}$'), label text NOT NULL CHECK (length(btrim(label)) BETWEEN 2 AND 40),
  tone text NOT NULL DEFAULT 'slate' CHECK (tone IN ('slate','blue','amber','rose','emerald','violet')),
  category text NOT NULL CHECK (category IN ('open','waiting','solved')),
  sort_order int NOT NULL DEFAULT 0, is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), UNIQUE (organization_id, key));

CREATE TABLE IF NOT EXISTS public.desk_tickets (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL, number bigint NOT NULL,
  subject text NOT NULL CHECK (length(btrim(subject)) BETWEEN 1 AND 200),
  status_key text NOT NULL DEFAULT 'open' CHECK (status_key ~ '^[a-z][a-z0-9_]{1,30}$'),
  priority text NOT NULL DEFAULT 'normal' CHECK (priority IN ('low','normal','high','urgent')),
  channel text NOT NULL DEFAULT 'manual' CHECK (channel IN ('manual','phone','email','web_form','chat')),
  contact_id uuid NOT NULL REFERENCES public.desk_contacts(id),
  assignee_id uuid, group_id uuid REFERENCES public.desk_groups(id),
  tags text[] NOT NULL DEFAULT '{}' CHECK (cardinality(tags) <= 10),
  first_response_at timestamptz, solved_at timestamptz,
  last_message_at timestamptz NOT NULL DEFAULT now(), created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organization_id, number));
CREATE INDEX IF NOT EXISTS desk_tickets_status_idx ON public.desk_tickets (organization_id, status_key, last_message_at DESC);
CREATE INDEX IF NOT EXISTS desk_tickets_assignee_idx ON public.desk_tickets (organization_id, assignee_id, last_message_at DESC);
CREATE INDEX IF NOT EXISTS desk_tickets_contact_idx ON public.desk_tickets (contact_id);

CREATE TABLE IF NOT EXISTS public.desk_messages (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL, ticket_id uuid NOT NULL REFERENCES public.desk_tickets(id),
  kind text NOT NULL CHECK (kind IN ('customer','agent','note','system')),
  author_id uuid, author_name text NOT NULL DEFAULT '' CHECK (length(author_name) <= 120),
  body text NOT NULL CHECK (length(btrim(body)) BETWEEN 1 AND 20000),
  delivery text NOT NULL DEFAULT 'saved' CHECK (delivery IN ('saved','queued','sent','failed','received')),
  created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS desk_messages_ticket_idx ON public.desk_messages (ticket_id, created_at);

CREATE TABLE IF NOT EXISTS public.desk_views (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL, owner_id uuid,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 40), filter jsonb NOT NULL DEFAULT '{}',
  sort_order int NOT NULL DEFAULT 0, is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.desk_forms (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 60),
  public_key text NOT NULL UNIQUE DEFAULT replace(gen_random_uuid()::text, '-', ''),
  group_id uuid REFERENCES public.desk_groups(id), priority text NOT NULL DEFAULT 'normal' CHECK (priority IN ('low','normal','high','urgent')),
  success_message text NOT NULL DEFAULT 'Thank you. We have your message and will reply by email.' CHECK (length(success_message) <= 400),
  is_active boolean NOT NULL DEFAULT true, created_by uuid,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());

DO $t$ DECLARE tbl text; BEGIN
  FOREACH tbl IN ARRAY ARRAY['desk_counters','desk_contacts','desk_groups','desk_group_members','desk_statuses','desk_tickets','desk_messages','desk_views','desk_forms'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', tbl);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', tbl);
    EXECUTE format('DROP POLICY IF EXISTS deny_all_clients ON public.%I', tbl);
    EXECUTE format('CREATE POLICY deny_all_clients ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false)', tbl);
    EXECUTE format('DROP TRIGGER IF EXISTS trg_no_delete ON public.%I', tbl);
    EXECUTE format('CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete()', tbl);
    EXECUTE format('DROP TRIGGER IF EXISTS trg_audit_row ON public.%I', tbl);
    EXECUTE format('CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row()', tbl);
  END LOOP;
END $t$;

-- ---------- helpers (not callable from the browser) ----------
-- the signed-in person's firm, after checking sign-in, MFA, licence and role
CREATE OR REPLACE FUNCTION public.desk_gate(p_action text DEFAULT 'view') RETURNS uuid
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org();
BEGIN
  IF o IS NULL OR auth.uid() IS NULL OR NOT dv_is_org_member(o) OR NOT dv_mfa_ok(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF NOT dv_org_has_product(o, 'deskverge') THEN RAISE EXCEPTION 'your firm is not licensed for DeskVerge' USING ERRCODE = '42501'; END IF;
  IF NOT core_has_perm(o, 'DESKVERGE', p_action) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN o;
END $$;

CREATE OR REPLACE FUNCTION public.desk_person(p uuid) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT coalesce(nullif(btrim(full_name), ''), email) FROM profiles WHERE id = p;
$$;

CREATE OR REPLACE FUNCTION public.desk_next_no(p_org uuid) RETURNS bigint
LANGUAGE sql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  INSERT INTO desk_counters (organization_id, last_no) VALUES (p_org, 1)
  ON CONFLICT (organization_id) DO UPDATE SET last_no = desk_counters.last_no + 1 RETURNING last_no;
$$;

-- the statuses in force: the firm's own list, or the built-in one until it sets its own
CREATE OR REPLACE FUNCTION public.desk_statuses_for(p_org uuid) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT CASE WHEN EXISTS (SELECT 1 FROM desk_statuses WHERE organization_id = p_org)
    THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('key', s.key, 'label', s.label, 'tone', s.tone, 'category', s.category, 'is_active', s.is_active) ORDER BY s.sort_order, s.label), '[]'::jsonb)
            FROM desk_statuses s WHERE s.organization_id = p_org)
    ELSE jsonb_build_array(
      jsonb_build_object('key','open','label','Open','tone','blue','category','open','is_active',true),
      jsonb_build_object('key','pending','label','Waiting on customer','tone','amber','category','waiting','is_active',true),
      jsonb_build_object('key','on_hold','label','On hold','tone','violet','category','waiting','is_active',true),
      jsonb_build_object('key','solved','label','Solved','tone','emerald','category','solved','is_active',true),
      jsonb_build_object('key','closed','label','Closed','tone','slate','category','solved','is_active',true)) END;
$$;

CREATE OR REPLACE FUNCTION public.desk_status_category(p_org uuid, p_key text) RETURNS text
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT s->>'category' FROM jsonb_array_elements(desk_statuses_for(p_org)) s WHERE s->>'key' = p_key AND (s->>'is_active')::boolean LIMIT 1;
$$;

-- find the contact for an email address, or add one; with no address a new contact is added
CREATE OR REPLACE FUNCTION public.desk_contact_upsert(p_org uuid, p_name text, p_email text, p_phone text, p_by uuid) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE cid uuid; em text := nullif(lower(btrim(coalesce(p_email, ''))), ''); nm text := btrim(coalesce(p_name, ''));
BEGIN
  IF em IS NOT NULL THEN
    SELECT id INTO cid FROM desk_contacts WHERE organization_id = p_org AND lower(email) = em;
    IF FOUND THEN RETURN cid; END IF;
  END IF;
  IF nm = '' THEN nm := coalesce(em, 'Unknown'); END IF;
  INSERT INTO desk_contacts (organization_id, name, email, phone, created_by)
  VALUES (p_org, left(nm, 120), em, nullif(left(btrim(coalesce(p_phone, '')), 40), ''), p_by) RETURNING id INTO cid;
  RETURN cid;
END $$;

REVOKE ALL ON FUNCTION public.desk_gate(text), public.desk_person(uuid), public.desk_next_no(uuid), public.desk_statuses_for(uuid),
  public.desk_status_category(uuid, text), public.desk_contact_upsert(uuid, text, text, text, uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.desk_gate(text), public.desk_person(uuid), public.desk_next_no(uuid), public.desk_statuses_for(uuid),
  public.desk_status_category(uuid, text), public.desk_contact_upsert(uuid, text, text, text, uuid) TO service_role;

-- ---------- tickets ----------
CREATE OR REPLACE FUNCTION public.desk_ticket_list(p_filter jsonb DEFAULT '{}'::jsonb, p_limit int DEFAULT 50, p_offset int DEFAULT 0) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); me uuid := auth.uid();
  scope text := coalesce(p_filter->>'scope', 'all'); cat text := nullif(p_filter->>'category', ''); stk text := nullif(p_filter->>'status', '');
  pri text := nullif(p_filter->>'priority', ''); grp uuid := nullif(p_filter->>'group_id', '')::uuid; asg uuid := nullif(p_filter->>'assignee_id', '')::uuid;
  tg text := nullif(p_filter->>'tag', ''); ctc uuid := nullif(p_filter->>'contact_id', '')::uuid; q text := nullif(btrim(coalesce(p_filter->>'q', '')), '');
  pat text; lim int := least(greatest(coalesce(p_limit, 50), 1), 100); off int := greatest(coalesce(p_offset, 0), 0);
  sts jsonb := desk_statuses_for(o); res jsonb;
BEGIN
  IF q IS NOT NULL THEN pat := '%' || replace(replace(replace(left(q, 100), '\', '\\'), '%', '\%'), '_', '\_') || '%'; END IF;
  WITH cat_keys AS (SELECT s->>'key' AS k FROM jsonb_array_elements(sts) s WHERE cat IS NULL OR s->>'category' = cat),
  f AS (
    SELECT t.* FROM desk_tickets t
     WHERE t.organization_id = o
       AND (cat IS NULL OR t.status_key IN (SELECT k FROM cat_keys)) AND (stk IS NULL OR t.status_key = stk)
       AND (pri IS NULL OR t.priority = pri) AND (grp IS NULL OR t.group_id = grp) AND (asg IS NULL OR t.assignee_id = asg)
       AND (ctc IS NULL OR t.contact_id = ctc) AND (tg IS NULL OR tg = ANY (t.tags))
       AND (scope <> 'mine' OR t.assignee_id = me) AND (scope <> 'unassigned' OR t.assignee_id IS NULL)
       AND (q IS NULL OR t.subject ILIKE pat ESCAPE '\' OR t.number::text = ltrim(q, '#')
            OR EXISTS (SELECT 1 FROM desk_contacts c WHERE c.id = t.contact_id AND (c.name ILIKE pat ESCAPE '\' OR c.email ILIKE pat ESCAPE '\'))
            OR EXISTS (SELECT 1 FROM desk_messages m WHERE m.ticket_id = t.id AND m.kind <> 'system' AND m.body ILIKE pat ESCAPE '\'))
  ), page AS (SELECT f.*, count(*) OVER () AS total FROM f ORDER BY f.last_message_at DESC, f.number DESC LIMIT lim OFFSET off)
  SELECT jsonb_build_object('total', coalesce(max(p.total), 0), 'rows', coalesce(jsonb_agg(jsonb_build_object(
      'id', p.id, 'number', p.number, 'subject', p.subject, 'status_key', p.status_key, 'priority', p.priority, 'channel', p.channel, 'tags', p.tags,
      'assignee_id', p.assignee_id, 'assignee', desk_person(p.assignee_id), 'group_id', p.group_id, 'group', g.name,
      'contact', jsonb_build_object('id', c.id, 'name', c.name, 'email', c.email),
      'preview', (SELECT left(m.body, 140) FROM desk_messages m WHERE m.ticket_id = p.id AND m.kind <> 'system' ORDER BY m.created_at DESC LIMIT 1),
      'last_message_at', p.last_message_at, 'created_at', p.created_at) ORDER BY p.last_message_at DESC, p.number DESC), '[]'::jsonb))
    INTO res
    FROM page p JOIN desk_contacts c ON c.id = p.contact_id LEFT JOIN desk_groups g ON g.id = p.group_id;
  RETURN res || jsonb_build_object('statuses', sts);
END $$;

-- counts for the sidebar
CREATE OR REPLACE FUNCTION public.desk_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); me uuid := auth.uid(); sts jsonb := desk_statuses_for(o);
BEGIN
  RETURN jsonb_build_object(
    'statuses', sts,
    'mine', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND t.assignee_id = me AND desk_status_category(o, t.status_key) IS DISTINCT FROM 'solved'),
    'unassigned', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND t.assignee_id IS NULL AND desk_status_category(o, t.status_key) IS DISTINCT FROM 'solved'),
    'open', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND desk_status_category(o, t.status_key) = 'open'),
    'waiting', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND desk_status_category(o, t.status_key) = 'waiting'),
    'solved', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND desk_status_category(o, t.status_key) = 'solved'),
    'can_edit', core_has_perm(o, 'DESKVERGE', 'edit'), 'can_manage', core_has_perm(o, 'DESKVERGE', 'manage'), 'me', me);
END $$;

CREATE OR REPLACE FUNCTION public.desk_ticket_get(p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); t desk_tickets; c desk_contacts;
BEGIN
  SELECT * INTO t FROM desk_tickets WHERE id = p_ticket AND organization_id = o;
  IF NOT FOUND THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
  SELECT * INTO c FROM desk_contacts WHERE id = t.contact_id;
  RETURN jsonb_build_object(
    'ticket', jsonb_build_object('id', t.id, 'number', t.number, 'subject', t.subject, 'status_key', t.status_key, 'priority', t.priority, 'channel', t.channel,
      'tags', t.tags, 'assignee_id', t.assignee_id, 'assignee', desk_person(t.assignee_id), 'group_id', t.group_id,
      'first_response_at', t.first_response_at, 'solved_at', t.solved_at, 'created_at', t.created_at, 'updated_at', t.updated_at),
    'contact', jsonb_build_object('id', c.id, 'name', c.name, 'email', c.email, 'phone', c.phone, 'company', c.company,
      'other_tickets', (SELECT count(*) FROM desk_tickets x WHERE x.contact_id = c.id AND x.id <> t.id)),
    'messages', coalesce((SELECT jsonb_agg(jsonb_build_object('id', m.id, 'kind', m.kind, 'author_name', m.author_name, 'body', m.body, 'delivery', m.delivery, 'created_at', m.created_at) ORDER BY m.created_at, m.id)
                            FROM desk_messages m WHERE m.ticket_id = t.id), '[]'::jsonb),
    'statuses', desk_statuses_for(o),
    'can_edit', core_has_perm(o, 'DESKVERGE', 'edit'));
END $$;

CREATE OR REPLACE FUNCTION public.desk_ticket_create(p_subject text, p_body text, p_name text, p_email text DEFAULT NULL, p_phone text DEFAULT NULL,
  p_priority text DEFAULT 'normal', p_group uuid DEFAULT NULL, p_assignee uuid DEFAULT NULL, p_channel text DEFAULT 'manual') RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); cid uuid; tid uuid; n bigint; subj text := btrim(coalesce(p_subject, '')); bd text := btrim(coalesce(p_body, ''));
BEGIN
  IF length(subj) < 1 OR length(subj) > 200 THEN RAISE EXCEPTION 'give the ticket a subject (up to 200 characters)' USING ERRCODE = '22023'; END IF;
  IF length(bd) < 1 OR length(bd) > 20000 THEN RAISE EXCEPTION 'describe the request (up to 20,000 characters)' USING ERRCODE = '22023'; END IF;
  IF btrim(coalesce(p_name, '')) = '' AND btrim(coalesce(p_email, '')) = '' THEN RAISE EXCEPTION 'enter the customer''s name or email' USING ERRCODE = '22023'; END IF;
  IF p_email IS NOT NULL AND btrim(p_email) <> '' AND btrim(p_email) !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN RAISE EXCEPTION 'that email address is not valid' USING ERRCODE = '22023'; END IF;
  IF p_priority NOT IN ('low','normal','high','urgent') THEN RAISE EXCEPTION 'unknown priority' USING ERRCODE = '22023'; END IF;
  IF p_channel NOT IN ('manual','phone','email','web_form','chat') THEN RAISE EXCEPTION 'unknown channel' USING ERRCODE = '22023'; END IF;
  IF p_group IS NOT NULL AND NOT EXISTS (SELECT 1 FROM desk_groups WHERE id = p_group AND organization_id = o AND is_active) THEN RAISE EXCEPTION 'unknown team' USING ERRCODE = '22023'; END IF;
  IF p_assignee IS NOT NULL AND NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = o AND user_id = p_assignee) THEN RAISE EXCEPTION 'that person is not in your firm' USING ERRCODE = '22023'; END IF;
  cid := desk_contact_upsert(o, p_name, p_email, p_phone, auth.uid());
  n := desk_next_no(o);
  INSERT INTO desk_tickets (organization_id, number, subject, priority, channel, contact_id, assignee_id, group_id, created_by)
  VALUES (o, n, subj, p_priority, p_channel, cid, p_assignee, p_group, auth.uid()) RETURNING id INTO tid;
  INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery)
  VALUES (o, tid, 'customer', (SELECT name FROM desk_contacts WHERE id = cid), bd, 'received');
  RETURN jsonb_build_object('id', tid, 'number', n);
END $$;

CREATE OR REPLACE FUNCTION public.desk_ticket_reply(p_ticket uuid, p_body text, p_kind text DEFAULT 'reply', p_status text DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); t desk_tickets; bd text := btrim(coalesce(p_body, '')); cat text; k text;
BEGIN
  IF p_kind NOT IN ('reply','note') THEN RAISE EXCEPTION 'unknown message type' USING ERRCODE = '22023'; END IF;
  IF length(bd) < 1 OR length(bd) > 20000 THEN RAISE EXCEPTION 'write a message (up to 20,000 characters)' USING ERRCODE = '22023'; END IF;
  SELECT * INTO t FROM desk_tickets WHERE id = p_ticket AND organization_id = o FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
  k := p_kind;
  INSERT INTO desk_messages (organization_id, ticket_id, kind, author_id, author_name, body, delivery)
  VALUES (o, p_ticket, CASE WHEN k = 'note' THEN 'note' ELSE 'agent' END, auth.uid(), coalesce(desk_person(auth.uid()), 'Agent'), bd, 'saved');
  UPDATE desk_tickets SET last_message_at = now(), updated_at = now(),
    first_response_at = CASE WHEN k = 'reply' AND first_response_at IS NULL THEN now() ELSE first_response_at END,
    assignee_id = coalesce(assignee_id, CASE WHEN k = 'reply' THEN auth.uid() END)
   WHERE id = p_ticket;
  IF p_status IS NOT NULL AND p_status <> t.status_key THEN
    cat := desk_status_category(o, p_status);
    IF cat IS NULL THEN RAISE EXCEPTION 'unknown status' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET status_key = p_status, solved_at = CASE WHEN cat = 'solved' THEN now() ELSE NULL END WHERE id = p_ticket;
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_id, author_name, body, delivery)
    VALUES (o, p_ticket, 'system', auth.uid(), coalesce(desk_person(auth.uid()), 'Agent'), 'Status changed to ' || p_status, 'saved');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.desk_ticket_update(p_ticket uuid, p_patch jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); t desk_tickets; cat text; v text; tg text[]; changes text[] := '{}'; who text := coalesce(desk_person(auth.uid()), 'Agent');
BEGIN
  SELECT * INTO t FROM desk_tickets WHERE id = p_ticket AND organization_id = o FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
  IF p_patch ? 'subject' THEN
    v := btrim(coalesce(p_patch->>'subject', ''));
    IF length(v) < 1 OR length(v) > 200 THEN RAISE EXCEPTION 'subject must be 1 to 200 characters' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET subject = v WHERE id = p_ticket;
  END IF;
  IF p_patch ? 'status_key' AND p_patch->>'status_key' IS DISTINCT FROM t.status_key THEN
    v := p_patch->>'status_key'; cat := desk_status_category(o, v);
    IF cat IS NULL THEN RAISE EXCEPTION 'unknown status' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET status_key = v, solved_at = CASE WHEN cat = 'solved' THEN now() ELSE NULL END WHERE id = p_ticket;
    changes := changes || ('status to ' || v);
  END IF;
  IF p_patch ? 'priority' AND p_patch->>'priority' IS DISTINCT FROM t.priority THEN
    v := p_patch->>'priority';
    IF v NOT IN ('low','normal','high','urgent') THEN RAISE EXCEPTION 'unknown priority' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET priority = v WHERE id = p_ticket;
    changes := changes || ('priority to ' || v);
  END IF;
  IF p_patch ? 'assignee_id' AND nullif(p_patch->>'assignee_id', '')::uuid IS DISTINCT FROM t.assignee_id THEN
    IF nullif(p_patch->>'assignee_id', '') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = o AND user_id = (p_patch->>'assignee_id')::uuid) THEN
      RAISE EXCEPTION 'that person is not in your firm' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET assignee_id = nullif(p_patch->>'assignee_id', '')::uuid WHERE id = p_ticket;
    changes := changes || ('assignee to ' || coalesce(desk_person(nullif(p_patch->>'assignee_id', '')::uuid), 'nobody'));
  END IF;
  IF p_patch ? 'group_id' AND nullif(p_patch->>'group_id', '')::uuid IS DISTINCT FROM t.group_id THEN
    IF nullif(p_patch->>'group_id', '') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM desk_groups WHERE id = (p_patch->>'group_id')::uuid AND organization_id = o AND is_active) THEN
      RAISE EXCEPTION 'unknown team' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET group_id = nullif(p_patch->>'group_id', '')::uuid WHERE id = p_ticket;
    changes := changes || ('team to ' || coalesce((SELECT name FROM desk_groups WHERE id = nullif(p_patch->>'group_id', '')::uuid), 'none'));
  END IF;
  IF p_patch ? 'tags' THEN
    SELECT coalesce(array_agg(DISTINCT lower(btrim(x))), '{}') INTO tg FROM jsonb_array_elements_text(coalesce(p_patch->'tags', '[]'::jsonb)) x WHERE btrim(x) <> '';
    IF cardinality(tg) > 10 THEN RAISE EXCEPTION 'at most 10 tags' USING ERRCODE = '22023'; END IF;
    IF EXISTS (SELECT 1 FROM unnest(tg) a WHERE length(a) > 30) THEN RAISE EXCEPTION 'tags can be up to 30 characters' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET tags = tg WHERE id = p_ticket;
  END IF;
  UPDATE desk_tickets SET updated_at = now() WHERE id = p_ticket;
  IF cardinality(changes) > 0 THEN
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_id, author_name, body, delivery)
    VALUES (o, p_ticket, 'system', auth.uid(), who, who || ' changed ' || array_to_string(changes, ', '), 'saved');
  END IF;
END $$;

-- ---------- contacts ----------
CREATE OR REPLACE FUNCTION public.desk_contact_list(p_q text DEFAULT NULL, p_limit int DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); q text := nullif(btrim(coalesce(p_q, '')), ''); pat text;
BEGIN
  IF q IS NOT NULL THEN pat := '%' || replace(replace(replace(left(q, 100), '\', '\\'), '%', '\%'), '_', '\_') || '%'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'email', c.email, 'phone', c.phone, 'company', c.company,
            'tickets', (SELECT count(*) FROM desk_tickets t WHERE t.contact_id = c.id)) ORDER BY lower(c.name))
     FROM (SELECT * FROM desk_contacts WHERE organization_id = o AND (q IS NULL OR name ILIKE pat ESCAPE '\' OR email ILIKE pat ESCAPE '\' OR company ILIKE pat ESCAPE '\')
           ORDER BY lower(name) LIMIT least(greatest(coalesce(p_limit, 50), 1), 100)) c), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_contact_save(p_id uuid, p_name text, p_email text, p_phone text, p_company text, p_notes text) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); em text := nullif(lower(btrim(coalesce(p_email, ''))), ''); cid uuid;
BEGIN
  IF length(btrim(coalesce(p_name, ''))) < 1 THEN RAISE EXCEPTION 'enter a name' USING ERRCODE = '22023'; END IF;
  IF em IS NOT NULL AND em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN RAISE EXCEPTION 'that email address is not valid' USING ERRCODE = '22023'; END IF;
  IF p_id IS NULL THEN
    INSERT INTO desk_contacts (organization_id, name, email, phone, company, notes, created_by)
    VALUES (o, btrim(p_name), em, nullif(btrim(coalesce(p_phone, '')), ''), nullif(btrim(coalesce(p_company, '')), ''), nullif(btrim(coalesce(p_notes, '')), ''), auth.uid()) RETURNING id INTO cid;
  ELSE
    UPDATE desk_contacts SET name = btrim(p_name), email = em, phone = nullif(btrim(coalesce(p_phone, '')), ''), company = nullif(btrim(coalesce(p_company, '')), ''),
           notes = nullif(btrim(coalesce(p_notes, '')), ''), updated_at = now()
     WHERE id = p_id AND organization_id = o RETURNING id INTO cid;
    IF cid IS NULL THEN RAISE EXCEPTION 'contact not found' USING ERRCODE = 'P0002'; END IF;
  END IF;
  RETURN cid;
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'a contact with that email already exists' USING ERRCODE = '23505';
END $$;

-- ---------- teams, statuses, views, forms ----------
CREATE OR REPLACE FUNCTION public.desk_groups_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view');
BEGIN
  RETURN jsonb_build_object(
    'groups', coalesce((SELECT jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'is_active', g.is_active,
        'members', coalesce((SELECT jsonb_agg(jsonb_build_object('user_id', m.user_id, 'name', desk_person(m.user_id))) FROM desk_group_members m WHERE m.group_id = g.id AND m.is_active), '[]'::jsonb)) ORDER BY lower(g.name))
      FROM desk_groups g WHERE g.organization_id = o), '[]'::jsonb),
    'people', coalesce((SELECT jsonb_agg(jsonb_build_object('user_id', ou.user_id, 'name', desk_person(ou.user_id)) ORDER BY lower(desk_person(ou.user_id)))
      FROM organization_users ou WHERE ou.organization_id = o), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.desk_group_save(p_id uuid, p_name text, p_members uuid[], p_active boolean DEFAULT true) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage'); gid uuid; u uuid;
BEGIN
  IF length(btrim(coalesce(p_name, ''))) < 2 OR length(btrim(p_name)) > 40 THEN RAISE EXCEPTION 'team name must be 2 to 40 characters' USING ERRCODE = '22023'; END IF;
  IF p_id IS NULL THEN
    INSERT INTO desk_groups (organization_id, name, is_active, created_by) VALUES (o, btrim(p_name), coalesce(p_active, true), auth.uid()) RETURNING id INTO gid;
  ELSE
    UPDATE desk_groups SET name = btrim(p_name), is_active = coalesce(p_active, true), updated_at = now() WHERE id = p_id AND organization_id = o RETURNING id INTO gid;
    IF gid IS NULL THEN RAISE EXCEPTION 'team not found' USING ERRCODE = 'P0002'; END IF;
  END IF;
  UPDATE desk_group_members SET is_active = false, updated_at = now() WHERE group_id = gid AND NOT (user_id = ANY (coalesce(p_members, '{}')));
  FOREACH u IN ARRAY coalesce(p_members, '{}') LOOP
    IF NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = o AND user_id = u) THEN RAISE EXCEPTION 'that person is not in your firm' USING ERRCODE = '22023'; END IF;
    INSERT INTO desk_group_members (organization_id, group_id, user_id, is_active) VALUES (o, gid, u, true)
    ON CONFLICT (group_id, user_id) DO UPDATE SET is_active = true, updated_at = now();
  END LOOP;
  RETURN gid;
EXCEPTION WHEN unique_violation THEN RAISE EXCEPTION 'a team with that name already exists' USING ERRCODE = '23505';
END $$;

CREATE OR REPLACE FUNCTION public.desk_statuses_save(p_list jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage'); s jsonb; i int := 0; cats text[] := '{}';
BEGIN
  IF jsonb_typeof(p_list) <> 'array' OR jsonb_array_length(p_list) NOT BETWEEN 3 AND 20 THEN RAISE EXCEPTION 'give between 3 and 20 statuses' USING ERRCODE = '22023'; END IF;
  FOR s IN SELECT * FROM jsonb_array_elements(p_list) LOOP
    IF coalesce((s->>'is_active')::boolean, true) THEN cats := cats || (s->>'category'); END IF;
  END LOOP;
  IF NOT ('open' = ANY (cats) AND 'waiting' = ANY (cats) AND 'solved' = ANY (cats)) THEN RAISE EXCEPTION 'keep at least one active status in each of open, waiting and solved' USING ERRCODE = '22023'; END IF;
  FOR s IN SELECT * FROM jsonb_array_elements(p_list) LOOP
    i := i + 1;
    INSERT INTO desk_statuses (organization_id, key, label, tone, category, sort_order, is_active)
    VALUES (o, s->>'key', btrim(s->>'label'), coalesce(s->>'tone', 'slate'), s->>'category', i, coalesce((s->>'is_active')::boolean, true))
    ON CONFLICT (organization_id, key) DO UPDATE SET label = EXCLUDED.label, tone = EXCLUDED.tone, category = EXCLUDED.category, sort_order = EXCLUDED.sort_order, is_active = EXCLUDED.is_active, updated_at = now();
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.desk_views_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); mgr boolean := core_has_perm(o, 'DESKVERGE', 'manage');
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', v.id, 'name', v.name, 'filter', v.filter, 'shared', v.owner_id IS NULL,
      'can_edit', coalesce(v.owner_id = auth.uid(), false) OR (v.owner_id IS NULL AND mgr)) ORDER BY (v.owner_id IS NULL) DESC, v.sort_order, lower(v.name))
    FROM desk_views v WHERE v.organization_id = o AND v.is_active AND (v.owner_id IS NULL OR v.owner_id = auth.uid())), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_view_save(p_id uuid, p_name text, p_filter jsonb, p_shared boolean DEFAULT false, p_active boolean DEFAULT true) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate(CASE WHEN coalesce(p_shared, false) THEN 'manage' ELSE 'view' END); vid uuid;
BEGIN
  IF length(btrim(coalesce(p_name, ''))) < 2 OR length(btrim(p_name)) > 40 THEN RAISE EXCEPTION 'name must be 2 to 40 characters' USING ERRCODE = '22023'; END IF;
  IF jsonb_typeof(coalesce(p_filter, '{}'::jsonb)) <> 'object' OR length(coalesce(p_filter, '{}'::jsonb)::text) > 2000 THEN RAISE EXCEPTION 'invalid filter' USING ERRCODE = '22023'; END IF;
  IF p_id IS NULL THEN
    INSERT INTO desk_views (organization_id, owner_id, name, filter) VALUES (o, CASE WHEN p_shared THEN NULL ELSE auth.uid() END, btrim(p_name), coalesce(p_filter, '{}')) RETURNING id INTO vid;
  ELSE
    UPDATE desk_views SET name = btrim(p_name), filter = coalesce(p_filter, '{}'), is_active = coalesce(p_active, true), updated_at = now()
     WHERE id = p_id AND organization_id = o AND (owner_id = auth.uid() OR (owner_id IS NULL AND core_has_perm(o, 'DESKVERGE', 'manage'))) RETURNING id INTO vid;
    IF vid IS NULL THEN RAISE EXCEPTION 'view not found' USING ERRCODE = 'P0002'; END IF;
  END IF;
  RETURN vid;
END $$;

CREATE OR REPLACE FUNCTION public.desk_forms_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage');
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', f.id, 'name', f.name, 'public_key', f.public_key, 'group_id', f.group_id, 'priority', f.priority,
      'success_message', f.success_message, 'is_active', f.is_active) ORDER BY lower(f.name)) FROM desk_forms f WHERE f.organization_id = o), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_form_save(p_id uuid, p_name text, p_group uuid, p_priority text, p_success text, p_active boolean DEFAULT true) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage'); fid uuid;
BEGIN
  IF length(btrim(coalesce(p_name, ''))) < 2 OR length(btrim(p_name)) > 60 THEN RAISE EXCEPTION 'name must be 2 to 60 characters' USING ERRCODE = '22023'; END IF;
  IF p_priority NOT IN ('low','normal','high','urgent') THEN RAISE EXCEPTION 'unknown priority' USING ERRCODE = '22023'; END IF;
  IF p_group IS NOT NULL AND NOT EXISTS (SELECT 1 FROM desk_groups WHERE id = p_group AND organization_id = o AND is_active) THEN RAISE EXCEPTION 'unknown team' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_success, '')) > 400 THEN RAISE EXCEPTION 'the thank-you message is too long' USING ERRCODE = '22023'; END IF;
  IF p_id IS NULL THEN
    INSERT INTO desk_forms (organization_id, name, group_id, priority, success_message, is_active, created_by)
    VALUES (o, btrim(p_name), p_group, p_priority, coalesce(nullif(btrim(p_success), ''), 'Thank you. We have your message and will reply by email.'), coalesce(p_active, true), auth.uid()) RETURNING id INTO fid;
  ELSE
    UPDATE desk_forms SET name = btrim(p_name), group_id = p_group, priority = p_priority,
           success_message = coalesce(nullif(btrim(p_success), ''), success_message), is_active = coalesce(p_active, true), updated_at = now()
     WHERE id = p_id AND organization_id = o RETURNING id INTO fid;
    IF fid IS NULL THEN RAISE EXCEPTION 'form not found' USING ERRCODE = 'P0002'; END IF;
  END IF;
  RETURN fid;
END $$;

-- used only by the desk-intake function: the public form's details
CREATE OR REPLACE FUNCTION public.desk_form_public(p_key text) RETURNS jsonb
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT jsonb_build_object('name', f.name, 'firm', org.name, 'success_message', f.success_message)
    FROM desk_forms f JOIN organizations org ON org.id = f.organization_id
   WHERE f.public_key = p_key AND f.is_active AND dv_org_has_product(f.organization_id, 'deskverge');
$$;

-- used only by the desk-intake function: a request from a public form becomes a ticket
CREATE OR REPLACE FUNCTION public.desk_intake(p_key text, p_name text, p_email text, p_subject text, p_body text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE f desk_forms; cid uuid; tid uuid; n bigint; em text := lower(btrim(coalesce(p_email, ''))); subj text := btrim(coalesce(p_subject, '')); bd text := btrim(coalesce(p_body, ''));
BEGIN
  SELECT * INTO f FROM desk_forms WHERE public_key = p_key AND is_active;
  IF NOT FOUND OR NOT dv_org_has_product(f.organization_id, 'deskverge') THEN RAISE EXCEPTION 'form not found' USING ERRCODE = 'P0002'; END IF;
  IF length(btrim(coalesce(p_name, ''))) < 1 OR length(p_name) > 120 THEN RAISE EXCEPTION 'enter your name' USING ERRCODE = '22023'; END IF;
  IF em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' OR length(em) > 254 THEN RAISE EXCEPTION 'enter a valid email address' USING ERRCODE = '22023'; END IF;
  IF length(subj) < 1 OR length(subj) > 200 THEN RAISE EXCEPTION 'enter a subject' USING ERRCODE = '22023'; END IF;
  IF length(bd) < 1 OR length(bd) > 10000 THEN RAISE EXCEPTION 'enter your message (up to 10,000 characters)' USING ERRCODE = '22023'; END IF;
  -- simple flood limits: per sender and per form, per hour
  IF (SELECT count(*) FROM desk_tickets t JOIN desk_contacts c ON c.id = t.contact_id WHERE t.organization_id = f.organization_id AND t.channel = 'web_form'
        AND lower(c.email) = em AND t.created_at > now() - interval '1 hour') >= 5
     OR (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = f.organization_id AND t.channel = 'web_form' AND t.created_at > now() - interval '1 hour') >= 200 THEN
    RAISE EXCEPTION 'too many requests, please try again later' USING ERRCODE = '54000';
  END IF;
  cid := desk_contact_upsert(f.organization_id, p_name, em, NULL, NULL);
  n := desk_next_no(f.organization_id);
  INSERT INTO desk_tickets (organization_id, number, subject, priority, channel, contact_id, group_id)
  VALUES (f.organization_id, n, subj, f.priority, 'web_form', cid, f.group_id) RETURNING id INTO tid;
  INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery)
  VALUES (f.organization_id, tid, 'customer', btrim(p_name), bd, 'received');
  RETURN jsonb_build_object('number', n, 'message', f.success_message);
END $$;

-- ---------- who can call what ----------
DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['desk_ticket_list(jsonb,integer,integer)','desk_overview()','desk_ticket_get(uuid)',
      'desk_ticket_create(text,text,text,text,text,text,uuid,uuid,text)','desk_ticket_reply(uuid,text,text,text)','desk_ticket_update(uuid,jsonb)',
      'desk_contact_list(text,integer)','desk_contact_save(uuid,text,text,text,text,text)','desk_groups_list()','desk_group_save(uuid,text,uuid[],boolean)',
      'desk_statuses_save(jsonb)','desk_views_list()','desk_view_save(uuid,text,jsonb,boolean,boolean)','desk_forms_list()',
      'desk_form_save(uuid,text,uuid,text,text,boolean)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated, service_role', f);
  END LOOP;
  FOREACH f IN ARRAY ARRAY['desk_form_public(text)','desk_intake(text,text,text,text,text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon, authenticated', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO service_role', f);
  END LOOP;
END $$;

-- ---------- roles and licensing ----------
CREATE OR REPLACE FUNCTION public.seed_deskverge_roles(org uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
DECLARE spec record; rid uuid;
BEGIN
  FOR spec IN
    SELECT * FROM (VALUES
      ('Support Agent', ARRAY['DESKVERGE:view','DESKVERGE:edit']),
      ('Support Manager', ARRAY['DESKVERGE:view','DESKVERGE:edit','DESKVERGE:manage'])
    ) AS v(name, perms)
  LOOP
    SELECT id INTO rid FROM rbac_roles WHERE organization_id = org AND name = spec.name;
    IF rid IS NULL THEN INSERT INTO rbac_roles (organization_id, name, is_custom) VALUES (org, spec.name, false) RETURNING id INTO rid; END IF;
    INSERT INTO rbac_role_permissions (role_id, permission_id)
    SELECT rid, p.id FROM rbac_permissions p WHERE (p.module || ':' || p.action) = ANY (spec.perms)
      AND NOT EXISTS (SELECT 1 FROM rbac_role_permissions x WHERE x.role_id = rid AND x.permission_id = p.id);
  END LOOP;
  INSERT INTO rbac_role_permissions (role_id, permission_id)
  SELECT r.id, p.id FROM rbac_roles r JOIN rbac_permissions p ON p.module = 'DESKVERGE'
   WHERE r.organization_id = org AND r.name = 'Admin' AND NOT EXISTS (SELECT 1 FROM rbac_role_permissions x WHERE x.role_id = r.id AND x.permission_id = p.id);
END $$;

-- one call to turn the desk on for a firm: licence plus roles. Platform administrator or service role only.
CREATE OR REPLACE FUNCTION public.deskverge_enable(p_org uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public' AS $$
BEGIN
  IF NOT (is_super_admin() OR coalesce(auth.role(), '') = 'service_role') THEN RAISE EXCEPTION 'only the platform administrator can change licences' USING ERRCODE = '42501'; END IF;
  PERFORM core_set_org_app(p_org, 'deskverge', true, NULL, NULL);
  PERFORM seed_deskverge_roles(p_org);
END $$;

REVOKE ALL ON FUNCTION public.seed_deskverge_roles(uuid), public.deskverge_enable(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.seed_deskverge_roles(uuid), public.deskverge_enable(uuid) TO service_role;
GRANT EXECUTE ON FUNCTION public.deskverge_enable(uuid) TO authenticated;

-- existing firms get the roles; nothing is licensed by this migration
DO $$ DECLARE o record; BEGIN FOR o IN SELECT id FROM organizations LOOP PERFORM public.seed_deskverge_roles(o.id); END LOOP; END $$;
