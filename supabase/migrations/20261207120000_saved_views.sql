-- Saved views: a named filter over the team inbox (ALL or ANY of a set of conditions), personal or firm-wide, pinned or not.
-- The definition is stored and checked here; the inbox applies it to the threads it already holds, so counts and switching are instant.
CREATE TABLE IF NOT EXISTS public.dv_saved_views (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL, owner_id uuid,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 40),
  match text NOT NULL DEFAULT 'all' CHECK (match IN ('all','any')),
  rules jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(rules) = 'array' AND jsonb_array_length(rules) <= 10),
  pinned boolean NOT NULL DEFAULT false, sort_order int NOT NULL DEFAULT 0, is_active boolean NOT NULL DEFAULT true,
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());
CREATE INDEX IF NOT EXISTS dv_saved_views_org_idx ON public.dv_saved_views (organization_id, is_active);

ALTER TABLE public.dv_saved_views ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.dv_saved_views FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.dv_saved_views TO service_role;
DROP POLICY IF EXISTS deny_all_clients ON public.dv_saved_views;
CREATE POLICY deny_all_clients ON public.dv_saved_views AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false);
DROP TRIGGER IF EXISTS trg_no_delete ON public.dv_saved_views;
CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.dv_saved_views FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete();
DROP TRIGGER IF EXISTS trg_audit_row ON public.dv_saved_views;
CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.dv_saved_views FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row();

-- check one view definition; raises 22023 for anything outside the allowed fields
CREATE OR REPLACE FUNCTION public.dv_view_rules_check(p_rules jsonb) RETURNS void LANGUAGE plpgsql IMMUTABLE SET search_path TO 'public', 'pg_temp' AS $$
DECLARE r jsonb; f text; op text; v text;
BEGIN
  IF p_rules IS NULL OR jsonb_typeof(p_rules) <> 'array' OR jsonb_array_length(p_rules) > 10 THEN RAISE EXCEPTION 'a view can have up to 10 conditions' USING ERRCODE = '22023'; END IF;
  FOR r IN SELECT value FROM jsonb_array_elements(p_rules) LOOP
    IF jsonb_typeof(r) <> 'object' THEN RAISE EXCEPTION 'conditions are malformed' USING ERRCODE = '22023'; END IF;
    f := r->>'field'; op := r->>'op'; v := r->>'value';
    IF f = 'status' AND op IN ('is','is_not') AND v ~ '^(none|[a-z][a-z0-9_]{1,30})$' THEN NULL;
    ELSIF f = 'channel' AND op IN ('is','is_not') AND v IN ('email','sms','whatsapp','internal_note') THEN NULL;
    ELSIF f = 'tag' AND op IN ('has','has_not') AND v ~ '^[a-z0-9][a-z0-9 _-]{0,29}$' THEN NULL;
    ELSIF f = 'assignee' AND op IN ('me','unassigned','assigned','not_me') THEN NULL;
    ELSIF f = 'hours_since_update' AND op IN ('more_than','less_than') AND v ~ '^[0-9]{1,4}$' THEN NULL;
    ELSIF f IN ('vulnerable','unread','closed') AND op IN ('yes','no') THEN NULL;
    ELSE RAISE EXCEPTION 'a condition is not valid: %', coalesce(f, '?') USING ERRCODE = '22023'; END IF;
  END LOOP;
END $$;

CREATE OR REPLACE FUNCTION public.dv_view_list() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate();
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', v.id, 'name', v.name, 'match', v.match, 'rules', v.rules, 'pinned', v.pinned,
      'sort_order', v.sort_order, 'shared', v.owner_id IS NULL, 'mine', coalesce(v.owner_id = auth.uid(), false),
      'can_edit', coalesce(v.owner_id = auth.uid(), false) OR (v.owner_id IS NULL AND dv_is_manager(o))) ORDER BY v.sort_order, v.name)
    FROM dv_saved_views v WHERE v.organization_id = o AND v.is_active AND (v.owner_id IS NULL OR v.owner_id = auth.uid())), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.dv_view_save(p_id uuid, p_name text, p_match text, p_rules jsonb, p_pinned boolean, p_shared boolean, p_sort int) RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); nm text := btrim(coalesce(p_name,'')); rid uuid; ex dv_saved_views%ROWTYPE;
BEGIN
  IF length(nm) NOT BETWEEN 2 AND 40 THEN RAISE EXCEPTION 'a view needs a name of 2 to 40 characters' USING ERRCODE = '22023'; END IF;
  IF p_match NOT IN ('all','any') THEN RAISE EXCEPTION 'match must be all or any' USING ERRCODE = '22023'; END IF;
  PERFORM dv_view_rules_check(p_rules);
  IF p_id IS NULL THEN
    IF coalesce(p_shared, false) AND NOT dv_is_manager(o) THEN RAISE EXCEPTION 'only a manager can share a view with the firm' USING ERRCODE = '42501'; END IF;
    INSERT INTO dv_saved_views (organization_id, owner_id, name, match, rules, pinned, sort_order, created_by)
      VALUES (o, CASE WHEN coalesce(p_shared, false) THEN NULL ELSE auth.uid() END, nm, p_match, p_rules, coalesce(p_pinned, false), coalesce(p_sort, 0), auth.uid()) RETURNING id INTO rid;
    RETURN rid;
  END IF;
  SELECT * INTO ex FROM dv_saved_views WHERE id = p_id AND organization_id = o AND is_active;
  IF NOT FOUND OR NOT (coalesce(ex.owner_id = auth.uid(), false) OR (ex.owner_id IS NULL AND dv_is_manager(o))) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF coalesce(p_shared, ex.owner_id IS NULL) <> (ex.owner_id IS NULL) THEN RAISE EXCEPTION 'save it again as a new view to change who sees it' USING ERRCODE = '22023'; END IF;
  UPDATE dv_saved_views SET name = nm, match = p_match, rules = p_rules, pinned = coalesce(p_pinned, false), sort_order = coalesce(p_sort, 0), updated_at = now() WHERE id = p_id;
  RETURN p_id;
END $$;

CREATE OR REPLACE FUNCTION public.dv_view_archive(p_id uuid) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); ex dv_saved_views%ROWTYPE;
BEGIN
  SELECT * INTO ex FROM dv_saved_views WHERE id = p_id AND organization_id = o AND is_active;
  IF NOT FOUND OR NOT (coalesce(ex.owner_id = auth.uid(), false) OR (ex.owner_id IS NULL AND dv_is_manager(o))) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  UPDATE dv_saved_views SET is_active = false, updated_at = now() WHERE id = p_id;
END $$;

DO $g$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['dv_view_list()','dv_view_save(uuid,text,text,jsonb,boolean,boolean,int)','dv_view_archive(uuid)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
  REVOKE ALL ON FUNCTION public.dv_view_rules_check(jsonb) FROM PUBLIC, anon, authenticated;
  GRANT EXECUTE ON FUNCTION public.dv_view_rules_check(jsonb) TO service_role;
END $g$;
