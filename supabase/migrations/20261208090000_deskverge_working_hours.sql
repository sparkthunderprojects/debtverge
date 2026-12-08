-- DeskVerge: working hours. Reply targets count only the hours the team works (when switched on).
ALTER TABLE public.desk_settings
  ADD COLUMN IF NOT EXISTS hours_on boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS hours_tz text NOT NULL DEFAULT 'Europe/London',
  ADD COLUMN IF NOT EXISTS hours_start integer NOT NULL DEFAULT 9 CHECK (hours_start BETWEEN 0 AND 23),
  ADD COLUMN IF NOT EXISTS hours_end integer NOT NULL DEFAULT 17 CHECK (hours_end BETWEEN 1 AND 24),
  ADD COLUMN IF NOT EXISTS hours_days integer[] NOT NULL DEFAULT '{1,2,3,4,5}';

CREATE OR REPLACE FUNCTION public.desk_work_deadline(p_org uuid, p_start timestamptz, p_hours numeric) RETURNS timestamptz
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE s desk_settings; l timestamp; rem numeric := p_hours; ds timestamp; de timestamp; avail numeric; n int := 0;
BEGIN
  SELECT * INTO s FROM desk_settings WHERE organization_id = p_org;
  IF NOT FOUND OR NOT s.hours_on OR s.hours_end <= s.hours_start OR coalesce(array_length(s.hours_days, 1), 0) = 0 THEN
    RETURN p_start + make_interval(secs => p_hours * 3600);
  END IF;
  l := p_start AT TIME ZONE s.hours_tz;
  WHILE n < 800 LOOP
    n := n + 1;
    IF extract(isodow FROM l)::int = ANY (s.hours_days) THEN
      ds := date_trunc('day', l) + make_interval(hours => s.hours_start);
      de := date_trunc('day', l) + make_interval(hours => s.hours_end);
      IF l < ds THEN l := ds; END IF;
      IF l < de THEN
        avail := extract(epoch FROM (de - l)) / 3600;
        IF rem <= avail THEN RETURN (l + make_interval(secs => rem * 3600)) AT TIME ZONE s.hours_tz; END IF;
        rem := rem - avail;
      END IF;
    END IF;
    l := date_trunc('day', l) + interval '1 day';
  END LOOP;
  RETURN p_start + make_interval(secs => p_hours * 3600);
END $$;
REVOKE ALL ON FUNCTION public.desk_work_deadline(uuid, timestamptz, numeric) FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.desk_sla_due(p_ids uuid[]) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); h jsonb := desk_sla_get();
BEGIN
  RETURN coalesce((SELECT jsonb_object_agg(t.id::text, desk_work_deadline(o, t.created_at, (h->>t.priority)::numeric))
    FROM desk_tickets t WHERE t.organization_id = o AND t.id = ANY (p_ids[1:100]) AND t.first_response_at IS NULL
      AND desk_status_category(o, t.status_key) IS DISTINCT FROM 'solved'), '{}'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_hours_get() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); s desk_settings;
BEGIN
  SELECT * INTO s FROM desk_settings WHERE organization_id = o;
  IF NOT FOUND THEN RETURN jsonb_build_object('on', false, 'tz', 'Europe/London', 'start', 9, 'end', 17, 'days', jsonb_build_array(1,2,3,4,5)); END IF;
  RETURN jsonb_build_object('on', s.hours_on, 'tz', s.hours_tz, 'start', s.hours_start, 'end', s.hours_end, 'days', to_jsonb(s.hours_days));
END $$;

