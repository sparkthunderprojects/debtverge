-- DeskVerge email in and out.
-- Out: an agent reply (or the automatic acknowledgement) to a customer with an email address is queued, then sent by the desk-mail function.
-- In: Resend forwards mail sent to <inbox>@desk.debtverge.com to desk-inbound, which calls desk_inbound() to open a ticket or add to one.
-- Reply-To on every outgoing email is <inbox>+<ticket token>@desk.debtverge.com, so a customer's reply lands on the right ticket.

ALTER TABLE desk_settings
  ADD COLUMN IF NOT EXISTS inbox_slug text,
  ADD COLUMN IF NOT EXISTS mail_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS mail_from_name text,
  ADD COLUMN IF NOT EXISTS signature text;
UPDATE desk_settings SET inbox_slug = substr(replace(organization_id::text, '-', ''), 1, 8) WHERE inbox_slug IS NULL;
CREATE UNIQUE INDEX IF NOT EXISTS desk_settings_inbox_slug_key ON desk_settings (inbox_slug);
ALTER TABLE desk_settings ADD CONSTRAINT desk_settings_slug_ck CHECK (inbox_slug IS NULL OR inbox_slug ~ '^[a-z0-9][a-z0-9-]{2,30}$');
ALTER TABLE desk_settings ADD CONSTRAINT desk_settings_sig_ck CHECK (length(signature) <= 1000 AND length(mail_from_name) <= 80);

ALTER TABLE desk_messages
  ADD COLUMN IF NOT EXISTS email_id text,
  ADD COLUMN IF NOT EXISTS message_id text,
  ADD COLUMN IF NOT EXISTS mail_attempts integer NOT NULL DEFAULT 0,
  ADD COLUMN IF NOT EXISTS mail_claimed_at timestamptz,
  ADD COLUMN IF NOT EXISTS mail_error text;
CREATE UNIQUE INDEX IF NOT EXISTS desk_messages_msgid_key ON desk_messages (organization_id, message_id) WHERE message_id IS NOT NULL;
CREATE INDEX IF NOT EXISTS desk_messages_queued_idx ON desk_messages (created_at) WHERE delivery = 'queued';

ALTER TABLE desk_tickets ADD COLUMN IF NOT EXISTS cc text[] NOT NULL DEFAULT '{}';
ALTER TABLE desk_tickets ADD CONSTRAINT desk_tickets_cc_ck CHECK (cardinality(cc) <= 10);

-- Shared secret between the database and the desk-mail function (kept in the vault, never in code).
DO $$ BEGIN
  IF NOT EXISTS (SELECT 1 FROM vault.secrets WHERE name = 'desk_mail_secret') THEN
    PERFORM vault.create_secret(encode(extensions.gen_random_bytes(24), 'hex'), 'desk_mail_secret', 'DeskVerge mail drain');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION desk_mail_secret_ok(p_secret text) RETURNS boolean
LANGUAGE sql SECURITY DEFINER SET search_path = public, pg_temp AS $$
  SELECT coalesce(p_secret, '') <> '' AND p_secret = (SELECT decrypted_secret FROM vault.decrypted_secrets WHERE name = 'desk_mail_secret' LIMIT 1)
$$;

-- Ask the desk-mail function to send what is queued (called by the trigger and by a once-a-minute safety net).
CREATE OR REPLACE FUNCTION desk_mail_kick() RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE sec text;
BEGIN
  SELECT decrypted_secret INTO sec FROM vault.decrypted_secrets WHERE name = 'desk_mail_secret' LIMIT 1;
  IF sec IS NULL THEN RETURN; END IF;
  PERFORM net.http_post(
    url := 'https://vcbtrphkavngjomeozek.supabase.co/functions/v1/desk-mail',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-desk-secret', sec),
    body := '{"action":"drain"}'::jsonb,
    timeout_milliseconds := 5000);
END $$;

