/* DeskVerge phase 2, part 2: agent-side functions (custom fields, snooze, follow, help centre, settings, availability, macros). */
CREATE OR REPLACE FUNCTION public.desk_ticket_update(p_ticket uuid, p_patch jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); t desk_tickets; cat text; v text; tg text[]; changes text[] := '{}'; who text := coalesce(desk_person(auth.uid()), 'Agent');
BEGIN
  SELECT * INTO t FROM desk_tickets WHERE id = p_ticket AND organization_id = o FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
  IF p_patch ? 'subject' THEN
    v := btrim(coalesce(p_patch->>'subject', ''));
    IF length(v) < 1 OR length(v) > 200 THEN RAISE EXCEPTION 'subject must be 1 to 200 characters' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET subject = v WHERE id = p_ticket;
  END IF;
  IF p_patch ? 'status_key' AND p_patch->>'status_key' IS DISTINCT FROM t.status_key THEN
    v := p_patch->>'status_key'; cat := desk_status_category(o, v);
    IF cat IS NULL THEN RAISE EXCEPTION 'unknown status' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET status_key = v, solved_at = CASE WHEN cat = 'solved' THEN now() ELSE NULL END, snooze_until = NULL WHERE id = p_ticket;
    changes := changes || ('status to ' || v);
  END IF;
  IF p_patch ? 'priority' AND p_patch->>'priority' IS DISTINCT FROM t.priority THEN
    v := p_patch->>'priority';
    IF v NOT IN ('low','normal','high','urgent') THEN RAISE EXCEPTION 'unknown priority' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET priority = v WHERE id = p_ticket;
    changes := changes || ('priority to ' || v);
  END IF;
  IF p_patch ? 'assignee_id' AND nullif(p_patch->>'assignee_id', '')::uuid IS DISTINCT FROM t.assignee_id THEN
    IF nullif(p_patch->>'assignee_id', '') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = o AND user_id = (p_patch->>'assignee_id')::uuid) THEN
      RAISE EXCEPTION 'that person is not in your firm' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET assignee_id = nullif(p_patch->>'assignee_id', '')::uuid WHERE id = p_ticket;
    changes := changes || ('assignee to ' || coalesce(desk_person(nullif(p_patch->>'assignee_id', '')::uuid), 'nobody'));
  END IF;
  IF p_patch ? 'group_id' AND nullif(p_patch->>'group_id', '')::uuid IS DISTINCT FROM t.group_id THEN
    IF nullif(p_patch->>'group_id', '') IS NOT NULL AND NOT EXISTS (SELECT 1 FROM desk_groups WHERE id = (p_patch->>'group_id')::uuid AND organization_id = o AND is_active) THEN
      RAISE EXCEPTION 'unknown team' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET group_id = nullif(p_patch->>'group_id', '')::uuid WHERE id = p_ticket;
    changes := changes || ('team to ' || coalesce((SELECT name FROM desk_groups WHERE id = nullif(p_patch->>'group_id', '')::uuid), 'none'));
  END IF;
  IF p_patch ? 'tags' THEN
    SELECT coalesce(array_agg(DISTINCT lower(btrim(x))), '{}') INTO tg FROM jsonb_array_elements_text(coalesce(p_patch->'tags', '[]'::jsonb)) x WHERE btrim(x) <> '';
    IF cardinality(tg) > 10 THEN RAISE EXCEPTION 'at most 10 tags' USING ERRCODE = '22023'; END IF;
    IF EXISTS (SELECT 1 FROM unnest(tg) a WHERE length(a) > 30) THEN RAISE EXCEPTION 'tags can be up to 30 characters' USING ERRCODE = '22023'; END IF;
    UPDATE desk_tickets SET tags = tg WHERE id = p_ticket;
  END IF;
  IF p_patch ? 'custom' THEN
    DECLARE kv record; f desk_fields; merged jsonb := t.custom;
    BEGIN
      IF jsonb_typeof(p_patch->'custom') <> 'object' THEN RAISE EXCEPTION 'custom fields must be an object' USING ERRCODE = '22023'; END IF;
      FOR kv IN SELECT key, value FROM jsonb_each(p_patch->'custom') LOOP
        SELECT * INTO f FROM desk_fields WHERE organization_id = o AND key = kv.key AND is_active;
        IF NOT FOUND THEN RAISE EXCEPTION 'unknown field %', kv.key USING ERRCODE = '22023'; END IF;
        IF kv.value = 'null'::jsonb OR kv.value = '""'::jsonb THEN
          merged := merged - kv.key;
        ELSE
          IF f.kind = 'number' AND jsonb_typeof(kv.value) <> 'number' THEN RAISE EXCEPTION '% must be a number', f.label USING ERRCODE = '22023'; END IF;
          IF f.kind = 'checkbox' AND jsonb_typeof(kv.value) <> 'boolean' THEN RAISE EXCEPTION '% must be yes or no', f.label USING ERRCODE = '22023'; END IF;
          IF f.kind = 'select' AND NOT ((kv.value #>> '{}') = ANY (f.options)) THEN RAISE EXCEPTION 'choose one of the listed options for %', f.label USING ERRCODE = '22023'; END IF;
          IF f.kind = 'date' THEN PERFORM (kv.value #>> '{}')::date; END IF;
          IF f.kind = 'text' AND length(kv.value #>> '{}') > 500 THEN RAISE EXCEPTION '% can be up to 500 characters', f.label USING ERRCODE = '22023'; END IF;
          merged := merged || jsonb_build_object(kv.key, kv.value);
        END IF;
      END LOOP;
      IF merged IS DISTINCT FROM t.custom THEN UPDATE desk_tickets SET custom = merged WHERE id = p_ticket; changes := changes || 'custom fields'::text; END IF;
    END;
  END IF;
  IF p_patch ? 'snooze_until' THEN
    DECLARE ts timestamptz := nullif(p_patch->>'snooze_until', '')::timestamptz; wk text;
    BEGIN
      IF ts IS NULL THEN
        IF t.snooze_until IS NOT NULL THEN UPDATE desk_tickets SET snooze_until = NULL WHERE id = p_ticket; changes := changes || 'snooze removed'::text; END IF;
      ELSE
        IF ts <= now() OR ts > now() + interval '90 days' THEN RAISE EXCEPTION 'choose a time within the next 90 days' USING ERRCODE = '22023'; END IF;
        SELECT s->>'key' INTO wk FROM jsonb_array_elements(desk_statuses_for(o)) s WHERE s->>'category' = 'waiting' AND (s->>'is_active')::boolean LIMIT 1;
        UPDATE desk_tickets SET snooze_until = ts, status_key = coalesce(wk, status_key), solved_at = NULL WHERE id = p_ticket;
        changes := changes || ('snooze until ' || to_char(ts AT TIME ZONE 'Europe/London', 'DD Mon HH24:MI'));
      END IF;
    END;
  END IF;
  UPDATE desk_tickets SET updated_at = now() WHERE id = p_ticket;
  IF cardinality(changes) > 0 THEN
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_id, author_name, body, delivery)
    VALUES (o, p_ticket, 'system', auth.uid(), who, who || ' changed ' || array_to_string(changes, ', '), 'saved');
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.desk_ticket_get(p_ticket uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); t desk_tickets; c desk_contacts; words text[];
BEGIN
  SELECT * INTO t FROM desk_tickets WHERE id = p_ticket AND organization_id = o;
  IF NOT FOUND THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
  SELECT * INTO c FROM desk_contacts WHERE id = t.contact_id;
  SELECT coalesce(array_agg(DISTINCT w), '{}') INTO words FROM unnest(string_to_array(lower(regexp_replace(t.subject, '[^a-zA-Z0-9 ]', ' ', 'g')), ' ')) w WHERE length(w) > 3;
  RETURN jsonb_build_object(
    'ticket', jsonb_build_object('id', t.id, 'number', t.number, 'subject', t.subject, 'status_key', t.status_key, 'priority', t.priority, 'channel', t.channel,
      'tags', t.tags, 'assignee_id', t.assignee_id, 'assignee', desk_person(t.assignee_id), 'group_id', t.group_id,
      'first_response_at', t.first_response_at, 'solved_at', t.solved_at, 'created_at', t.created_at, 'updated_at', t.updated_at,
      'custom', t.custom, 'snooze_until', t.snooze_until, 'following', coalesce(auth.uid() = ANY (t.followers), false), 'followers', cardinality(t.followers),
      'token', t.token, 'csat_score', t.csat_score, 'csat_comment', t.csat_comment),
    'contact', jsonb_build_object('id', c.id, 'name', c.name, 'email', c.email, 'phone', c.phone, 'company', c.company, 'notes', c.notes,
      'other_tickets', (SELECT count(*) FROM desk_tickets x WHERE x.contact_id = c.id AND x.id <> t.id)),
    'related', coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'number', r.number, 'subject', r.subject, 'status_key', r.status_key, 'created_at', r.created_at) ORDER BY r.created_at DESC)
                           FROM (SELECT * FROM desk_tickets x WHERE x.contact_id = c.id AND x.id <> t.id ORDER BY x.created_at DESC LIMIT 5) r), '[]'::jsonb),
    'suggested', coalesce((SELECT jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title, 'slug', a.slug))
                             FROM (SELECT * FROM desk_articles a WHERE a.organization_id = o AND a.is_published AND a.is_active
                                     AND EXISTS (SELECT 1 FROM unnest(words) w WHERE lower(a.title) LIKE '%' || w || '%' OR lower(a.body) LIKE '%' || w || '%')
                                   ORDER BY a.helpful_yes DESC LIMIT 3) a), '[]'::jsonb),
    'fields', coalesce((SELECT jsonb_agg(jsonb_build_object('key', f.key, 'label', f.label, 'kind', f.kind, 'options', f.options, 'required', f.is_required) ORDER BY f.sort_order, f.label)
                          FROM desk_fields f WHERE f.organization_id = o AND f.is_active), '[]'::jsonb),
    'portal_key', (SELECT CASE WHEN portal_enabled THEN portal_key END FROM desk_settings WHERE organization_id = o),
    'messages', coalesce((SELECT jsonb_agg(jsonb_build_object('id', m.id, 'kind', m.kind, 'author_name', m.author_name, 'body', m.body, 'delivery', m.delivery, 'created_at', m.created_at) ORDER BY m.created_at, m.id)
                            FROM desk_messages m WHERE m.ticket_id = t.id), '[]'::jsonb),
    'statuses', desk_statuses_for(o),
    'can_edit', core_has_perm(o, 'DESKVERGE', 'edit'));
