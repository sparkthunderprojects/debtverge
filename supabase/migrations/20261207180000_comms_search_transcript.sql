-- Message search and conversation transcripts.
-- Search only returns messages on cases the person may read (restricted cases stay hidden), in their own firm.
-- A transcript export is recorded in dv_comms_exports (who, which conversation, whether private notes were included).
CREATE EXTENSION IF NOT EXISTS pg_trgm WITH SCHEMA extensions;
CREATE INDEX IF NOT EXISTS debtverge_communications_body_trgm ON public.debtverge_communications USING gin (body extensions.gin_trgm_ops);

CREATE TABLE IF NOT EXISTS public.dv_comms_exports (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL, case_id uuid NOT NULL, thread_id uuid NOT NULL, user_id uuid NOT NULL,
  include_notes boolean NOT NULL DEFAULT false, message_count int NOT NULL DEFAULT 0, created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS dv_comms_exports_case_idx ON public.dv_comms_exports (case_id, created_at DESC);
ALTER TABLE public.dv_comms_exports ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.dv_comms_exports FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.dv_comms_exports TO service_role;
DROP POLICY IF EXISTS deny_all_clients ON public.dv_comms_exports;
CREATE POLICY deny_all_clients ON public.dv_comms_exports AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false);
DROP TRIGGER IF EXISTS trg_no_delete ON public.dv_comms_exports;
CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.dv_comms_exports FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete();

CREATE OR REPLACE FUNCTION public.dv_comms_search(p_query text, p_limit int DEFAULT 30) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'extensions', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); q text := btrim(coalesce(p_query, '')); pat text; lim int := least(greatest(coalesce(p_limit, 30), 1), 50);
BEGIN
  IF length(q) < 3 OR length(q) > 100 THEN RAISE EXCEPTION 'search for 3 to 100 characters' USING ERRCODE = '22023'; END IF;
  pat := '%' || replace(replace(replace(q, '\', '\\'), '%', '\%'), '_', '\_') || '%';
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('thread_id', r.thread_id, 'case_id', r.case_id, 'case_number', r.case_number, 'client', r.debtor_name,
      'channel', r.channel, 'direction', r.direction, 'at', r.created_at,
      'snippet', CASE WHEN position(lower(q) in lower(coalesce(r.body, ''))) > 0
                      THEN (CASE WHEN position(lower(q) in lower(r.body)) > 60 THEN '…' ELSE '' END) ||
                           substr(r.body, greatest(position(lower(q) in lower(r.body)) - 60, 1), 160) || (CASE WHEN length(r.body) > position(lower(q) in lower(r.body)) + 100 THEN '…' ELSE '' END)
                      ELSE left(coalesce(r.subject, ''), 160) END) ORDER BY r.created_at DESC)
    FROM (SELECT * FROM (SELECT c.thread_id, c.case_id, d.case_number, d.debtor_name, c.channel, c.direction, c.created_at, c.body, c.subject
                           FROM debtverge_communications c JOIN debt_cases d ON d.id = c.case_id
                          WHERE d.organization_id = o AND d.deleted_at IS NULL AND c.deleted_at IS NULL AND c.thread_id IS NOT NULL
                            AND (c.body ILIKE pat ESCAPE '\' OR c.subject ILIKE pat ESCAPE '\')
                          ORDER BY c.created_at DESC LIMIT 300) cand
           WHERE dv_can_read_case(cand.case_id) ORDER BY cand.created_at DESC LIMIT lim) r), '[]'::jsonb);
END $$;

-- a plain transcript of one conversation, for the person to download. Recorded each time.
CREATE OR REPLACE FUNCTION public.dv_comms_transcript(p_case uuid, p_thread uuid, p_include_notes boolean DEFAULT false) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); msgs jsonb; n int; cn text; dn text;
BEGIN
  SELECT case_number, debtor_name INTO cn, dn FROM debt_cases WHERE id = p_case AND organization_id = o AND deleted_at IS NULL;
  IF cn IS NULL OR NOT dv_can_read_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_thread IS NULL OR NOT EXISTS (SELECT 1 FROM debtverge_communications WHERE thread_id = p_thread AND case_id = p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT coalesce(jsonb_agg(jsonb_build_object('at', c.created_at, 'who', CASE WHEN c.channel = 'internal_note' THEN 'Private note' WHEN c.direction = 'inbound' THEN 'Client' ELSE coalesce(nullif(btrim(c.agent_name), ''), 'Adviser') END,
        'channel', c.channel, 'subject', c.subject, 'body', c.body, 'status', c.status) ORDER BY c.created_at), '[]'::jsonb), count(*) INTO msgs, n
    FROM debtverge_communications c
   WHERE c.thread_id = p_thread AND c.case_id = p_case AND c.deleted_at IS NULL AND (c.channel <> 'internal_note' OR coalesce(p_include_notes, false));
  INSERT INTO dv_comms_exports (organization_id, case_id, thread_id, user_id, include_notes, message_count) VALUES (o, p_case, p_thread, auth.uid(), coalesce(p_include_notes, false), n);
  RETURN jsonb_build_object('case_number', cn, 'client', dn, 'exported_at', now(), 'include_notes', coalesce(p_include_notes, false), 'messages', msgs);
END $$;

DO $g$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['dv_comms_search(text,int)','dv_comms_transcript(uuid,uuid,boolean)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $g$;
