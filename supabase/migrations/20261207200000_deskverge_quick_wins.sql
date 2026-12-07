/*
  DeskVerge quick wins: automation rules, service targets, saved replies of its own, bulk change,
  merge, customer detail, reports. Same lock-down as phase 1 (closed tables, gated functions, audit, no deletes).
*/

CREATE TABLE IF NOT EXISTS public.desk_settings (
  organization_id uuid PRIMARY KEY,
  sla_hours jsonb NOT NULL DEFAULT '{"urgent":1,"high":4,"normal":24,"low":72}',
  updated_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.desk_rules (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 60),
  conditions jsonb NOT NULL DEFAULT '{}', actions jsonb NOT NULL DEFAULT '{}',
  sort_order int NOT NULL DEFAULT 0, is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.desk_replies (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL, owner_id uuid,
  title text NOT NULL CHECK (length(btrim(title)) BETWEEN 2 AND 80),
  body text NOT NULL CHECK (length(btrim(body)) BETWEEN 1 AND 4000),
  is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());

DO $t$ DECLARE tbl text; BEGIN
  FOREACH tbl IN ARRAY ARRAY['desk_settings','desk_rules','desk_replies'] LOOP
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

-- ---------- automation rules: run once, on the first customer message of a new ticket ----------
CREATE OR REPLACE FUNCTION public.desk_apply_rules() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE t desk_tickets; c desk_contacts; r desk_rules; c_ jsonb; a jsonb; ok boolean; hay text; applied text[] := '{}'; kw text; tg text[];
BEGIN
  IF NEW.kind <> 'customer' THEN RETURN NEW; END IF;
  IF EXISTS (SELECT 1 FROM desk_messages m WHERE m.ticket_id = NEW.ticket_id AND m.id <> NEW.id) THEN RETURN NEW; END IF;
  SELECT * INTO t FROM desk_tickets WHERE id = NEW.ticket_id;
  SELECT * INTO c FROM desk_contacts WHERE id = t.contact_id;
  FOR r IN SELECT * FROM desk_rules WHERE organization_id = t.organization_id AND is_active ORDER BY sort_order, created_at LOOP
    c_ := r.conditions; a := r.actions; ok := true;
    IF c_ ? 'channel' AND c_->>'channel' <> t.channel THEN ok := false; END IF;
    IF c_ ? 'priority' AND c_->>'priority' <> t.priority THEN ok := false; END IF;
    IF c_ ? 'email_domain' AND lower(split_part(coalesce(c.email, ''), '@', 2)) <> lower(c_->>'email_domain') THEN ok := false; END IF;
    hay := lower(t.subject);
    IF c_ ? 'subject_contains' AND position(lower(c_->>'subject_contains') IN hay) = 0 THEN ok := false; END IF;
    IF c_ ? 'text_contains' AND position(lower(c_->>'text_contains') IN (hay || ' ' || lower(NEW.body))) = 0 THEN ok := false; END IF;
    IF ok THEN
      IF a ? 'set_priority' THEN UPDATE desk_tickets SET priority = a->>'set_priority' WHERE id = t.id; END IF;
      IF a ? 'set_group' AND EXISTS (SELECT 1 FROM desk_groups WHERE id = (a->>'set_group')::uuid AND organization_id = t.organization_id AND is_active) THEN
        UPDATE desk_tickets SET group_id = (a->>'set_group')::uuid WHERE id = t.id; END IF;
      IF a ? 'assign_to' AND EXISTS (SELECT 1 FROM organization_users WHERE organization_id = t.organization_id AND user_id = (a->>'assign_to')::uuid) THEN
        UPDATE desk_tickets SET assignee_id = (a->>'assign_to')::uuid WHERE id = t.id; END IF;
      IF a ? 'set_status' AND desk_status_category(t.organization_id, a->>'set_status') IS NOT NULL THEN
        UPDATE desk_tickets SET status_key = a->>'set_status', solved_at = CASE WHEN desk_status_category(t.organization_id, a->>'set_status') = 'solved' THEN now() ELSE NULL END WHERE id = t.id; END IF;
      IF a ? 'add_tags' THEN
        SELECT coalesce(array_agg(DISTINCT x), '{}') INTO tg FROM (SELECT unnest((SELECT tags FROM desk_tickets WHERE id = t.id)) x UNION SELECT lower(btrim(v)) FROM jsonb_array_elements_text(a->'add_tags') v WHERE btrim(v) <> '') s;
        UPDATE desk_tickets SET tags = tg[1:10] WHERE id = t.id;
      END IF;
      applied := applied || r.name;
    END IF;
  END LOOP;
  IF cardinality(applied) > 0 THEN
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery)
    VALUES (t.organization_id, t.id, 'system', 'Automation', 'Rule applied: ' || array_to_string(applied, ', '), 'saved');
  END IF;
  RETURN NEW;