END $$;

CREATE OR REPLACE FUNCTION public.desk_ticket_follow(p_ticket uuid, p_on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view');
BEGIN
  UPDATE desk_tickets SET followers = CASE WHEN p_on THEN (SELECT array_agg(DISTINCT x) FROM unnest(followers || auth.uid()) x) ELSE array_remove(followers, auth.uid()) END
   WHERE id = p_ticket AND organization_id = o;
  IF NOT FOUND THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
END $$;

-- ---------- settings ----------
CREATE OR REPLACE FUNCTION public.desk_settings_get() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); s desk_settings; f text := (SELECT name FROM organizations WHERE id = o);
BEGIN
  SELECT * INTO s FROM desk_settings WHERE organization_id = o;
  RETURN jsonb_build_object('brand_name', coalesce(s.brand_name, f), 'portal_enabled', coalesce(s.portal_enabled, false), 'portal_key', s.portal_key, 'portal_intro', coalesce(s.portal_intro, 'How can we help you today?'),
    'auto_reply_enabled', coalesce(s.auto_reply_enabled, false),
    'auto_reply_text', coalesce(s.auto_reply_text, 'Hi {first_name}, thanks for getting in touch. We have your message (ticket #{ticket_number}) and will reply as soon as we can.'),
    'auto_close_days', coalesce(s.auto_close_days, 0), 'csat_enabled', coalesce(s.csat_enabled, true), 'escalate_overdue', coalesce(s.escalate_overdue, false));
