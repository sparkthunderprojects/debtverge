-- Custom fields: a firm defines extra details to record on a conversation (target "thread") or on the client's case (target "case"),
-- such as priority, category, preferred language or best time to call. Managers define the fields; advisers with edit rights on the case fill them in.
CREATE TABLE IF NOT EXISTS public.dv_custom_fields (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL,
  target text NOT NULL CHECK (target IN ('thread','case')),
  key text NOT NULL CHECK (key ~ '^[a-z][a-z0-9_]{1,30}$'), label text NOT NULL CHECK (length(btrim(label)) BETWEEN 2 AND 40),
  field_type text NOT NULL CHECK (field_type IN ('text','longtext','number','date','dropdown','checkbox')),
  options jsonb NOT NULL DEFAULT '[]'::jsonb CHECK (jsonb_typeof(options) = 'array' AND jsonb_array_length(options) <= 20),
  sort_order int NOT NULL DEFAULT 0, is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(), UNIQUE (organization_id, target, key));
CREATE TABLE IF NOT EXISTS public.dv_custom_field_values (
  field_id uuid NOT NULL REFERENCES public.dv_custom_fields(id), target_id uuid NOT NULL, organization_id uuid NOT NULL, case_id uuid NOT NULL,
  value text NOT NULL DEFAULT '' CHECK (length(value) <= 1000), updated_by uuid, updated_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (field_id, target_id));
CREATE INDEX IF NOT EXISTS dv_custom_field_values_case_idx ON public.dv_custom_field_values (case_id);

DO $t$ DECLARE tbl text; BEGIN
  FOREACH tbl IN ARRAY ARRAY['dv_custom_fields','dv_custom_field_values'] LOOP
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

CREATE OR REPLACE FUNCTION public.dv_field_list() RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate();
BEGIN
  RETURN jsonb_build_object('can_edit', dv_is_manager(o), 'fields', coalesce((SELECT jsonb_agg(jsonb_build_object('id', f.id, 'target', f.target, 'key', f.key, 'label', f.label,
    'field_type', f.field_type, 'options', f.options, 'is_active', f.is_active) ORDER BY f.target, f.sort_order, f.label)
    FROM dv_custom_fields f WHERE f.organization_id = o AND (f.is_active OR dv_is_manager(o))), '[]'::jsonb));
END $$;

