-- Breathing Space (Debt Respite Scheme): record a moratorium against a case, track its end date, raise the tasks.
CREATE TABLE IF NOT EXISTS public.case_breathing_space (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  organization_id uuid NOT NULL REFERENCES public.organizations(id) ON DELETE CASCADE,
  case_id uuid NOT NULL REFERENCES public.debt_cases(id),
  kind text NOT NULL CHECK (kind IN ('standard','mental_health_crisis')),
  registered_on date NOT NULL CHECK (registered_on <= current_date + 1),
  starts_on date NOT NULL,
  ends_on date,
  reference text CHECK (length(reference) <= 100),
  status text NOT NULL DEFAULT 'active' CHECK (status IN ('active','ended')),
  ended_on date,
  end_reason text CHECK (end_reason IN ('expired','completed','cancelled_by_adviser','cancelled_by_creditor','client_breach','treatment_ended','entered_solution','other')),
  end_note text CHECK (length(end_note) <= 1000),
  note text CHECK (length(note) <= 1000),
  created_by uuid DEFAULT auth.uid(),
  created_at timestamptz NOT NULL DEFAULT now(),
  ended_by uuid,
  CHECK (kind <> 'standard' OR ends_on = starts_on + 59),
  CHECK (ends_on IS NULL OR ends_on >= starts_on),
  CHECK ((status = 'ended') = (ended_on IS NOT NULL))
);
CREATE UNIQUE INDEX IF NOT EXISTS uq_breathing_space_one_active ON public.case_breathing_space (case_id) WHERE status = 'active';
CREATE INDEX IF NOT EXISTS idx_breathing_space_org ON public.case_breathing_space (organization_id, status, ends_on);

ALTER TABLE public.case_breathing_space ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.case_breathing_space FROM PUBLIC, anon, authenticated;
GRANT SELECT ON public.case_breathing_space TO service_role;
CREATE POLICY deny_all_clients ON public.case_breathing_space AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false);
CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.case_breathing_space FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete();
CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.case_breathing_space FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row();

-- Start: a standard moratorium lasts 60 days beginning the day after registration. A mental health crisis one has no fixed end (set when treatment ends).
CREATE OR REPLACE FUNCTION public.dv_breathing_space_start(p_case uuid, p_kind text, p_registered_on date, p_reference text DEFAULT NULL, p_note text DEFAULT NULL)
RETURNS uuid LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE c debt_cases; st date; en date; bid uuid;
BEGIN
  SELECT * INTO c FROM debt_cases WHERE id = p_case AND deleted_at IS NULL FOR UPDATE;
  IF c.id IS NULL OR NOT dv_can_edit_case(p_case) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF p_kind NOT IN ('standard','mental_health_crisis') THEN RAISE EXCEPTION 'choose standard or mental health crisis breathing space' USING ERRCODE = '22023'; END IF;
  IF p_registered_on IS NULL OR p_registered_on > current_date THEN RAISE EXCEPTION 'the registration date cannot be in the future' USING ERRCODE = '22023'; END IF;
  IF p_registered_on < current_date - 400 THEN RAISE EXCEPTION 'that registration date is too far back' USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM case_breathing_space WHERE case_id = p_case AND status = 'active') THEN RAISE EXCEPTION 'this case already has an active breathing space' USING ERRCODE = '22023'; END IF;
  st := p_registered_on + 1;
  en := CASE WHEN p_kind = 'standard' THEN st + 59 ELSE NULL END;
  INSERT INTO case_breathing_space (organization_id, case_id, kind, registered_on, starts_on, ends_on, reference, note)
  VALUES (c.organization_id, p_case, p_kind, p_registered_on, st, en, left(nullif(btrim(coalesce(p_reference,'')),''),100), left(nullif(btrim(coalesce(p_note,'')),''),1000))
  RETURNING id INTO bid;
  INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
  VALUES (p_case, c.organization_id, 'Breathing space: confirm creditors have been notified and stop chasing', 'statutory', current_date + 1, 'open', coalesce(c.assigned_to, auth.uid()), 'auto', 'bs:' || bid || ':notify', auth.uid());
  IF en IS NOT NULL THEN
    INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
    VALUES (p_case, c.organization_id, 'Breathing space ends in 14 days: agree the solution with the client', 'statutory', greatest(en - 14, current_date), 'open', coalesce(c.assigned_to, auth.uid()), 'auto', 'bs:' || bid || ':review', auth.uid());
    INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
    VALUES (p_case, c.organization_id, 'Breathing space ends: record what happens next', 'statutory', en, 'open', coalesce(c.assigned_to, auth.uid()), 'auto', 'bs:' || bid || ':end', auth.uid());
  END IF;
  RETURN bid;
END $function$;