END $$;

CREATE OR REPLACE FUNCTION public.desk_settings_save(p_patch jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage'); s desk_settings; days int;
BEGIN
  INSERT INTO desk_settings (organization_id) VALUES (o) ON CONFLICT (organization_id) DO NOTHING;
  SELECT * INTO s FROM desk_settings WHERE organization_id = o FOR UPDATE;
  IF p_patch ? 'auto_close_days' THEN days := (p_patch->>'auto_close_days')::int; IF days < 0 OR days > 365 THEN RAISE EXCEPTION 'auto-close must be between 0 and 365 days' USING ERRCODE = '22023'; END IF; END IF;
  IF p_patch ? 'brand_name' AND length(p_patch->>'brand_name') > 80 THEN RAISE EXCEPTION 'name can be up to 80 characters' USING ERRCODE = '22023'; END IF;
  UPDATE desk_settings SET
    brand_name = CASE WHEN p_patch ? 'brand_name' THEN nullif(btrim(p_patch->>'brand_name'), '') ELSE brand_name END,
    portal_enabled = CASE WHEN p_patch ? 'portal_enabled' THEN (p_patch->>'portal_enabled')::boolean ELSE portal_enabled END,
    portal_intro = CASE WHEN p_patch ? 'portal_intro' THEN nullif(btrim(left(p_patch->>'portal_intro', 500)), '') ELSE portal_intro END,
    auto_reply_enabled = CASE WHEN p_patch ? 'auto_reply_enabled' THEN (p_patch->>'auto_reply_enabled')::boolean ELSE auto_reply_enabled END,
    auto_reply_text = CASE WHEN p_patch ? 'auto_reply_text' THEN nullif(btrim(left(p_patch->>'auto_reply_text', 2000)), '') ELSE auto_reply_text END,
    auto_close_days = coalesce(days, auto_close_days),
    csat_enabled = CASE WHEN p_patch ? 'csat_enabled' THEN (p_patch->>'csat_enabled')::boolean ELSE csat_enabled END,
    escalate_overdue = CASE WHEN p_patch ? 'escalate_overdue' THEN (p_patch->>'escalate_overdue')::boolean ELSE escalate_overdue END,
    portal_key = coalesce(portal_key, CASE WHEN (p_patch->>'portal_enabled')::boolean THEN encode(extensions.gen_random_bytes(16), 'hex') END),
    updated_at = now()
   WHERE organization_id = o;
END $$;

-- ---------- custom fields ----------
CREATE OR REPLACE FUNCTION public.desk_fields_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view');
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', f.id, 'key', f.key, 'label', f.label, 'kind', f.kind, 'options', f.options, 'required', f.is_required, 'sort_order', f.sort_order, 'is_active', f.is_active) ORDER BY f.sort_order, f.label)
                     FROM desk_fields f WHERE f.organization_id = o), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_field_save(p_id uuid, p_label text, p_kind text, p_options text[], p_required boolean, p_active boolean, p_sort int DEFAULT 0) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage'); fid uuid; k text; opts text[];