CREATE OR REPLACE FUNCTION public.desk_hours_save(p_on boolean, p_tz text, p_start int, p_end int, p_days int[]) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage');
BEGIN
  IF p_tz IS NULL OR NOT EXISTS (SELECT 1 FROM pg_timezone_names WHERE name = p_tz) THEN RAISE EXCEPTION 'choose a valid time zone, such as Europe/London' USING ERRCODE = '22023'; END IF;
  IF p_start IS NULL OR p_end IS NULL OR p_start < 0 OR p_start > 23 OR p_end < 1 OR p_end > 24 OR p_end <= p_start THEN RAISE EXCEPTION 'closing time must be after opening time' USING ERRCODE = '22023'; END IF;
  IF p_days IS NULL OR coalesce(array_length(p_days, 1), 0) = 0 OR EXISTS (SELECT 1 FROM unnest(p_days) d WHERE d < 1 OR d > 7) THEN RAISE EXCEPTION 'choose at least one working day' USING ERRCODE = '22023'; END IF;
  INSERT INTO desk_settings (organization_id, hours_on, hours_tz, hours_start, hours_end, hours_days)
  VALUES (o, coalesce(p_on, false), p_tz, p_start, p_end, (SELECT array_agg(DISTINCT d ORDER BY d) FROM unnest(p_days) d))
  ON CONFLICT (organization_id) DO UPDATE SET hours_on = EXCLUDED.hours_on, hours_tz = EXCLUDED.hours_tz, hours_start = EXCLUDED.hours_start, hours_end = EXCLUDED.hours_end, hours_days = EXCLUDED.hours_days, updated_at = now();
END $$;
REVOKE ALL ON FUNCTION public.desk_hours_get(), public.desk_hours_save(boolean, text, int, int, int[]) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.desk_hours_get(), public.desk_hours_save(boolean, text, int, int, int[]) TO authenticated;

CREATE OR REPLACE FUNCTION public.desk_run_timers() RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE r record; k text; woke int := 0; closed int := 0; escalated int := 0; nxt text;
BEGIN
  FOR r IN SELECT id, organization_id FROM desk_tickets WHERE snooze_until IS NOT NULL AND snooze_until <= now() LOOP
    SELECT x->>'key' INTO k FROM jsonb_array_elements(desk_statuses_for(r.organization_id)) x WHERE x->>'category' = 'open' AND (x->>'is_active')::boolean LIMIT 1;
    UPDATE desk_tickets SET status_key = coalesce(k, status_key), snooze_until = NULL, updated_at = now() WHERE id = r.id;
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery) VALUES (r.organization_id, r.id, 'system', 'Automation', 'Snooze ended, ticket is open again', 'saved');
    woke := woke + 1;
  END LOOP;
  FOR r IN SELECT t.id, t.organization_id FROM desk_tickets t JOIN desk_settings s ON s.organization_id = t.organization_id
            WHERE s.auto_close_days > 0 AND t.status_key = 'solved' AND t.solved_at < now() - make_interval(days => s.auto_close_days)
              AND EXISTS (SELECT 1 FROM jsonb_array_elements(desk_statuses_for(t.organization_id)) x WHERE x->>'key' = 'closed' AND (x->>'is_active')::boolean) LOOP
    UPDATE desk_tickets SET status_key = 'closed', updated_at = now() WHERE id = r.id;
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery) VALUES (r.organization_id, r.id, 'system', 'Automation', 'Closed automatically after being solved', 'saved');
    closed := closed + 1;
  END LOOP;
  FOR r IN SELECT t.id, t.organization_id, t.priority FROM desk_tickets t JOIN desk_settings s ON s.organization_id = t.organization_id
            WHERE s.escalate_overdue AND t.first_response_at IS NULL AND t.priority <> 'urgent' AND NOT ('escalated' = ANY (t.tags))
              AND desk_status_category(t.organization_id, t.status_key) IS DISTINCT FROM 'solved'
              AND desk_work_deadline(t.organization_id, t.created_at, (s.sla_hours->>t.priority)::numeric) < now() LOOP
    nxt := CASE r.priority WHEN 'low' THEN 'normal' WHEN 'normal' THEN 'high' ELSE 'urgent' END;
    UPDATE desk_tickets SET priority = nxt, tags = (array_append(tags, 'escalated'))[1:10], updated_at = now() WHERE id = r.id;
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery) VALUES (r.organization_id, r.id, 'system', 'Automation', 'Escalated to ' || nxt || ': first reply is overdue', 'saved');
    escalated := escalated + 1;
  END LOOP;
  RETURN jsonb_build_object('woke', woke, 'closed', closed, 'escalated', escalated);
END $$;
REVOKE ALL ON FUNCTION public.desk_run_timers() FROM PUBLIC, anon, authenticated;