-- Queue a customer-facing agent message when the customer has an email address and email is on for the firm.
CREATE OR REPLACE FUNCTION desk_message_queue() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE em text;
BEGIN
  IF NEW.kind = 'agent' AND NEW.delivery = 'saved' THEN
    SELECT lower(c.email) INTO em FROM desk_tickets t JOIN desk_contacts c ON c.id = t.contact_id WHERE t.id = NEW.ticket_id;
    -- Demo and placeholder addresses are never mailed.
    IF em IS NOT NULL AND em <> '' AND em !~ '(@example\.(com|org|net)|\.test|\.invalid|@demo\.debtverge\.test)$' AND coalesce((SELECT mail_enabled FROM desk_settings WHERE organization_id = NEW.organization_id), false) THEN
      NEW.delivery := 'queued';
    END IF;
  END IF;
  RETURN NEW;
END $$;
CREATE OR REPLACE FUNCTION desk_message_kick() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN PERFORM desk_mail_kick(); RETURN NULL; END $$;
DROP TRIGGER IF EXISTS trg_desk_message_queue ON desk_messages;
CREATE TRIGGER trg_desk_message_queue BEFORE INSERT ON desk_messages FOR EACH ROW EXECUTE FUNCTION desk_message_queue();
DROP TRIGGER IF EXISTS trg_desk_message_kick ON desk_messages;
CREATE TRIGGER trg_desk_message_kick AFTER INSERT ON desk_messages FOR EACH ROW WHEN (NEW.delivery = 'queued') EXECUTE FUNCTION desk_message_kick();

-- Hand queued messages to the sender, each with everything needed to build the email. Claims them for five minutes.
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
    'inbox', s.inbox_slug, 'signature', s.signature,
    'in_reply_to', (SELECT mm.message_id FROM desk_messages mm WHERE mm.ticket_id = t.id AND mm.message_id IS NOT NULL ORDER BY mm.created_at DESC LIMIT 1)
  )), '[]'::jsonb) INTO r
  FROM upd u JOIN desk_tickets t ON t.id = u.ticket_id JOIN desk_contacts c ON c.id = t.contact_id JOIN desk_settings s ON s.organization_id = u.organization_id;
  RETURN r;
END $$;