BEGIN
  IF length(btrim(coalesce(p_label, ''))) < 2 OR length(btrim(p_label)) > 60 THEN RAISE EXCEPTION 'give the field a name of 2 to 60 characters' USING ERRCODE = '22023'; END IF;
  IF p_kind NOT IN ('text','number','date','select','checkbox') THEN RAISE EXCEPTION 'unknown field type' USING ERRCODE = '22023'; END IF;
  SELECT coalesce(array_agg(DISTINCT btrim(x)), '{}') INTO opts FROM unnest(coalesce(p_options, '{}')) x WHERE btrim(x) <> '';
  IF p_kind = 'select' AND cardinality(opts) < 2 THEN RAISE EXCEPTION 'a choice field needs at least two options' USING ERRCODE = '22023'; END IF;
  IF p_id IS NULL THEN
    k := left(regexp_replace(lower(btrim(p_label)), '[^a-z0-9]+', '_', 'g'), 30); k := regexp_replace(k, '^_+|_+$', '', 'g');
    IF k !~ '^[a-z]' THEN k := 'f_' || k; END IF;
    IF EXISTS (SELECT 1 FROM desk_fields WHERE organization_id = o AND key = k) THEN k := left(k, 26) || '_' || substr(md5(random()::text), 1, 3); END IF;
    IF (SELECT count(*) FROM desk_fields WHERE organization_id = o) >= 30 THEN RAISE EXCEPTION 'you can have up to 30 custom fields' USING ERRCODE = '22023'; END IF;
    INSERT INTO desk_fields (organization_id, key, label, kind, options, is_required, sort_order) VALUES (o, k, btrim(p_label), p_kind, opts, coalesce(p_required, false), coalesce(p_sort, 0)) RETURNING id INTO fid;
  ELSE
    UPDATE desk_fields SET label = btrim(p_label), options = opts, is_required = coalesce(p_required, false), is_active = coalesce(p_active, true), sort_order = coalesce(p_sort, 0), updated_at = now()
     WHERE id = p_id AND organization_id = o RETURNING id INTO fid;
    IF fid IS NULL THEN RAISE EXCEPTION 'field not found' USING ERRCODE = 'P0002'; END IF;
  END IF;
  RETURN fid;
