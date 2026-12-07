-- Thread labels: a status and tags on a conversation thread, so a team can see at a glance what a thread is waiting on.
-- Statuses are the firm's own list (managers edit it; a built-in list is used until they do). Tags are free labels.
-- A thread belongs to a case, so who may read or change its labels follows case access, including restricted cases.
CREATE TABLE IF NOT EXISTS public.dv_thread_statuses (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL,
  key text NOT NULL CHECK (key ~ '^[a-z][a-z0-9_]{1,30}$'), label text NOT NULL CHECK (length(btrim(label)) BETWEEN 2 AND 40),
  tone text NOT NULL DEFAULT 'slate' CHECK (tone IN ('slate','blue','amber','rose','emerald','violet')),
  sort_order int NOT NULL DEFAULT 0, is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), UNIQUE (organization_id, key));
CREATE TABLE IF NOT EXISTS public.dv_thread_labels (
  organization_id uuid NOT NULL, thread_id uuid NOT NULL, case_id uuid NOT NULL,
  status_key text CHECK (status_key IS NULL OR status_key ~ '^[a-z][a-z0-9_]{1,30}$'),
  tags text[] NOT NULL DEFAULT '{}' CHECK (cardinality(tags) <= 10),
  updated_by uuid, updated_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (organization_id, thread_id));
CREATE INDEX IF NOT EXISTS dv_thread_labels_case_idx ON public.dv_thread_labels (case_id);

DO $t$ DECLARE tbl text; BEGIN
  FOREACH tbl IN ARRAY ARRAY['dv_thread_statuses','dv_thread_labels'] LOOP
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

-- the statuses in force for a firm: its own active list, or the built-in list when it has set none
CREATE OR REPLACE FUNCTION public.dv_thread_statuses_for(p_org uuid) RETURNS jsonb LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT CASE WHEN EXISTS (SELECT 1 FROM dv_thread_statuses WHERE organization_id = p_org)
    THEN (SELECT coalesce(jsonb_agg(jsonb_build_object('key', s.key, 'label', s.label, 'tone', s.tone, 'is_active', s.is_active) ORDER BY s.sort_order, s.label), '[]'::jsonb) FROM dv_thread_statuses s WHERE s.organization_id = p_org)
    ELSE jsonb_build_array(
      jsonb_build_object('key','open','label','Open','tone','blue','is_active',true),
      jsonb_build_object('key','waiting_on_client','label','Waiting on client','tone','amber','is_active',true),
      jsonb_build_object('key','waiting_on_creditor','label','Waiting on creditor','tone','violet','is_active',true),
      jsonb_build_object('key','escalated','label','Escalated','tone','rose','is_active',true),
      jsonb_build_object('key','resolved','label','Resolved','tone','emerald','is_active',true)) END;
$$;
REVOKE ALL ON FUNCTION public.dv_thread_statuses_for(uuid) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.dv_thread_statuses_for(uuid) TO service_role;

CREATE OR REPLACE FUNCTION public.dv_thread_status_list() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate();
BEGIN
  RETURN jsonb_build_object('statuses', dv_thread_statuses_for(o), 'can_edit', dv_is_manager(o),
    'is_default', NOT EXISTS (SELECT 1 FROM dv_thread_statuses WHERE organization_id = o));
END $$;