CREATE OR REPLACE FUNCTION desk_mail_done(p_id uuid, p_ok boolean, p_email_id text, p_error text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
BEGIN
  IF p_ok THEN
    UPDATE desk_messages SET delivery = 'sent', email_id = left(p_email_id, 100), mail_error = NULL, mail_claimed_at = NULL WHERE id = p_id;
  ELSE
    UPDATE desk_messages SET mail_error = left(p_error, 300), mail_claimed_at = NULL,
      delivery = CASE WHEN mail_attempts >= 3 THEN 'failed' ELSE 'queued' END WHERE id = p_id;
  END IF;
END $$;

-- Mail arriving at <inbox>[+<ticket token>]@desk.debtverge.com. Opens a ticket, or adds to the one the token names.
CREATE OR REPLACE FUNCTION desk_inbound(p_to text[], p_from text, p_name text, p_subject text, p_body text, p_message_id text, p_cc text[] DEFAULT '{}')
RETURNS jsonb LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE
  addr text; loc text; slug text; tok text; o uuid; t desk_tickets; cid uuid; n bigint; tid uuid; ok text; cat text;
  em text := lower(btrim(coalesce(p_from, ''))); bd text := btrim(coalesce(p_body, '')); sj text := btrim(coalesce(p_subject, ''));
BEGIN
  IF em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN RAISE EXCEPTION 'bad sender' USING ERRCODE = '22023'; END IF;
  FOREACH addr IN ARRAY coalesce(p_to, '{}') LOOP
    addr := lower(btrim(addr));
    IF addr ~ '@desk\.debtverge\.com$' THEN
      loc := split_part(addr, '@', 1);
      slug := split_part(loc, '+', 1);
      tok := nullif(split_part(loc, '+', 2), '');
      SELECT organization_id INTO o FROM desk_settings WHERE inbox_slug = slug AND mail_enabled;
      IF o IS NOT NULL THEN EXIT; END IF;
    END IF;
  END LOOP;
  IF o IS NULL OR NOT dv_org_has_product(o, 'deskverge') THEN RAISE EXCEPTION 'unknown inbox' USING ERRCODE = 'P0002'; END IF;
  IF em = (slug || '@desk.debtverge.com') THEN RAISE EXCEPTION 'loop' USING ERRCODE = '22023'; END IF;
  IF bd = '' THEN bd := '(no message text)'; END IF;
  bd := left(bd, 19000);
  sj := left(CASE WHEN sj = '' THEN '(no subject)' ELSE sj END, 200);

  IF p_message_id IS NOT NULL AND EXISTS (SELECT 1 FROM desk_messages WHERE organization_id = o AND message_id = p_message_id) THEN
    RETURN jsonb_build_object('duplicate', true);
  END IF;
  IF (SELECT count(*) FROM desk_messages WHERE organization_id = o AND delivery = 'received' AND created_at > now() - interval '1 hour') >= 300 THEN
    RAISE EXCEPTION 'too much mail' USING ERRCODE = '54000'; END IF;

  IF tok IS NOT NULL AND tok ~ '^[a-f0-9]{32}$' THEN
    SELECT * INTO t FROM desk_tickets WHERE token = tok AND organization_id = o FOR UPDATE;
  END IF;

  IF t.id IS NOT NULL THEN
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery, message_id)
    VALUES (o, t.id, 'customer', coalesce(nullif(btrim(p_name), ''), (SELECT name FROM desk_contacts WHERE id = t.contact_id)), bd, 'received', p_message_id);
    cat := desk_status_category(o, t.status_key);
    IF cat <> 'open' THEN
      SELECT x->>'key' INTO ok FROM jsonb_array_elements(desk_statuses_for(o)) x WHERE x->>'category' = 'open' AND (x->>'is_active')::boolean LIMIT 1;
      UPDATE desk_tickets SET status_key = coalesce(ok, status_key), solved_at = NULL, snooze_until = NULL WHERE id = t.id;
      INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery)
      VALUES (o, t.id, 'system', 'Customer', 'Customer replied by email, ticket reopened', 'saved');
    END IF;
    UPDATE desk_tickets SET last_message_at = now(), updated_at = now(), cc = (SELECT coalesce((array_agg(DISTINCT x))[1:10], '{}') FROM unnest(t.cc || coalesce(p_cc, '{}')::text[]) x WHERE x <> em AND x !~ '@desk\.debtverge\.com$' AND x ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') WHERE id = t.id;
    RETURN jsonb_build_object('number', t.number, 'created', false);
  END IF;

  cid := desk_contact_upsert(o, coalesce(nullif(btrim(p_name), ''), split_part(em, '@', 1)), em, NULL, NULL);
  n := desk_next_no(o);
  INSERT INTO desk_tickets (organization_id, number, subject, channel, contact_id, cc)
  VALUES (o, n, sj, 'email', cid, (SELECT coalesce((array_agg(DISTINCT x))[1:10], '{}') FROM unnest(coalesce(p_cc, '{}')::text[]) x WHERE x <> em AND x !~ '@desk\.debtverge\.com$' AND x ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$'))
  RETURNING id INTO tid;
  INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery, message_id)
  VALUES (o, tid, 'customer', (SELECT name FROM desk_contacts WHERE id = cid), bd, 'received', p_message_id);
  RETURN jsonb_build_object('number', n, 'created', true);
END $$;

-- Staff: the firm's inbox address and email options.
CREATE OR REPLACE FUNCTION desk_mail_settings_get() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE o uuid := desk_gate('view'); s desk_settings;
BEGIN
  SELECT * INTO s FROM desk_settings WHERE organization_id = o;
  RETURN jsonb_build_object('inbox_slug', s.inbox_slug, 'address', s.inbox_slug || '@desk.debtverge.com', 'mail_enabled', s.mail_enabled,
    'mail_from_name', s.mail_from_name, 'signature', s.signature,
    'queued', (SELECT count(*) FROM desk_messages WHERE organization_id = o AND delivery = 'queued'),
    'failed', (SELECT count(*) FROM desk_messages WHERE organization_id = o AND delivery = 'failed'));
END $$;

CREATE OR REPLACE FUNCTION desk_mail_settings_save(p_patch jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE o uuid := desk_gate('manage'); sl text := lower(btrim(coalesce(p_patch->>'inbox_slug', '')));
BEGIN
  IF p_patch ? 'inbox_slug' THEN
    IF sl !~ '^[a-z0-9][a-z0-9-]{2,30}$' THEN RAISE EXCEPTION 'the inbox name needs 3 to 31 letters, numbers or hyphens' USING ERRCODE = '22023'; END IF;
    IF EXISTS (SELECT 1 FROM desk_settings WHERE inbox_slug = sl AND organization_id <> o) THEN RAISE EXCEPTION 'that inbox name is taken' USING ERRCODE = '23505'; END IF;
  END IF;
  UPDATE desk_settings SET
    inbox_slug = CASE WHEN p_patch ? 'inbox_slug' THEN sl ELSE inbox_slug END,
    mail_enabled = coalesce((p_patch->>'mail_enabled')::boolean, mail_enabled),
    mail_from_name = CASE WHEN p_patch ? 'mail_from_name' THEN nullif(btrim(p_patch->>'mail_from_name'), '') ELSE mail_from_name END,
    signature = CASE WHEN p_patch ? 'signature' THEN nullif(btrim(p_patch->>'signature'), '') ELSE signature END,
    updated_at = now()
  WHERE organization_id = o;
END $$;

-- Staff: send a failed message again, and set who else is copied on a ticket.
CREATE OR REPLACE FUNCTION desk_mail_retry(p_ticket uuid) RETURNS integer
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE o uuid := desk_gate('edit'); n integer;
BEGIN
  UPDATE desk_messages SET delivery = 'queued', mail_attempts = 0, mail_claimed_at = NULL WHERE organization_id = o AND ticket_id = p_ticket AND delivery = 'failed';
  GET DIAGNOSTICS n = ROW_COUNT;
  IF n > 0 THEN PERFORM desk_mail_kick(); END IF;
  RETURN n;
END $$;

CREATE OR REPLACE FUNCTION desk_ticket_cc(p_ticket uuid, p_cc text[]) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE o uuid := desk_gate('edit'); clean text[];
BEGIN
  SELECT coalesce(array_agg(DISTINCT lower(btrim(x))), '{}') INTO clean FROM unnest(coalesce(p_cc, '{}')) x WHERE lower(btrim(x)) ~ '^[^@\s]+@[^@\s]+\.[^@\s]+$';
  IF cardinality(clean) > 10 THEN RAISE EXCEPTION 'up to 10 people can be copied' USING ERRCODE = '22023'; END IF;
  UPDATE desk_tickets SET cc = clean, updated_at = now() WHERE id = p_ticket AND organization_id = o;
  IF NOT FOUND THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
END $$;

REVOKE ALL ON FUNCTION desk_mail_secret_ok(text), desk_mail_kick(), desk_mail_pull(integer), desk_mail_done(uuid, boolean, text, text),
  desk_inbound(text[], text, text, text, text, text, text[]), desk_message_queue(), desk_message_kick() FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION desk_mail_secret_ok(text), desk_mail_pull(integer), desk_mail_done(uuid, boolean, text, text),
  desk_inbound(text[], text, text, text, text, text, text[]) TO service_role;
REVOKE ALL ON FUNCTION desk_mail_settings_get(), desk_mail_settings_save(jsonb), desk_mail_retry(uuid), desk_ticket_cc(uuid, text[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION desk_mail_settings_get(), desk_mail_settings_save(jsonb), desk_mail_retry(uuid), desk_ticket_cc(uuid, text[]) TO authenticated, service_role;

SELECT cron.schedule('desk-mail-drain', '* * * * *', 'select public.desk_mail_kick()');

CREATE OR REPLACE FUNCTION desk_ticket_mailinfo(p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path = public, pg_temp AS $$
DECLARE o uuid := desk_gate('view'); t desk_tickets;
BEGIN
  SELECT * INTO t FROM desk_tickets WHERE id = p_ticket AND organization_id = o;
  IF NOT FOUND THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
  RETURN jsonb_build_object('cc', t.cc, 'failed', (SELECT count(*) FROM desk_messages WHERE ticket_id = t.id AND delivery = 'failed'),
    'mail_on', coalesce((SELECT mail_enabled FROM desk_settings WHERE organization_id = o), false));
END $$;
REVOKE ALL ON FUNCTION desk_ticket_mailinfo(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION desk_ticket_mailinfo(uuid) TO authenticated, service_role;