END $$;
DROP TRIGGER IF EXISTS trg_desk_apply_rules ON public.desk_messages;
CREATE TRIGGER trg_desk_apply_rules AFTER INSERT ON public.desk_messages FOR EACH ROW EXECUTE FUNCTION public.desk_apply_rules();
REVOKE ALL ON FUNCTION public.desk_apply_rules() FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.desk_rules_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage');
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'name', r.name, 'conditions', r.conditions, 'actions', r.actions, 'is_active', r.is_active) ORDER BY r.sort_order, r.created_at)
    FROM desk_rules r WHERE r.organization_id = o), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_rule_save(p_id uuid, p_name text, p_conditions jsonb, p_actions jsonb, p_active boolean DEFAULT true) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage'); rid uuid; k text; ok_c text[] := ARRAY['channel','priority','email_domain','subject_contains','text_contains']; ok_a text[] := ARRAY['set_priority','set_group','assign_to','set_status','add_tags'];
BEGIN
  IF length(btrim(coalesce(p_name, ''))) < 2 OR length(btrim(p_name)) > 60 THEN RAISE EXCEPTION 'name must be 2 to 60 characters' USING ERRCODE = '22023'; END IF;
  IF jsonb_typeof(p_conditions) <> 'object' OR jsonb_typeof(p_actions) <> 'object' THEN RAISE EXCEPTION 'invalid rule' USING ERRCODE = '22023'; END IF;
  FOR k IN SELECT jsonb_object_keys(p_conditions) LOOP IF NOT k = ANY (ok_c) THEN RAISE EXCEPTION 'unknown condition %', k USING ERRCODE = '22023'; END IF; END LOOP;
  FOR k IN SELECT jsonb_object_keys(p_actions) LOOP IF NOT k = ANY (ok_a) THEN RAISE EXCEPTION 'unknown action %', k USING ERRCODE = '22023'; END IF; END LOOP;
  IF p_conditions = '{}'::jsonb THEN RAISE EXCEPTION 'add at least one condition, or the rule would apply to every ticket' USING ERRCODE = '22023'; END IF;
  IF p_actions = '{}'::jsonb THEN RAISE EXCEPTION 'add at least one action' USING ERRCODE = '22023'; END IF;
  IF length(p_conditions::text) > 1000 OR length(p_actions::text) > 1000 THEN RAISE EXCEPTION 'rule is too long' USING ERRCODE = '22023'; END IF;
  IF p_actions ? 'set_priority' AND (p_actions->>'set_priority') NOT IN ('low','normal','high','urgent') THEN RAISE EXCEPTION 'unknown priority' USING ERRCODE = '22023'; END IF;
  IF p_conditions ? 'channel' AND (p_conditions->>'channel') NOT IN ('manual','phone','email','web_form','chat') THEN RAISE EXCEPTION 'unknown channel' USING ERRCODE = '22023'; END IF;
  IF p_conditions ? 'priority' AND (p_conditions->>'priority') NOT IN ('low','normal','high','urgent') THEN RAISE EXCEPTION 'unknown priority' USING ERRCODE = '22023'; END IF;
  IF p_actions ? 'set_group' AND NOT EXISTS (SELECT 1 FROM desk_groups WHERE id = (p_actions->>'set_group')::uuid AND organization_id = o) THEN RAISE EXCEPTION 'unknown team' USING ERRCODE = '22023'; END IF;
  IF p_actions ? 'assign_to' AND NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = o AND user_id = (p_actions->>'assign_to')::uuid) THEN RAISE EXCEPTION 'that person is not in your firm' USING ERRCODE = '22023'; END IF;
  IF p_actions ? 'set_status' AND desk_status_category(o, p_actions->>'set_status') IS NULL THEN RAISE EXCEPTION 'unknown status' USING ERRCODE = '22023'; END IF;
  IF p_id IS NULL THEN
    INSERT INTO desk_rules (organization_id, name, conditions, actions, is_active, sort_order)
    VALUES (o, btrim(p_name), p_conditions, p_actions, coalesce(p_active, true), (SELECT coalesce(max(sort_order), 0) + 1 FROM desk_rules WHERE organization_id = o)) RETURNING id INTO rid;
  ELSE
    UPDATE desk_rules SET name = btrim(p_name), conditions = p_conditions, actions = p_actions, is_active = coalesce(p_active, true), updated_at = now()
     WHERE id = p_id AND organization_id = o RETURNING id INTO rid;
    IF rid IS NULL THEN RAISE EXCEPTION 'rule not found' USING ERRCODE = 'P0002'; END IF;
  END IF;
  RETURN rid;