END $$;

-- ---------- help centre (agent side) ----------
CREATE OR REPLACE FUNCTION public.desk_cat_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view');
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'description', c.description, 'is_active', c.is_active, 'sort_order', c.sort_order,
            'articles', (SELECT count(*) FROM desk_articles a WHERE a.category_id = c.id AND a.is_active)) ORDER BY c.sort_order, lower(c.name))
     FROM desk_categories c WHERE c.organization_id = o), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_cat_save(p_id uuid, p_name text, p_description text, p_active boolean, p_sort int DEFAULT 0) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage'); cid uuid;
BEGIN
  IF length(btrim(coalesce(p_name, ''))) < 2 OR length(btrim(p_name)) > 80 THEN RAISE EXCEPTION 'give the category a name of 2 to 80 characters' USING ERRCODE = '22023'; END IF;
  IF length(coalesce(p_description, '')) > 300 THEN RAISE EXCEPTION 'description can be up to 300 characters' USING ERRCODE = '22023'; END IF;
  IF p_id IS NULL THEN
    INSERT INTO desk_categories (organization_id, name, description, sort_order) VALUES (o, btrim(p_name), nullif(btrim(coalesce(p_description, '')), ''), coalesce(p_sort, 0)) RETURNING id INTO cid;
  ELSE
    UPDATE desk_categories SET name = btrim(p_name), description = nullif(btrim(coalesce(p_description, '')), ''), is_active = coalesce(p_active, true), sort_order = coalesce(p_sort, 0), updated_at = now()
     WHERE id = p_id AND organization_id = o RETURNING id INTO cid;
    IF cid IS NULL THEN RAISE EXCEPTION 'category not found' USING ERRCODE = 'P0002'; END IF;
  END IF;
  RETURN cid;
END $$;

CREATE OR REPLACE FUNCTION public.desk_article_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view');
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', a.id, 'title', a.title, 'slug', a.slug, 'category_id', a.category_id, 'category', c.name, 'is_published', a.is_published,
            'views', a.views, 'helpful_yes', a.helpful_yes, 'helpful_no', a.helpful_no, 'updated_at', a.updated_at) ORDER BY a.updated_at DESC)
     FROM desk_articles a LEFT JOIN desk_categories c ON c.id = a.category_id WHERE a.organization_id = o AND a.is_active), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_article_get(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); a desk_articles;
