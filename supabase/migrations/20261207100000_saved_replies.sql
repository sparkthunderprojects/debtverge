-- Saved replies: reusable email / SMS / WhatsApp replies a firm (or one adviser) keeps for the Communications composer.
-- A reply is either firm-wide (managers write it, everyone in the firm can use it) or personal (only its owner sees it).
-- Merge fields are filled in by the screen when the adviser picks a reply; the database refuses a reply that uses an
-- unknown field so a typo can never go out to a client. Replies are never deleted, only archived. Every change is audited.
CREATE TABLE IF NOT EXISTS public.dv_saved_replies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL,
  owner_id uuid,                                   -- NULL = shared with the whole firm
  title text NOT NULL CHECK (length(btrim(title)) BETWEEN 2 AND 80),
  channel text NOT NULL CHECK (channel IN ('email','sms','whatsapp')),
  subject text CHECK (subject IS NULL OR length(subject) <= 200),
  body text NOT NULL CHECK (length(btrim(body)) BETWEEN 1 AND 4000),
  is_active boolean NOT NULL DEFAULT true,
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now(), updated_by uuid, updated_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS dv_saved_replies_org_idx ON public.dv_saved_replies (organization_id, channel) WHERE is_active;
ALTER TABLE public.dv_saved_replies ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.dv_saved_replies FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.dv_saved_replies TO service_role;
DROP POLICY IF EXISTS deny_all_clients ON public.dv_saved_replies;
CREATE POLICY deny_all_clients ON public.dv_saved_replies AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false);
DROP TRIGGER IF EXISTS trg_no_delete ON public.dv_saved_replies;
CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.dv_saved_replies FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete();
DROP TRIGGER IF EXISTS trg_audit_row ON public.dv_saved_replies;
CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.dv_saved_replies FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row();

-- who may use replies: a signed-in member of a firm that has passed the firm's second step
CREATE OR REPLACE FUNCTION public.dv_reply_gate() RETURNS uuid LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_my_org();
BEGIN
  IF o IS NULL OR auth.uid() IS NULL OR NOT dv_is_org_member(o) OR NOT dv_mfa_ok(o) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN o;
END $$;
REVOKE ALL ON FUNCTION public.dv_reply_gate() FROM PUBLIC, anon, authenticated;

-- the replies this person can use: the firm's shared ones plus their own
CREATE OR REPLACE FUNCTION public.dv_reply_list(p_channel text DEFAULT NULL) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); mgr boolean := dv_is_manager(dv_my_org());
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'title', r.title, 'channel', r.channel, 'subject', r.subject, 'body', r.body,
      'shared', r.owner_id IS NULL, 'mine', coalesce(r.owner_id = auth.uid(), false), 'can_edit', coalesce(r.owner_id = auth.uid(), false) OR (r.owner_id IS NULL AND mgr), 'updated_at', r.updated_at)
      ORDER BY (r.owner_id IS NULL) DESC, lower(r.title))
    FROM dv_saved_replies r
    WHERE r.organization_id = o AND r.is_active AND (r.owner_id IS NULL OR r.owner_id = auth.uid()) AND (p_channel IS NULL OR r.channel = p_channel)), '[]'::jsonb);
END $$;

-- create (p_id null) or change a reply. Shared replies need a manager; personal ones belong to their owner.
CREATE OR REPLACE FUNCTION public.dv_reply_save(p_id uuid, p_title text, p_channel text, p_subject text, p_body text, p_shared boolean DEFAULT false) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); r dv_saved_replies; nid uuid; tok text; allowed text[] := ARRAY['client_name','first_name','agent_name','case_number','total_debt'];
BEGIN
  IF p_title IS NULL OR length(btrim(p_title)) NOT BETWEEN 2 AND 80 THEN RAISE EXCEPTION 'give the reply a name of 2 to 80 characters' USING ERRCODE = '22023'; END IF;
  IF p_channel IS NULL OR p_channel NOT IN ('email','sms','whatsapp') THEN RAISE EXCEPTION 'choose email, SMS or WhatsApp' USING ERRCODE = '22023'; END IF;
  IF p_body IS NULL OR length(btrim(p_body)) = 0 THEN RAISE EXCEPTION 'write the reply text' USING ERRCODE = '22023'; END IF;
  IF length(p_body) > 4000 OR length(coalesce(p_subject, '')) > 200 THEN RAISE EXCEPTION 'that reply is too long' USING ERRCODE = '22023'; END IF;
  IF p_channel = 'sms' AND length(p_body) > 1600 THEN RAISE EXCEPTION 'an SMS reply can be up to 1600 characters' USING ERRCODE = '22023'; END IF;
  FOR tok IN SELECT m[1] FROM regexp_matches(coalesce(p_subject, '') || ' ' || p_body, '\{([A-Za-z_]+)\}', 'g') AS m LOOP
    IF NOT (tok = ANY (allowed)) THEN RAISE EXCEPTION 'unknown merge field {%}. You can use: {client_name}, {first_name}, {agent_name}, {case_number}, {total_debt}', tok USING ERRCODE = '22023'; END IF;
  END LOOP;
  IF coalesce(p_shared, false) AND NOT dv_is_manager(o) THEN RAISE EXCEPTION 'only a manager can share a reply with the firm' USING ERRCODE = '42501'; END IF;
  IF p_id IS NULL THEN
    INSERT INTO dv_saved_replies (organization_id, owner_id, title, channel, subject, body, created_by, updated_by)
    VALUES (o, CASE WHEN coalesce(p_shared, false) THEN NULL ELSE auth.uid() END, btrim(p_title), p_channel, nullif(btrim(coalesce(p_subject, '')), ''), p_body, auth.uid(), auth.uid()) RETURNING id INTO nid;
    RETURN nid;
  END IF;
  SELECT * INTO r FROM dv_saved_replies WHERE id = p_id AND organization_id = o AND is_active FOR UPDATE;
  IF r.id IS NULL OR NOT (coalesce(r.owner_id = auth.uid(), false) OR (r.owner_id IS NULL AND dv_is_manager(o))) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF (r.owner_id IS NULL) <> coalesce(p_shared, false) THEN RAISE EXCEPTION 'a reply cannot move between personal and shared; archive it and make a new one' USING ERRCODE = '22023'; END IF;
  UPDATE dv_saved_replies SET title = btrim(p_title), channel = p_channel, subject = nullif(btrim(coalesce(p_subject, '')), ''), body = p_body, updated_by = auth.uid(), updated_at = now() WHERE id = r.id;
  RETURN r.id;
END $$;

-- archive a reply (it stops appearing; the row and its audit trail stay)
CREATE OR REPLACE FUNCTION public.dv_reply_archive(p_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); r dv_saved_replies;
BEGIN
  SELECT * INTO r FROM dv_saved_replies WHERE id = p_id AND organization_id = o AND is_active FOR UPDATE;
  IF r.id IS NULL OR NOT (coalesce(r.owner_id = auth.uid(), false) OR (r.owner_id IS NULL AND dv_is_manager(o))) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  UPDATE dv_saved_replies SET is_active = false, updated_by = auth.uid(), updated_at = now() WHERE id = r.id;
END $$;

DO $g$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['dv_reply_list(text)','dv_reply_save(uuid,text,text,text,text,boolean)','dv_reply_archive(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $g$;