END $$;

-- ---------- service targets (hours to first reply, by priority) ----------
CREATE OR REPLACE FUNCTION public.desk_sla_get() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view');
BEGIN
  RETURN coalesce((SELECT sla_hours FROM desk_settings WHERE organization_id = o), '{"urgent":1,"high":4,"normal":24,"low":72}'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_sla_save(p_hours jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage'); k text;
BEGIN
  FOREACH k IN ARRAY ARRAY['urgent','high','normal','low'] LOOP
    IF NOT (p_hours ? k) OR jsonb_typeof(p_hours->k) <> 'number' OR (p_hours->>k)::numeric <= 0 OR (p_hours->>k)::numeric > 720 THEN
      RAISE EXCEPTION 'give each priority a target between 1 and 720 hours' USING ERRCODE = '22023'; END IF;
  END LOOP;
  INSERT INTO desk_settings (organization_id, sla_hours) VALUES (o, jsonb_build_object('urgent', (p_hours->>'urgent')::numeric, 'high', (p_hours->>'high')::numeric, 'normal', (p_hours->>'normal')::numeric, 'low', (p_hours->>'low')::numeric))
  ON CONFLICT (organization_id) DO UPDATE SET sla_hours = EXCLUDED.sla_hours, updated_at = now();
END $$;

-- for a page of tickets: when the first reply is due, for those still waiting for one
CREATE OR REPLACE FUNCTION public.desk_sla_due(p_ids uuid[]) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); h jsonb := desk_sla_get();
BEGIN
  RETURN coalesce((SELECT jsonb_object_agg(t.id::text, t.created_at + make_interval(secs => (h->>t.priority)::numeric * 3600))
    FROM desk_tickets t WHERE t.organization_id = o AND t.id = ANY (p_ids[1:100]) AND t.first_response_at IS NULL
      AND desk_status_category(o, t.status_key) IS DISTINCT FROM 'solved'), '{}'::jsonb);
END $$;

-- ---------- saved replies of the desk ----------
CREATE OR REPLACE FUNCTION public.desk_reply_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); mgr boolean := core_has_perm(o, 'DESKVERGE', 'manage');
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'title', r.title, 'body', r.body, 'shared', r.owner_id IS NULL,
      'can_edit', coalesce(r.owner_id = auth.uid(), false) OR (r.owner_id IS NULL AND mgr)) ORDER BY (r.owner_id IS NULL) DESC, lower(r.title))
    FROM desk_replies r WHERE r.organization_id = o AND r.is_active AND (r.owner_id IS NULL OR r.owner_id = auth.uid())), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_reply_save(p_id uuid, p_title text, p_body text, p_shared boolean DEFAULT false, p_active boolean DEFAULT true) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate(CASE WHEN coalesce(p_shared, false) THEN 'manage' ELSE 'edit' END); rid uuid; tok text; allowed text[] := ARRAY['customer_name','first_name','agent_name','ticket_number'];
BEGIN
  IF length(btrim(coalesce(p_title, ''))) < 2 OR length(btrim(p_title)) > 80 THEN RAISE EXCEPTION 'give the reply a name of 2 to 80 characters' USING ERRCODE = '22023'; END IF;
  IF length(btrim(coalesce(p_body, ''))) = 0 OR length(p_body) > 4000 THEN RAISE EXCEPTION 'write the reply text (up to 4,000 characters)' USING ERRCODE = '22023'; END IF;
  FOR tok IN SELECT m[1] FROM regexp_matches(p_body, '\{([A-Za-z_]+)\}', 'g') AS m LOOP
    IF NOT tok = ANY (allowed) THEN RAISE EXCEPTION 'unknown field {%}. You can use {customer_name}, {first_name}, {agent_name} and {ticket_number}', tok USING ERRCODE = '22023'; END IF;
  END LOOP;
  IF p_id IS NULL THEN
    INSERT INTO desk_replies (organization_id, owner_id, title, body) VALUES (o, CASE WHEN p_shared THEN NULL ELSE auth.uid() END, btrim(p_title), p_body) RETURNING id INTO rid;
  ELSE
    UPDATE desk_replies SET title = btrim(p_title), body = p_body, is_active = coalesce(p_active, true), updated_at = now()
     WHERE id = p_id AND organization_id = o AND (owner_id = auth.uid() OR (owner_id IS NULL AND core_has_perm(o, 'DESKVERGE', 'manage'))) RETURNING id INTO rid;
    IF rid IS NULL THEN RAISE EXCEPTION 'reply not found' USING ERRCODE = 'P0002'; END IF;
  END IF;
  RETURN rid;
