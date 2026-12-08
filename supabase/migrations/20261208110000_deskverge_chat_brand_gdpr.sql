-- DeskVerge: brand colour, live chat widget, customer data export and erase.
ALTER TABLE public.desk_settings
  ADD COLUMN IF NOT EXISTS brand_color text CHECK (brand_color IS NULL OR brand_color ~ '^#[0-9a-fA-F]{6}$'),
  ADD COLUMN IF NOT EXISTS chat_enabled boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS chat_welcome text CHECK (chat_welcome IS NULL OR length(chat_welcome) <= 200);
ALTER TABLE public.desk_contacts ADD COLUMN IF NOT EXISTS erased_at timestamptz;

CREATE OR REPLACE FUNCTION public.desk_brand_get() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); s desk_settings;
BEGIN
  SELECT * INTO s FROM desk_settings WHERE organization_id = o;
  RETURN jsonb_build_object('brand_color', coalesce(s.brand_color, '#0f766e'), 'chat_enabled', coalesce(s.chat_enabled, false),
    'chat_welcome', coalesce(s.chat_welcome, 'Hi! Ask us anything and we will reply here.'), 'portal_key', s.portal_key);
END $$;

CREATE OR REPLACE FUNCTION public.desk_brand_save(p_patch jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage');
BEGIN
  IF p_patch ? 'brand_color' AND (p_patch->>'brand_color') !~ '^#[0-9a-fA-F]{6}$' THEN RAISE EXCEPTION 'choose a colour such as #0f766e' USING ERRCODE = '22023'; END IF;
  IF p_patch ? 'chat_welcome' AND length(coalesce(p_patch->>'chat_welcome', '')) > 200 THEN RAISE EXCEPTION 'the welcome message can be up to 200 characters' USING ERRCODE = '22023'; END IF;
  INSERT INTO desk_settings (organization_id) VALUES (o) ON CONFLICT (organization_id) DO NOTHING;
  UPDATE desk_settings SET
    brand_color = CASE WHEN p_patch ? 'brand_color' THEN lower(p_patch->>'brand_color') ELSE brand_color END,
    chat_welcome = CASE WHEN p_patch ? 'chat_welcome' THEN nullif(btrim(p_patch->>'chat_welcome'), '') ELSE chat_welcome END,
    chat_enabled = CASE WHEN p_patch ? 'chat_enabled' THEN (p_patch->>'chat_enabled')::boolean ELSE chat_enabled END,
    portal_key = coalesce(portal_key, CASE WHEN coalesce((p_patch->>'chat_enabled')::boolean, false) THEN encode(extensions.gen_random_bytes(16), 'hex') END),
    updated_at = now()
  WHERE organization_id = o;
END $$;

-- public side (service role only, called by desk-portal)
CREATE OR REPLACE FUNCTION public.desk_portal_brand(p_key text, p_token text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid; s desk_settings;
BEGIN
  IF p_token ~ '^[a-f0-9]{32}$' THEN SELECT organization_id INTO o FROM desk_tickets WHERE token = p_token; ELSE SELECT organization_id INTO o FROM desk_settings WHERE portal_key = p_key; END IF;
  SELECT * INTO s FROM desk_settings WHERE organization_id = o;
  RETURN jsonb_build_object('color', coalesce(s.brand_color, '#0f766e'), 'chat', coalesce(s.chat_enabled, false) AND dv_org_has_product(o, 'deskverge'));
END $$;

CREATE OR REPLACE FUNCTION public.desk_chat_org(p_key text) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT organization_id FROM desk_settings WHERE portal_key = p_key AND chat_enabled AND dv_org_has_product(organization_id, 'deskverge');
$$;

CREATE OR REPLACE FUNCTION public.desk_chat_config(p_key text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_chat_org(p_key); s desk_settings;
BEGIN
  IF o IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO s FROM desk_settings WHERE organization_id = o;
  RETURN jsonb_build_object('brand', coalesce(s.brand_name, (SELECT name FROM organizations WHERE id = o)), 'color', coalesce(s.brand_color, '#0f766e'),
    'welcome', coalesce(s.chat_welcome, 'Hi! Ask us anything and we will reply here.'));
END $$;

CREATE OR REPLACE FUNCTION public.desk_chat_start(p_key text, p_name text, p_email text, p_body text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_chat_org(p_key); cid uuid; tid uuid; n bigint; tok text; em text := nullif(lower(btrim(coalesce(p_email, ''))), ''); nm text := btrim(coalesce(p_name, ''));
BEGIN
  IF o IS NULL THEN RAISE EXCEPTION 'not available' USING ERRCODE = 'P0002'; END IF;
  IF length(btrim(coalesce(p_body, ''))) < 1 OR length(btrim(p_body)) > 4000 THEN RAISE EXCEPTION 'write a message (up to 4,000 characters)' USING ERRCODE = '22023'; END IF;
  IF nm = '' THEN RAISE EXCEPTION 'enter your name' USING ERRCODE = '22023'; END IF;
  IF em IS NOT NULL AND em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN RAISE EXCEPTION 'enter a valid email address or leave it blank' USING ERRCODE = '22023'; END IF;
  IF (SELECT count(*) FROM desk_tickets WHERE organization_id = o AND channel = 'chat' AND created_at > now() - interval '1 hour') >= 100 THEN RAISE EXCEPTION 'too many chats, please try again later' USING ERRCODE = '54000'; END IF;
  IF em IS NOT NULL THEN cid := desk_contact_upsert(o, nm, em, NULL, NULL);
  ELSE INSERT INTO desk_contacts (organization_id, name) VALUES (o, left(nm, 120)) RETURNING id INTO cid; END IF;
  n := desk_next_no(o);
  INSERT INTO desk_tickets (organization_id, number, subject, channel, contact_id) VALUES (o, n, 'Chat: ' || left(regexp_replace(btrim(p_body), '\s+', ' ', 'g'), 60), 'chat', cid) RETURNING id, token INTO tid, tok;
  INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery) VALUES (o, tid, 'customer', left(nm, 120), btrim(p_body), 'received');
  RETURN jsonb_build_object('number', n, 'token', tok);
END $$;
REVOKE ALL ON FUNCTION public.desk_portal_brand(text, text), public.desk_chat_org(text), public.desk_chat_config(text), public.desk_chat_start(text, text, text, text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.desk_portal_brand(text, text), public.desk_chat_config(text), public.desk_chat_start(text, text, text, text) TO service_role;
REVOKE ALL ON FUNCTION public.desk_brand_get(), public.desk_brand_save(jsonb) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.desk_brand_get(), public.desk_brand_save(jsonb) TO authenticated;

-- email: brand colour and no email for chat tickets
CREATE OR REPLACE FUNCTION desk_mail_pull(p_limit integer DEFAULT 20) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE r jsonb;
BEGIN
  WITH picked AS (
    SELECT m.id FROM desk_messages m
     WHERE m.delivery = 'queued' AND m.mail_attempts < 3 AND (m.mail_claimed_at IS NULL OR m.mail_claimed_at < now() - interval '5 minutes')
     ORDER BY m.created_at LIMIT greatest(1, least(p_limit, 50)) FOR UPDATE SKIP LOCKED
  ), upd AS (
    UPDATE desk_messages m SET mail_claimed_at = now(), mail_attempts = m.mail_attempts + 1 FROM picked WHERE m.id = picked.id RETURNING m.*
  )
  SELECT coalesce(jsonb_agg(jsonb_build_object(
    'id', u.id, 'body', u.body, 'author_name', u.author_name,
    'ticket_number', t.number, 'subject', t.subject, 'token', t.token, 'cc', t.cc,
    'to_email', c.email, 'to_name', c.name,
    'brand', coalesce(nullif(s.mail_from_name, ''), nullif(s.brand_name, ''), 'Support'),
    'color', s.brand_color, 'inbox', s.inbox_slug, 'signature', s.signature,
    'in_reply_to', (SELECT mm.message_id FROM desk_messages mm WHERE mm.ticket_id = t.id AND mm.message_id IS NOT NULL ORDER BY mm.created_at DESC LIMIT 1)
  )), '[]'::jsonb) INTO r
  FROM upd u JOIN desk_tickets t ON t.id = u.ticket_id JOIN desk_contacts c ON c.id = t.contact_id JOIN desk_settings s ON s.organization_id = u.organization_id;
  RETURN r;
END $$;
CREATE OR REPLACE FUNCTION desk_message_queue() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE em text;
BEGIN
  IF NEW.kind = 'agent' AND NEW.delivery = 'saved' THEN
    SELECT CASE WHEN t.channel = 'chat' THEN NULL ELSE lower(c.email) END INTO em FROM desk_tickets t JOIN desk_contacts c ON c.id = t.contact_id WHERE t.id = NEW.ticket_id;
    -- Demo and placeholder addresses are never mailed.
    IF em IS NOT NULL AND em <> '' AND em !~ '(@example\.(com|org|net)|\.test|\.invalid|@demo\.debtverge\.test)$' AND coalesce((SELECT mail_enabled FROM desk_settings WHERE organization_id = NEW.organization_id), false) THEN
      NEW.delivery := 'queued';
    END IF;
  END IF;
  RETURN NEW;
END $$;

-- customer data: export everything held, or erase personal details (tickets stay for the record, with the text removed)
CREATE OR REPLACE FUNCTION public.desk_contact_export(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage'); c desk_contacts;
BEGIN
  SELECT * INTO c FROM desk_contacts WHERE id = p_id AND organization_id = o;
  IF NOT FOUND THEN RAISE EXCEPTION 'customer not found' USING ERRCODE = 'P0002'; END IF;
  RETURN jsonb_build_object('exported_at', now(), 'customer', jsonb_build_object('name', c.name, 'email', c.email, 'phone', c.phone, 'company', c.company, 'notes', c.notes, 'created_at', c.created_at),
    'tickets', coalesce((SELECT jsonb_agg(jsonb_build_object('number', t.number, 'subject', t.subject, 'status', t.status_key, 'priority', t.priority, 'channel', t.channel, 'created_at', t.created_at,
        'rating', t.csat_score, 'rating_comment', t.csat_comment,
        'messages', coalesce((SELECT jsonb_agg(jsonb_build_object('from', m.kind, 'author', m.author_name, 'body', m.body, 'at', m.created_at) ORDER BY m.created_at)
                               FROM desk_messages m WHERE m.ticket_id = t.id AND m.kind IN ('customer','agent')), '[]'::jsonb),
        'files', coalesce((SELECT jsonb_agg(a.name) FROM desk_attachments a WHERE a.ticket_id = t.id), '[]'::jsonb)) ORDER BY t.created_at)
      FROM desk_tickets t WHERE t.contact_id = c.id), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.desk_contact_erase(p_id uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage'); c desk_contacts;
BEGIN
  SELECT * INTO c FROM desk_contacts WHERE id = p_id AND organization_id = o FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'customer not found' USING ERRCODE = 'P0002'; END IF;
  UPDATE desk_messages SET body = '[removed at the customer''s request]', author_name = CASE WHEN kind = 'customer' THEN 'Former customer' ELSE author_name END
   WHERE ticket_id IN (SELECT id FROM desk_tickets WHERE contact_id = c.id) AND kind IN ('customer','agent','note');
  UPDATE desk_tickets SET subject = '[removed]', csat_comment = NULL, cc = '{}', updated_at = now() WHERE contact_id = c.id;
  UPDATE desk_contacts SET name = 'Former customer', email = NULL, phone = NULL, company = NULL, notes = NULL, client_id = NULL, erased_at = now(), updated_at = now() WHERE id = c.id;
END $$;
REVOKE ALL ON FUNCTION public.desk_contact_export(uuid), public.desk_contact_erase(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.desk_contact_export(uuid), public.desk_contact_erase(uuid) TO authenticated;