-- Set the end date of a mental health crisis breathing space (treatment end + 30 days)
CREATE OR REPLACE FUNCTION public.dv_breathing_space_set_end(p_id uuid, p_ends_on date)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE b case_breathing_space; c debt_cases;
BEGIN
  SELECT * INTO b FROM case_breathing_space WHERE id = p_id FOR UPDATE;
  IF b.id IS NULL OR NOT dv_can_edit_case(b.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF b.status <> 'active' OR b.kind <> 'mental_health_crisis' THEN RAISE EXCEPTION 'only an active mental health crisis breathing space has an end date to set' USING ERRCODE = '22023'; END IF;
  IF p_ends_on IS NULL OR p_ends_on < b.starts_on THEN RAISE EXCEPTION 'the end date cannot be before the start date' USING ERRCODE = '22023'; END IF;
  SELECT * INTO c FROM debt_cases WHERE id = b.case_id;
  UPDATE case_breathing_space SET ends_on = p_ends_on WHERE id = p_id;
  UPDATE case_tasks SET status = 'cancelled' WHERE case_id = b.case_id AND auto_key IN ('bs:' || p_id || ':review','bs:' || p_id || ':end') AND status = 'open';
  INSERT INTO case_tasks (case_id, organization_id, title, kind, due_date, status, assigned_to, source, auto_key, created_by)
  VALUES (b.case_id, b.organization_id, 'Breathing space ends in 14 days: agree the solution with the client', 'statutory', greatest(p_ends_on - 14, current_date), 'open', coalesce(c.assigned_to, auth.uid()), 'auto', 'bs:' || p_id || ':review2', auth.uid()),
         (b.case_id, b.organization_id, 'Breathing space ends: record what happens next', 'statutory', p_ends_on, 'open', coalesce(c.assigned_to, auth.uid()), 'auto', 'bs:' || p_id || ':end2', auth.uid())
  ON CONFLICT DO NOTHING;
END $function$;

CREATE OR REPLACE FUNCTION public.dv_breathing_space_end(p_id uuid, p_reason text, p_note text DEFAULT NULL, p_ended_on date DEFAULT NULL)
RETURNS void LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $function$
DECLARE b case_breathing_space; d date := coalesce(p_ended_on, current_date);
BEGIN
  SELECT * INTO b FROM case_breathing_space WHERE id = p_id FOR UPDATE;
  IF b.id IS NULL OR NOT dv_can_edit_case(b.case_id) THEN RAISE EXCEPTION 'not allowed' USING ERRCODE = '42501'; END IF;
  IF b.status <> 'active' THEN RAISE EXCEPTION 'this breathing space has already ended' USING ERRCODE = '22023'; END IF;
  IF p_reason NOT IN ('expired','completed','cancelled_by_adviser','cancelled_by_creditor','client_breach','treatment_ended','entered_solution','other') THEN RAISE EXCEPTION 'choose why it ended' USING ERRCODE = '22023'; END IF;
  IF p_reason = 'other' AND (p_note IS NULL OR length(btrim(p_note)) < 5) THEN RAISE EXCEPTION 'say why it ended' USING ERRCODE = '22023'; END IF;
  IF d < b.registered_on OR d > current_date THEN RAISE EXCEPTION 'the end date must be between the registration date and today' USING ERRCODE = '22023'; END IF;
  UPDATE case_breathing_space SET status = 'ended', ended_on = d, end_reason = p_reason, end_note = left(nullif(btrim(coalesce(p_note,'')),''),1000), ended_by = auth.uid() WHERE id = p_id;
  UPDATE case_tasks SET status = 'cancelled' WHERE case_id = b.case_id AND left(auto_key, length('bs:' || p_id || ':')) = 'bs:' || p_id || ':' AND status = 'open' AND auto_key NOT LIKE '%:notify';
END $function$;

CREATE OR REPLACE FUNCTION public.dv_breathing_space_for_case(p_case uuid)
RETURNS TABLE (id uuid, kind text, registered_on date, starts_on date, ends_on date, reference text, status text, ended_on date, end_reason text, end_note text, note text, days_left int)
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT b.id, b.kind, b.registered_on, b.starts_on, b.ends_on, b.reference, b.status, b.ended_on, b.end_reason, b.end_note, b.note,
         CASE WHEN b.status = 'active' AND b.ends_on IS NOT NULL THEN (b.ends_on - current_date) END
    FROM case_breathing_space b WHERE b.case_id = p_case AND dv_can_read_case(p_case) ORDER BY b.created_at DESC LIMIT 10
$$;

REVOKE ALL ON FUNCTION public.dv_breathing_space_start(uuid,text,date,text,text), public.dv_breathing_space_set_end(uuid,date), public.dv_breathing_space_end(uuid,text,text,date), public.dv_breathing_space_for_case(uuid) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.dv_breathing_space_start(uuid,text,date,text,text), public.dv_breathing_space_set_end(uuid,date), public.dv_breathing_space_end(uuid,text,text,date), public.dv_breathing_space_for_case(uuid) TO authenticated;
