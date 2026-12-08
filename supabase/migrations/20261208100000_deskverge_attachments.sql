-- DeskVerge: file attachments on tickets. Files live in a private bucket; first path segment is the firm id, second the ticket id.
INSERT INTO storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
VALUES ('desk-files', 'desk-files', false, 10485760,
  ARRAY['image/png','image/jpeg','image/gif','image/webp','application/pdf','text/plain','text/csv',
        'application/zip','application/msword','application/vnd.openxmlformats-officedocument.wordprocessingml.document',
        'application/vnd.ms-excel','application/vnd.openxmlformats-officedocument.spreadsheetml.sheet'])
ON CONFLICT (id) DO UPDATE SET file_size_limit = EXCLUDED.file_size_limit, allowed_mime_types = EXCLUDED.allowed_mime_types, public = false;

CREATE OR REPLACE FUNCTION public.desk_file_ok(p_name text, p_action text) RETURNS boolean
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid;
BEGIN
  IF p_name !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[^/]+$' THEN RETURN false; END IF;
  o := split_part(p_name, '/', 1)::uuid;
  RETURN dv_org_has_product(o, 'deskverge') AND core_has_perm(o, 'DESKVERGE', p_action)
    AND EXISTS (SELECT 1 FROM desk_tickets t WHERE t.id = split_part(p_name, '/', 2)::uuid AND t.organization_id = o);
END $$;
REVOKE ALL ON FUNCTION public.desk_file_ok(text, text) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.desk_file_ok(text, text) TO authenticated;

DROP POLICY IF EXISTS desk_files_read ON storage.objects;
DROP POLICY IF EXISTS desk_files_insert ON storage.objects;
CREATE POLICY desk_files_read ON storage.objects FOR SELECT TO authenticated USING (bucket_id = 'desk-files' AND public.desk_file_ok(name, 'view'));
CREATE POLICY desk_files_insert ON storage.objects FOR INSERT TO authenticated WITH CHECK (bucket_id = 'desk-files' AND public.desk_file_ok(name, 'edit'));

CREATE TABLE IF NOT EXISTS public.desk_attachments (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL, ticket_id uuid NOT NULL REFERENCES public.desk_tickets(id),
  path text NOT NULL UNIQUE, name text NOT NULL CHECK (length(name) BETWEEN 1 AND 200), mime_type text, size_bytes bigint NOT NULL CHECK (size_bytes BETWEEN 1 AND 10485760),
  uploaded_by uuid, created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS desk_attachments_ticket ON public.desk_attachments (ticket_id, created_at);
DO $t$ DECLARE tbl text := 'desk_attachments'; BEGIN
  EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
  EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', tbl);
  EXECUTE format('GRANT SELECT ON public.%I TO service_role', tbl);
  EXECUTE format('DROP POLICY IF EXISTS deny_all_clients ON public.%I', tbl);
  EXECUTE format('CREATE POLICY deny_all_clients ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false)', tbl);
  EXECUTE format('DROP TRIGGER IF EXISTS trg_no_delete ON public.%I', tbl);
  EXECUTE format('CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete()', tbl);
  EXECUTE format('DROP TRIGGER IF EXISTS trg_audit_row ON public.%I', tbl);
  EXECUTE format('CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row()', tbl);
END $t$;

CREATE OR REPLACE FUNCTION public.desk_attachment_add(p_ticket uuid, p_path text, p_name text, p_mime text, p_size bigint) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'storage', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); aid uuid; who text := coalesce(desk_person(auth.uid()), 'Agent');
BEGIN
  IF NOT EXISTS (SELECT 1 FROM desk_tickets WHERE id = p_ticket AND organization_id = o) THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
  IF p_path IS NULL OR split_part(p_path, '/', 1) <> o::text OR split_part(p_path, '/', 2) <> p_ticket::text THEN RAISE EXCEPTION 'file does not belong to this ticket' USING ERRCODE = '22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM storage.objects WHERE bucket_id = 'desk-files' AND name = p_path) THEN RAISE EXCEPTION 'the file was not uploaded' USING ERRCODE = '22023'; END IF;
  INSERT INTO desk_attachments (organization_id, ticket_id, path, name, mime_type, size_bytes, uploaded_by)
  VALUES (o, p_ticket, p_path, left(btrim(p_name), 200), left(p_mime, 100), p_size, auth.uid()) RETURNING id INTO aid;
  INSERT INTO desk_messages (organization_id, ticket_id, kind, author_id, author_name, body, delivery)
  VALUES (o, p_ticket, 'system', auth.uid(), who, 'File added: ' || left(btrim(p_name), 120), 'saved');
  UPDATE desk_tickets SET updated_at = now() WHERE id = p_ticket;
  RETURN aid;
END $$;

CREATE OR REPLACE FUNCTION public.desk_attachment_list(p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view');
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', a.id, 'path', a.path, 'name', a.name, 'mime_type', a.mime_type, 'size_bytes', a.size_bytes,
      'by', desk_person(a.uploaded_by), 'created_at', a.created_at) ORDER BY a.created_at DESC)
    FROM desk_attachments a WHERE a.ticket_id = p_ticket AND a.organization_id = o), '[]'::jsonb);
END $$;
REVOKE ALL ON FUNCTION public.desk_attachment_add(uuid, text, text, text, bigint), public.desk_attachment_list(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.desk_attachment_add(uuid, text, text, text, bigint), public.desk_attachment_list(uuid) TO authenticated;