END $$;

-- ---------- bulk change and merge ----------
CREATE OR REPLACE FUNCTION public.desk_ticket_bulk(p_ids uuid[], p_patch jsonb) RETURNS int
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); i uuid; n int := 0;
BEGIN
  IF p_ids IS NULL OR cardinality(p_ids) = 0 THEN RAISE EXCEPTION 'choose at least one ticket' USING ERRCODE = '22023'; END IF;
  IF cardinality(p_ids) > 100 THEN RAISE EXCEPTION 'change up to 100 tickets at a time' USING ERRCODE = '22023'; END IF;
  IF EXISTS (SELECT 1 FROM jsonb_object_keys(p_patch) k WHERE k NOT IN ('status_key','priority','assignee_id','group_id')) THEN RAISE EXCEPTION 'that change is not allowed in bulk' USING ERRCODE = '22023'; END IF;
  FOREACH i IN ARRAY p_ids LOOP
    IF EXISTS (SELECT 1 FROM desk_tickets WHERE id = i AND organization_id = o) THEN PERFORM desk_ticket_update(i, p_patch); n := n + 1; END IF;
  END LOOP;
  RETURN n;
END $$;

CREATE OR REPLACE FUNCTION public.desk_ticket_merge(p_source uuid, p_target uuid) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); s desk_tickets; t desk_tickets; done_key text; mt text[]; who text := coalesce(desk_person(auth.uid()), 'Agent');
BEGIN
  IF p_source = p_target THEN RAISE EXCEPTION 'choose a different ticket to merge into' USING ERRCODE = '22023'; END IF;
  SELECT * INTO s FROM desk_tickets WHERE id = p_source AND organization_id = o FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
  SELECT * INTO t FROM desk_tickets WHERE id = p_target AND organization_id = o FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'the ticket to merge into was not found' USING ERRCODE = 'P0002'; END IF;
  SELECT s2->>'key' INTO done_key FROM jsonb_array_elements(desk_statuses_for(o)) s2 WHERE s2->>'category' = 'solved' AND (s2->>'is_active')::boolean LIMIT 1;
  SELECT coalesce(array_agg(DISTINCT x), '{}') INTO mt FROM unnest(t.tags || s.tags) x;
  UPDATE desk_messages SET ticket_id = p_target WHERE ticket_id = p_source;
  UPDATE desk_tickets SET last_message_at = greatest(t.last_message_at, s.last_message_at), updated_at = now(),
         first_response_at = least(coalesce(t.first_response_at, s.first_response_at), coalesce(s.first_response_at, t.first_response_at)),
         tags = mt[1:10] WHERE id = p_target;
  UPDATE desk_tickets SET status_key = done_key, solved_at = now(), updated_at = now() WHERE id = p_source;
  INSERT INTO desk_messages (organization_id, ticket_id, kind, author_id, author_name, body, delivery)
  VALUES (o, p_target, 'system', auth.uid(), who, who || ' merged ticket #' || s.number || ' into this one', 'saved'),
         (o, p_source, 'system', auth.uid(), who, who || ' merged this ticket into #' || t.number, 'saved');
END $$;

-- ---------- customers: notes and their tickets ----------
CREATE OR REPLACE FUNCTION public.desk_contact_list(p_q text DEFAULT NULL, p_limit int DEFAULT 50) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); q text := nullif(btrim(coalesce(p_q, '')), ''); pat text;
BEGIN
  IF q IS NOT NULL THEN pat := '%' || replace(replace(replace(left(q, 100), '\', '\\'), '%', '\%'), '_', '\_') || '%'; END IF;
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'email', c.email, 'phone', c.phone, 'company', c.company, 'notes', c.notes,
            'tickets', (SELECT count(*) FROM desk_tickets t WHERE t.contact_id = c.id)) ORDER BY lower(c.name))
     FROM (SELECT * FROM desk_contacts WHERE organization_id = o AND (q IS NULL OR name ILIKE pat ESCAPE '\' OR email ILIKE pat ESCAPE '\' OR company ILIKE pat ESCAPE '\')
           ORDER BY lower(name) LIMIT least(greatest(coalesce(p_limit, 50), 1), 100)) c), '[]'::jsonb);
END $$;

