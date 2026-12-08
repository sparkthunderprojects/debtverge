-- DeskVerge: customers can send files from their ticket page and chat; firms can add their own CSS to the public pages.
ALTER TABLE public.desk_settings ADD COLUMN IF NOT EXISTS custom_css text CHECK (custom_css IS NULL OR length(custom_css) <= 4000);

CREATE OR REPLACE FUNCTION public.desk_css_clean(p text) RETURNS text
LANGUAGE sql IMMUTABLE AS $$
  SELECT nullif(btrim(regexp_replace(regexp_replace(coalesce(p, ''), '@import[^;]*;?|url\s*\([^)]*\)|expression\s*\([^)]*\)|javascript:|behavior\s*:|-moz-binding[^;]*;?|</?style[^>]*>|<[^>]*>', '', 'gi'), '[<>]', '', 'g')), '');
$$;

CREATE OR REPLACE FUNCTION public.desk_brand_get() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); s desk_settings;
BEGIN
  SELECT * INTO s FROM desk_settings WHERE organization_id = o;
  RETURN jsonb_build_object('brand_color', coalesce(s.brand_color, '#0f766e'), 'chat_enabled', coalesce(s.chat_enabled, false),
    'chat_welcome', coalesce(s.chat_welcome, 'Hi! Ask us anything and we will reply here.'), 'portal_key', s.portal_key, 'custom_css', coalesce(s.custom_css, ''));
END $$;

CREATE OR REPLACE FUNCTION public.desk_brand_save(p_patch jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage');
BEGIN
  IF p_patch ? 'brand_color' AND (p_patch->>'brand_color') !~ '^#[0-9a-fA-F]{6}$' THEN RAISE EXCEPTION 'choose a colour such as #0f766e' USING ERRCODE = '22023'; END IF;
  IF p_patch ? 'chat_welcome' AND length(coalesce(p_patch->>'chat_welcome', '')) > 200 THEN RAISE EXCEPTION 'the welcome message can be up to 200 characters' USING ERRCODE = '22023'; END IF;
  IF p_patch ? 'custom_css' AND length(coalesce(p_patch->>'custom_css', '')) > 4000 THEN RAISE EXCEPTION 'custom styles can be up to 4,000 characters' USING ERRCODE = '22023'; END IF;
  INSERT INTO desk_settings (organization_id) VALUES (o) ON CONFLICT (organization_id) DO NOTHING;
  UPDATE desk_settings SET
    brand_color = CASE WHEN p_patch ? 'brand_color' THEN lower(p_patch->>'brand_color') ELSE brand_color END,
    chat_welcome = CASE WHEN p_patch ? 'chat_welcome' THEN nullif(btrim(p_patch->>'chat_welcome'), '') ELSE chat_welcome END,
    chat_enabled = CASE WHEN p_patch ? 'chat_enabled' THEN (p_patch->>'chat_enabled')::boolean ELSE chat_enabled END,
    custom_css = CASE WHEN p_patch ? 'custom_css' THEN desk_css_clean(p_patch->>'custom_css') ELSE custom_css END,
    portal_key = coalesce(portal_key, CASE WHEN coalesce((p_patch->>'chat_enabled')::boolean, false) THEN encode(extensions.gen_random_bytes(16), 'hex') END),
    updated_at = now()
  WHERE organization_id = o;
END $$;

CREATE OR REPLACE FUNCTION public.desk_portal_brand(p_key text, p_token text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid; s desk_settings;
BEGIN
  IF p_token ~ '^[a-f0-9]{32}$' THEN SELECT organization_id INTO o FROM desk_tickets WHERE token = p_token; ELSE SELECT organization_id INTO o FROM desk_settings WHERE portal_key = p_key; END IF;
  SELECT * INTO s FROM desk_settings WHERE organization_id = o;
  RETURN jsonb_build_object('color', coalesce(s.brand_color, '#0f766e'), 'chat', coalesce(s.chat_enabled, false) AND dv_org_has_product(o, 'deskverge'), 'css', desk_css_clean(s.custom_css));
END $$;

-- who added a file: staff name, or the customer
CREATE OR REPLACE FUNCTION public.desk_attachment_list(p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view');
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', a.id, 'path', a.path, 'name', a.name, 'mime_type', a.mime_type, 'size_bytes', a.size_bytes,
      'by', CASE WHEN a.uploaded_by IS NULL THEN 'the customer' ELSE desk_person(a.uploaded_by) END, 'created_at', a.created_at) ORDER BY a.created_at DESC)
    FROM desk_attachments a WHERE a.ticket_id = p_ticket AND a.organization_id = o), '[]'::jsonb);
END $$;

-- public upload support (service role, used by the desk-upload function)
CREATE OR REPLACE FUNCTION public.desk_portal_ticket_ref(p_token text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE t desk_tickets;
BEGIN
  IF p_token !~ '^[a-f0-9]{32}$' THEN RETURN NULL; END IF;
  SELECT * INTO t FROM desk_tickets WHERE token = p_token;
  IF NOT FOUND OR NOT dv_org_has_product(t.organization_id, 'deskverge') THEN RETURN NULL; END IF;
  IF (SELECT count(*) FROM desk_attachments WHERE ticket_id = t.id AND uploaded_by IS NULL AND created_at > now() - interval '1 hour') >= 10 THEN RAISE EXCEPTION 'too many files, please try again later' USING ERRCODE = '54000'; END IF;
  RETURN jsonb_build_object('org', t.organization_id, 'ticket', t.id);
END $$;

CREATE OR REPLACE FUNCTION public.desk_portal_attach(p_token text, p_path text, p_name text, p_mime text, p_size bigint) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'storage', 'pg_temp' AS $$
DECLARE t desk_tickets;
BEGIN
  IF p_token !~ '^[a-f0-9]{32}$' THEN RAISE EXCEPTION 'not available' USING ERRCODE = 'P0002'; END IF;
  SELECT * INTO t FROM desk_tickets WHERE token = p_token;
  IF NOT FOUND OR NOT dv_org_has_product(t.organization_id, 'deskverge') THEN RAISE EXCEPTION 'not available' USING ERRCODE = 'P0002'; END IF;
  IF split_part(p_path, '/', 1) <> t.organization_id::text OR split_part(p_path, '/', 2) <> t.id::text THEN RAISE EXCEPTION 'file does not belong to this request' USING ERRCODE = '22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id = 'desk-files' AND name = p_path) THEN RAISE EXCEPTION 'the file was not uploaded' USING ERRCODE = '22023'; END IF;
  INSERT INTO desk_attachments (organization_id, ticket_id, path, name, mime_type, size_bytes, uploaded_by)
  VALUES (t.organization_id, t.id, p_path, left(btrim(p_name), 200), left(p_mime, 100), p_size, NULL);
  PERFORM desk_portal_reply(p_token, 'Sent a file: ' || left(btrim(p_name), 120));
END $$;
REVOKE ALL ON FUNCTION public.desk_css_clean(text), public.desk_portal_ticket_ref(text), public.desk_portal_attach(text, text, text, text, bigint) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.desk_portal_ticket_ref(text), public.desk_portal_attach(text, text, text, text, bigint) TO service_role;
GRANT EXECUTE ON FUNCTION public.desk_css_clean(text) TO authenticated, service_role;