BEGIN
  SELECT * INTO a FROM desk_articles WHERE id = p_id AND organization_id = o;
  IF NOT FOUND THEN RAISE EXCEPTION 'article not found' USING ERRCODE = 'P0002'; END IF;
  RETURN jsonb_build_object('id', a.id, 'title', a.title, 'slug', a.slug, 'body', a.body, 'category_id', a.category_id, 'is_published', a.is_published);
END $$;

CREATE OR REPLACE FUNCTION public.desk_article_save(p_id uuid, p_title text, p_body text, p_category uuid, p_published boolean, p_active boolean DEFAULT true) RETURNS uuid
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); aid uuid; sl text;
BEGIN
  IF length(btrim(coalesce(p_title, ''))) < 3 OR length(btrim(p_title)) > 150 THEN RAISE EXCEPTION 'give the article a title of 3 to 150 characters' USING ERRCODE = '22023'; END IF;
  IF length(btrim(coalesce(p_body, ''))) = 0 OR length(p_body) > 30000 THEN RAISE EXCEPTION 'write the article text (up to 30,000 characters)' USING ERRCODE = '22023'; END IF;
  IF p_category IS NOT NULL AND NOT EXISTS (SELECT 1 FROM desk_categories WHERE id = p_category AND organization_id = o) THEN RAISE EXCEPTION 'unknown category' USING ERRCODE = '22023'; END IF;
  IF p_id IS NULL THEN
    sl := left(regexp_replace(lower(btrim(p_title)), '[^a-z0-9]+', '-', 'g'), 70); sl := regexp_replace(sl, '^-+|-+$', '', 'g');
    IF length(sl) < 2 THEN sl := 'article'; END IF;
    IF EXISTS (SELECT 1 FROM desk_articles WHERE organization_id = o AND slug = sl) THEN sl := left(sl, 70) || '-' || substr(md5(random()::text), 1, 4); END IF;
    INSERT INTO desk_articles (organization_id, category_id, title, slug, body, is_published, created_by) VALUES (o, p_category, btrim(p_title), sl, p_body, coalesce(p_published, false), auth.uid()) RETURNING id INTO aid;
  ELSE
    UPDATE desk_articles SET category_id = p_category, title = btrim(p_title), body = p_body, is_published = coalesce(p_published, false), is_active = coalesce(p_active, true), updated_at = now()
     WHERE id = p_id AND organization_id = o RETURNING id INTO aid;
    IF aid IS NULL THEN RAISE EXCEPTION 'article not found' USING ERRCODE = 'P0002'; END IF;
  END IF;
  RETURN aid;
END $$;

-- ---------- agents: availability and round-robin ----------
CREATE OR REPLACE FUNCTION public.desk_agents_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view');
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('user_id', ou.user_id, 'name', desk_person(ou.user_id), 'available', coalesce(a.available, true), 'max_open', coalesce(a.max_open, 20),
            'open_tickets', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND t.assignee_id = ou.user_id AND desk_status_category(o, t.status_key) IS DISTINCT FROM 'solved'),
            'is_me', ou.user_id = auth.uid()) ORDER BY lower(desk_person(ou.user_id)))
     FROM organization_users ou LEFT JOIN desk_agents a ON a.organization_id = o AND a.user_id = ou.user_id WHERE ou.organization_id = o), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_agent_set(p_user uuid, p_available boolean, p_max_open int DEFAULT NULL) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate(CASE WHEN p_user = auth.uid() AND p_max_open IS NULL THEN 'view' ELSE 'manage' END);