-- ---------- reports ----------
CREATE OR REPLACE FUNCTION public.desk_reports(p_days int DEFAULT 30) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); d int := least(greatest(coalesce(p_days, 30), 1), 365); since timestamptz; h jsonb := desk_sla_get();
BEGIN
  since := date_trunc('day', now()) - make_interval(days => d - 1);
  RETURN jsonb_build_object(
    'days', d,
    'created', (SELECT count(*) FROM desk_tickets WHERE organization_id = o AND created_at >= since),
    'solved', (SELECT count(*) FROM desk_tickets WHERE organization_id = o AND solved_at >= since),
    'open_now', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND desk_status_category(o, t.status_key) IS DISTINCT FROM 'solved'),
    'unanswered_now', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND t.first_response_at IS NULL AND desk_status_category(o, t.status_key) IS DISTINCT FROM 'solved'),
    'overdue_now', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND t.first_response_at IS NULL AND desk_status_category(o, t.status_key) IS DISTINCT FROM 'solved'
                      AND t.created_at + make_interval(secs => (h->>t.priority)::numeric * 3600) < now()),
    'avg_first_reply_minutes', (SELECT round(avg(extract(epoch FROM first_response_at - created_at)) / 60) FROM desk_tickets WHERE organization_id = o AND created_at >= since AND first_response_at IS NOT NULL),
    'avg_solve_hours', (SELECT round((avg(extract(epoch FROM solved_at - created_at)) / 3600)::numeric, 1) FROM desk_tickets WHERE organization_id = o AND solved_at >= since),
    'replied_in_target_pct', (SELECT CASE WHEN count(*) = 0 THEN NULL ELSE round(100.0 * count(*) FILTER (WHERE first_response_at <= created_at + make_interval(secs => (h->>priority)::numeric * 3600)) / count(*)) END
                                FROM desk_tickets WHERE organization_id = o AND created_at >= since AND first_response_at IS NOT NULL),
    'per_day', (SELECT jsonb_agg(jsonb_build_object('day', g::date, 'created', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND t.created_at >= g AND t.created_at < g + interval '1 day'),
                                                      'solved', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND t.solved_at >= g AND t.solved_at < g + interval '1 day')) ORDER BY g)
                  FROM generate_series(since, date_trunc('day', now()), interval '1 day') g),
    'by_channel', coalesce((SELECT jsonb_object_agg(channel, n) FROM (SELECT channel, count(*) n FROM desk_tickets WHERE organization_id = o AND created_at >= since GROUP BY channel) x), '{}'::jsonb),
    'by_priority', coalesce((SELECT jsonb_object_agg(priority, n) FROM (SELECT priority, count(*) n FROM desk_tickets WHERE organization_id = o AND created_at >= since GROUP BY priority) x), '{}'::jsonb),
    'by_team', coalesce((SELECT jsonb_agg(jsonb_build_object('team', coalesce(g.name, 'No team'), 'tickets', x.n) ORDER BY x.n DESC)
                          FROM (SELECT group_id, count(*) n FROM desk_tickets WHERE organization_id = o AND created_at >= since GROUP BY group_id) x LEFT JOIN desk_groups g ON g.id = x.group_id), '[]'::jsonb),
    'by_agent', coalesce((SELECT jsonb_agg(jsonb_build_object('agent', coalesce(desk_person(x.assignee_id), 'Unassigned'), 'open', x.open_n, 'solved', x.solved_n) ORDER BY x.open_n + x.solved_n DESC)
                            FROM (SELECT assignee_id, count(*) FILTER (WHERE desk_status_category(o, status_key) IS DISTINCT FROM 'solved') open_n, count(*) FILTER (WHERE solved_at >= since) solved_n
                                    FROM desk_tickets WHERE organization_id = o GROUP BY assignee_id) x WHERE x.open_n + x.solved_n > 0), '[]'::jsonb),
    'top_tags', coalesce((SELECT jsonb_agg(jsonb_build_object('tag', x.tag, 'n', x.n) ORDER BY x.n DESC) FROM (SELECT tag, count(*) n FROM desk_tickets t, unnest(t.tags) tag WHERE t.organization_id = o AND t.created_at >= since GROUP BY tag ORDER BY n DESC LIMIT 8) x), '[]'::jsonb));
END $$;

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['desk_rules_list()','desk_rule_save(uuid,text,jsonb,jsonb,boolean)','desk_sla_get()','desk_sla_save(jsonb)','desk_sla_due(uuid[])',
      'desk_reply_list()','desk_reply_save(uuid,text,text,boolean,boolean)','desk_ticket_bulk(uuid[],jsonb)','desk_ticket_merge(uuid,uuid)','desk_contact_list(text,integer)','desk_reports(integer)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated, service_role', f);
  END LOOP;
END $$;