-- manager: replace the firm's list. A status already in use is never removed, only switched off (is_active false).
CREATE OR REPLACE FUNCTION public.dv_thread_status_save(p_statuses jsonb) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); e jsonb; k text; lbl text; tn text; n int := 0; seen text[] := '{}';
BEGIN
  IF NOT dv_is_manager(o) THEN RAISE EXCEPTION 'only a manager can change the status list' USING ERRCODE = '42501'; END IF;
  IF p_statuses IS NULL OR jsonb_typeof(p_statuses) <> 'array' OR jsonb_array_length(p_statuses) NOT BETWEEN 1 AND 20 THEN RAISE EXCEPTION 'a firm needs 1 to 20 statuses' USING ERRCODE = '22023'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('dv_thread_status:' || o::text));
  FOR e IN SELECT value FROM jsonb_array_elements(p_statuses) LOOP
    IF jsonb_typeof(e) <> 'object' THEN RAISE EXCEPTION 'statuses are malformed' USING ERRCODE = '22023'; END IF;
    lbl := btrim(coalesce(e->>'label','')); tn := coalesce(e->>'tone','slate'); k := e->>'key';
    IF length(lbl) NOT BETWEEN 2 AND 40 THEN RAISE EXCEPTION 'each status needs a name of 2 to 40 characters' USING ERRCODE = '22023'; END IF;
    IF tn NOT IN ('slate','blue','amber','rose','emerald','violet') THEN RAISE EXCEPTION 'unknown colour %', tn USING ERRCODE = '22023'; END IF;
    IF k IS NULL OR k !~ '^[a-z][a-z0-9_]{1,30}$' THEN k := 's_' || translate(substr(md5(gen_random_uuid()::text), 1, 8), '0123456789', 'ghijklmnop'); END IF;
    IF k = ANY (seen) THEN RAISE EXCEPTION 'two statuses share the same key' USING ERRCODE = '22023'; END IF;
    seen := seen || k; n := n + 1;
    INSERT INTO dv_thread_statuses (organization_id, key, label, tone, sort_order, is_active) VALUES (o, k, lbl, tn, n, coalesce((e->>'is_active')::boolean, true))
      ON CONFLICT (organization_id, key) DO UPDATE SET label = EXCLUDED.label, tone = EXCLUDED.tone, sort_order = EXCLUDED.sort_order, is_active = EXCLUDED.is_active, updated_at = now();
  END LOOP;
  -- anything left out of the new list is switched off, not removed
  UPDATE dv_thread_statuses SET is_active = false, updated_at = now() WHERE organization_id = o AND NOT (key = ANY (seen)) AND is_active;
END $$;

-- labels for every thread the caller can read (status and tags), for the queue
CREATE OR REPLACE FUNCTION public.dv_thread_labels_list() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate();
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('thread_id', l.thread_id, 'status', l.status_key, 'tags', to_jsonb(l.tags)))
    FROM dv_thread_labels l WHERE l.organization_id = o AND dv_can_read_case(l.case_id)), '[]'::jsonb);
END $$;

-- set a thread's status and tags (needs edit rights on the case). Tags are tidied to lower case, de-duplicated, up to 10.
CREATE OR REPLACE FUNCTION public.dv_thread_label_set(p_thread uuid, p_status text, p_tags text[]) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); cid uuid; clean text[] := '{}'; t text;
BEGIN
  SELECT c.case_id INTO cid FROM debtverge_communications c JOIN debt_cases d ON d.id = c.case_id
    WHERE c.thread_id = p_thread AND d.organization_id = o AND d.deleted_at IS NULL LIMIT 1;
  IF cid IS NULL OR NOT dv_can_edit_case(cid) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_status IS NOT NULL AND NOT EXISTS (SELECT 1 FROM jsonb_array_elements(dv_thread_statuses_for(o)) s WHERE s->>'key' = p_status AND (s->>'is_active')::boolean) THEN
    RAISE EXCEPTION 'that status is not available' USING ERRCODE = '22023'; END IF;
  FOREACH t IN ARRAY coalesce(p_tags, '{}') LOOP
    t := lower(btrim(t));
    IF t = '' THEN CONTINUE; END IF;
    IF length(t) > 30 OR t !~ '^[a-z0-9][a-z0-9 _-]*$' THEN RAISE EXCEPTION 'tags use letters, numbers, spaces, - and _ (up to 30 characters)' USING ERRCODE = '22023'; END IF;
    IF NOT (t = ANY (clean)) THEN clean := clean || t; END IF;
  END LOOP;
  IF cardinality(clean) > 10 THEN RAISE EXCEPTION 'a thread can have up to 10 tags' USING ERRCODE = '22023'; END IF;
  INSERT INTO dv_thread_labels (organization_id, thread_id, case_id, status_key, tags, updated_by) VALUES (o, p_thread, cid, p_status, clean, auth.uid())
    ON CONFLICT (organization_id, thread_id) DO UPDATE SET status_key = EXCLUDED.status_key, tags = EXCLUDED.tags, updated_by = auth.uid(), updated_at = now();
END $$;

DO $g$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['dv_thread_status_list()','dv_thread_status_save(jsonb)','dv_thread_labels_list()','dv_thread_label_set(uuid,text,text[])'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $g$;