BEGIN
  IF NOT EXISTS (SELECT 1 FROM organization_users WHERE organization_id = o AND user_id = p_user) THEN RAISE EXCEPTION 'that person is not in your firm' USING ERRCODE = '22023'; END IF;
  IF p_max_open IS NOT NULL AND (p_max_open < 1 OR p_max_open > 500) THEN RAISE EXCEPTION 'open ticket limit must be between 1 and 500' USING ERRCODE = '22023'; END IF;
  INSERT INTO desk_agents (organization_id, user_id, available, max_open) VALUES (o, p_user, coalesce(p_available, true), coalesce(p_max_open, 20))
  ON CONFLICT (organization_id, user_id) DO UPDATE SET available = coalesce(p_available, desk_agents.available), max_open = coalesce(p_max_open, desk_agents.max_open), updated_at = now();
END $$;

CREATE OR REPLACE FUNCTION public.desk_group_round_robin(p_group uuid, p_on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('manage');
BEGIN
  UPDATE desk_groups SET round_robin = coalesce(p_on, false), updated_at = now() WHERE id = p_group AND organization_id = o;
  IF NOT FOUND THEN RAISE EXCEPTION 'team not found' USING ERRCODE = 'P0002'; END IF;
END $$;

CREATE OR REPLACE FUNCTION public.desk_group_flags() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view');
BEGIN
  RETURN coalesce((SELECT jsonb_object_agg(id::text, round_robin) FROM desk_groups WHERE organization_id = o), '{}'::jsonb);
END $$;

-- ---------- one-click replies that also change the ticket ----------
CREATE OR REPLACE FUNCTION public.desk_reply_list() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); mgr boolean := core_has_perm(o, 'DESKVERGE', 'manage');
BEGIN
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('id', r.id, 'title', r.title, 'body', r.body, 'shared', r.owner_id IS NULL, 'actions', r.actions,
      'can_edit', coalesce(r.owner_id = auth.uid(), false) OR (r.owner_id IS NULL AND mgr)) ORDER BY (r.owner_id IS NULL) DESC, lower(r.title))
    FROM desk_replies r WHERE r.organization_id = o AND r.is_active AND (r.owner_id IS NULL OR r.owner_id = auth.uid())), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_reply_actions(p_id uuid, p_actions jsonb) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); k text;
BEGIN
  FOR k IN SELECT jsonb_object_keys(coalesce(p_actions, '{}'::jsonb)) LOOP
    IF k NOT IN ('status_key','priority','add_tags') THEN RAISE EXCEPTION 'unknown action %', k USING ERRCODE = '22023'; END IF;
  END LOOP;
  IF p_actions ? 'status_key' AND desk_status_category(o, p_actions->>'status_key') IS NULL THEN RAISE EXCEPTION 'unknown status' USING ERRCODE = '22023'; END IF;
  IF p_actions ? 'priority' AND (p_actions->>'priority') NOT IN ('low','normal','high','urgent') THEN RAISE EXCEPTION 'unknown priority' USING ERRCODE = '22023'; END IF;
  UPDATE desk_replies SET actions = coalesce(p_actions, '{}'::jsonb), updated_at = now()
   WHERE id = p_id AND organization_id = o AND (owner_id = auth.uid() OR (owner_id IS NULL AND core_has_perm(o, 'DESKVERGE', 'manage')));
  IF NOT FOUND THEN RAISE EXCEPTION 'reply not found' USING ERRCODE = 'P0002'; END IF;
END $$;

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['desk_ticket_update(uuid,jsonb)','desk_ticket_get(uuid)','desk_ticket_follow(uuid,boolean)','desk_settings_get()','desk_settings_save(jsonb)','desk_fields_list()',
      'desk_field_save(uuid,text,text,text[],boolean,boolean,integer)','desk_cat_list()','desk_cat_save(uuid,text,text,boolean,integer)','desk_article_list()','desk_article_get(uuid)',
      'desk_article_save(uuid,text,text,uuid,boolean,boolean)','desk_agents_list()','desk_agent_set(uuid,boolean,integer)','desk_group_round_robin(uuid,boolean)','desk_group_flags()',
      'desk_reply_list()','desk_reply_actions(uuid,jsonb)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated, service_role', f);
  END LOOP;
END $$;