-- manager: replace the firm's field list. A field is never removed (its recorded values stay), only switched off.
CREATE OR REPLACE FUNCTION public.dv_field_save(p_fields jsonb) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); e jsonb; k text; lbl text; tg text; ty text; opts jsonb; n int := 0; seen text[] := '{}'; ident text; opt jsonb;
BEGIN
  IF NOT dv_is_manager(o) THEN RAISE EXCEPTION 'only a manager can change the custom fields' USING ERRCODE = '42501'; END IF;
  IF p_fields IS NULL OR jsonb_typeof(p_fields) <> 'array' OR jsonb_array_length(p_fields) > 30 THEN RAISE EXCEPTION 'a firm can have up to 30 custom fields' USING ERRCODE = '22023'; END IF;
  PERFORM pg_advisory_xact_lock(hashtext('dv_custom_fields:' || o::text));
  FOR e IN SELECT value FROM jsonb_array_elements(p_fields) LOOP
    IF jsonb_typeof(e) <> 'object' THEN RAISE EXCEPTION 'fields are malformed' USING ERRCODE = '22023'; END IF;
    lbl := btrim(coalesce(e->>'label','')); tg := e->>'target'; ty := e->>'field_type'; k := e->>'key'; opts := coalesce(e->'options', '[]'::jsonb);
    IF length(lbl) NOT BETWEEN 2 AND 40 THEN RAISE EXCEPTION 'each field needs a name of 2 to 40 characters' USING ERRCODE = '22023'; END IF;
    IF tg NOT IN ('thread','case') THEN RAISE EXCEPTION 'a field belongs to a conversation or a client' USING ERRCODE = '22023'; END IF;
    IF ty NOT IN ('text','longtext','number','date','dropdown','checkbox') THEN RAISE EXCEPTION 'unknown field type' USING ERRCODE = '22023'; END IF;
    IF jsonb_typeof(opts) <> 'array' OR jsonb_array_length(opts) > 20 THEN RAISE EXCEPTION 'a dropdown can have up to 20 choices' USING ERRCODE = '22023'; END IF;
    FOR opt IN SELECT value FROM jsonb_array_elements(opts) LOOP
      IF jsonb_typeof(opt) <> 'string' OR length(btrim(opt #>> '{}')) NOT BETWEEN 1 AND 40 THEN RAISE EXCEPTION 'each choice is 1 to 40 characters' USING ERRCODE = '22023'; END IF;
    END LOOP;
    IF ty = 'dropdown' AND jsonb_array_length(opts) = 0 THEN RAISE EXCEPTION 'a dropdown needs at least one choice' USING ERRCODE = '22023'; END IF;
    IF ty <> 'dropdown' THEN opts := '[]'::jsonb; END IF;
    IF k IS NULL OR k !~ '^[a-z][a-z0-9_]{1,30}$' THEN k := 'f_' || translate(substr(md5(gen_random_uuid()::text), 1, 8), '0123456789', 'ghijklmnop'); END IF;
    ident := tg || ':' || k;
    IF ident = ANY (seen) THEN RAISE EXCEPTION 'two fields share the same key' USING ERRCODE = '22023'; END IF;
    seen := seen || ident; n := n + 1;
    -- the type of a field already in use cannot change, or its recorded values would stop making sense
    IF EXISTS (SELECT 1 FROM dv_custom_fields WHERE organization_id = o AND target = tg AND key = k AND field_type <> ty)
       AND EXISTS (SELECT 1 FROM dv_custom_field_values v JOIN dv_custom_fields f ON f.id = v.field_id WHERE f.organization_id = o AND f.target = tg AND f.key = k) THEN
      RAISE EXCEPTION 'a field with recorded values cannot change type; switch it off and add a new one' USING ERRCODE = '22023'; END IF;
    INSERT INTO dv_custom_fields (organization_id, target, key, label, field_type, options, sort_order, is_active) VALUES (o, tg, k, lbl, ty, opts, n, coalesce((e->>'is_active')::boolean, true))
      ON CONFLICT (organization_id, target, key) DO UPDATE SET label = EXCLUDED.label, field_type = EXCLUDED.field_type, options = EXCLUDED.options, sort_order = EXCLUDED.sort_order, is_active = EXCLUDED.is_active, updated_at = now();
  END LOOP;
  UPDATE dv_custom_fields SET is_active = false, updated_at = now() WHERE organization_id = o AND is_active AND NOT ((target || ':' || key) = ANY (seen));
END $$;

-- the recorded values on one conversation and its client, as { field_id: value }
CREATE OR REPLACE FUNCTION public.dv_field_values_get(p_thread uuid, p_case uuid) RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate();
BEGIN
  IF NOT EXISTS (SELECT 1 FROM debt_cases WHERE id = p_case AND organization_id = o AND deleted_at IS NULL) OR NOT dv_can_read_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  RETURN coalesce((SELECT jsonb_object_agg(v.field_id::text, v.value) FROM dv_custom_field_values v
    WHERE v.organization_id = o AND v.case_id = p_case AND v.target_id IN (p_case, p_thread)), '{}'::jsonb);
END $$;

-- record one value. Empty clears it. The value is checked against the field's type.
CREATE OR REPLACE FUNCTION public.dv_field_value_set(p_field uuid, p_thread uuid, p_case uuid, p_value text) RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := dv_reply_gate(); f dv_custom_fields%ROWTYPE; v text := btrim(coalesce(p_value, '')); tid uuid;
BEGIN
  IF NOT EXISTS (SELECT 1 FROM debt_cases WHERE id = p_case AND organization_id = o AND deleted_at IS NULL) OR NOT dv_can_edit_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  SELECT * INTO f FROM dv_custom_fields WHERE id = p_field AND organization_id = o AND is_active;
  IF NOT FOUND THEN RAISE EXCEPTION 'that field is not available' USING ERRCODE = '22023'; END IF;
  IF f.target = 'thread' THEN
    IF p_thread IS NULL OR NOT EXISTS (SELECT 1 FROM debtverge_communications WHERE thread_id = p_thread AND case_id = p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
    tid := p_thread;
  ELSE tid := p_case; END IF;
  IF v <> '' THEN
    IF f.field_type = 'text' AND length(v) > 200 THEN RAISE EXCEPTION 'up to 200 characters' USING ERRCODE = '22023'; END IF;
    IF f.field_type = 'longtext' AND length(v) > 1000 THEN RAISE EXCEPTION 'up to 1000 characters' USING ERRCODE = '22023'; END IF;
    IF f.field_type = 'number' AND v !~ '^-?[0-9]{1,12}(\.[0-9]{1,4})?$' THEN RAISE EXCEPTION 'enter a number' USING ERRCODE = '22023'; END IF;
    IF f.field_type = 'date' THEN
      IF v !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' THEN RAISE EXCEPTION 'enter a date as YYYY-MM-DD' USING ERRCODE = '22023'; END IF;
      PERFORM v::date;
    END IF;
    IF f.field_type = 'checkbox' AND v NOT IN ('true','false') THEN RAISE EXCEPTION 'a checkbox is true or false' USING ERRCODE = '22023'; END IF;
    IF f.field_type = 'dropdown' AND NOT (f.options ? v) THEN RAISE EXCEPTION 'choose one of the listed options' USING ERRCODE = '22023'; END IF;
  END IF;
  INSERT INTO dv_custom_field_values (field_id, target_id, organization_id, case_id, value, updated_by) VALUES (f.id, tid, o, p_case, v, auth.uid())
    ON CONFLICT (field_id, target_id) DO UPDATE SET value = EXCLUDED.value, updated_by = auth.uid(), updated_at = now();
END $$;

DO $g$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['dv_field_list()','dv_field_save(jsonb)','dv_field_values_get(uuid,uuid)','dv_field_value_set(uuid,uuid,uuid,text)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated', f);
  END LOOP;
END $g$;
