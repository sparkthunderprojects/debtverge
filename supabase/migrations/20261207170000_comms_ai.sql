-- AI drafts for communications: conversation summary, suggested reply, "enhance my text".
-- Off by default for every firm; a manager switches it on. The model only ever produces a DRAFT that an adviser reads, edits and sends
-- themselves; nothing is sent automatically. What is sent to the model is limited (no email addresses, phone numbers or case reference),
-- and every use is recorded in dv_comms_ai_log without the message content.
CREATE TABLE IF NOT EXISTS public.dv_comms_ai_settings (
  organization_id uuid PRIMARY KEY, enabled boolean NOT NULL DEFAULT false, updated_by uuid, updated_at timestamptz NOT NULL DEFAULT now());
CREATE TABLE IF NOT EXISTS public.dv_comms_ai_log (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL, case_id uuid NOT NULL, thread_id uuid, user_id uuid NOT NULL,
  kind text NOT NULL CHECK (kind IN ('summary','suggest_reply','enhance')), created_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS dv_comms_ai_log_user_idx ON public.dv_comms_ai_log (user_id, created_at DESC);

DO $t$ DECLARE tbl text; BEGIN
  FOREACH tbl IN ARRAY ARRAY['dv_comms_ai_settings','dv_comms_ai_log'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', tbl);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', tbl);
    EXECUTE format('DROP POLICY IF EXISTS deny_all_clients ON public.%I', tbl);
    EXECUTE format('CREATE POLICY deny_all_clients ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false)', tbl);
    EXECUTE format('DROP TRIGGER IF EXISTS trg_no_delete ON public.%I', tbl);
    EXECUTE format('CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete()', tbl);
  END LOOP;
  DROP TRIGGER IF EXISTS trg_audit_row ON public.dv_comms_ai_settings;
  CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.dv_comms_ai_settings FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row();
END $t$;

CREATE OR REPLACE FUNCTION public.dv_comms_ai_settings_get() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate();
BEGIN
  RETURN jsonb_build_object('enabled', coalesce((SELECT enabled FROM dv_comms_ai_settings WHERE organization_id = o), false), 'can_edit', dv_is_manager(o));
END $$;

CREATE OR REPLACE FUNCTION public.dv_comms_ai_settings_set(p_enabled boolean) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate();
BEGIN
  IF NOT dv_is_manager(o) OR p_enabled IS NULL THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  INSERT INTO dv_comms_ai_settings (organization_id, enabled, updated_by) VALUES (o, p_enabled, auth.uid())
    ON CONFLICT (organization_id) DO UPDATE SET enabled = EXCLUDED.enabled, updated_by = auth.uid(), updated_at = now();
END $$;

-- Called by the edge function as the signed-in adviser. Checks everything, records the use, and returns the limited context for the model.
CREATE OR REPLACE FUNCTION public.dv_comms_ai_prepare(p_case uuid, p_thread uuid, p_kind text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); first_name text; vuln boolean; msgs jsonb := '[]'::jsonb;
BEGIN
  IF p_kind IS NULL OR p_kind NOT IN ('summary','suggest_reply','enhance') THEN RAISE EXCEPTION 'unknown kind' USING ERRCODE = '22023'; END IF;
  IF NOT coalesce((SELECT enabled FROM dv_comms_ai_settings WHERE organization_id = o), false) THEN RAISE EXCEPTION 'AI help is switched off for your firm' USING ERRCODE = '22023'; END IF;
  IF NOT EXISTS (SELECT 1 FROM debt_cases WHERE id = p_case AND organization_id = o AND deleted_at IS NULL) OR NOT dv_can_read_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_kind <> 'summary' AND NOT dv_can_edit_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_thread IS NOT NULL AND NOT EXISTS (SELECT 1 FROM debtverge_communications WHERE thread_id = p_thread AND case_id = p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_kind <> 'enhance' AND p_thread IS NULL THEN RAISE EXCEPTION 'choose a conversation' USING ERRCODE = '22023'; END IF;
  IF (SELECT count(*) FROM dv_comms_ai_log WHERE user_id = auth.uid() AND created_at > now() - interval '1 hour') >= 60 THEN RAISE EXCEPTION 'you have used AI help a lot this hour; try again later' USING ERRCODE = '54000'; END IF;
  INSERT INTO dv_comms_ai_log (organization_id, case_id, thread_id, user_id, kind) VALUES (o, p_case, p_thread, auth.uid(), p_kind);

  SELECT split_part(btrim(coalesce(debtor_name, '')), ' ', 1) INTO first_name FROM debt_cases WHERE id = p_case;
  SELECT EXISTS (SELECT 1 FROM debtverge_vulnerability_flags WHERE case_id = p_case AND deleted_at IS NULL) INTO vuln;
  IF p_kind <> 'enhance' THEN
    SELECT coalesce(jsonb_agg(jsonb_build_object('from', x.who, 'channel', x.channel, 'at', x.created_at, 'text', x.body) ORDER BY x.created_at), '[]'::jsonb) INTO msgs
      FROM (SELECT CASE WHEN c.channel = 'internal_note' THEN 'internal note' WHEN c.direction = 'inbound' THEN 'client' ELSE 'adviser' END AS who, c.channel, c.created_at,
                   left(regexp_replace(regexp_replace(coalesce(c.body, ''), '[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}', '[email removed]', 'g'), '(\+?[0-9][0-9 ()-]{8,}[0-9])', '[number removed]', 'g'), 2000) AS body
              FROM debtverge_communications c
             WHERE c.thread_id = p_thread AND c.case_id = p_case AND c.deleted_at IS NULL AND coalesce(c.status, '') <> 'failed'
               AND (c.channel <> 'internal_note' OR p_kind = 'summary')
             ORDER BY c.created_at DESC LIMIT 30) x;
  END IF;
  RETURN jsonb_build_object('first_name', nullif(first_name, ''), 'vulnerable', vuln, 'messages', msgs);
END $$;

DO $g$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['dv_comms_ai_settings_get()','dv_comms_ai_settings_set(boolean)','dv_comms_ai_prepare(uuid,uuid,text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $g$;
