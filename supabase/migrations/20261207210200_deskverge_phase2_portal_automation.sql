/* DeskVerge phase 2, part 3: public help centre and customer ticket page (service role only, used by the desk-portal function),
   round-robin and auto-acknowledgement, timers (snooze, auto-close, escalation), customer import, extra reports. */

CREATE OR REPLACE FUNCTION public.desk_portal_org(p_key text) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT organization_id FROM desk_settings WHERE portal_key = p_key AND portal_enabled AND dv_org_has_product(organization_id, 'deskverge');
$$;

CREATE OR REPLACE FUNCTION public.desk_portal_home(p_key text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_portal_org(p_key); s desk_settings;
BEGIN
  IF o IS NULL THEN RETURN NULL; END IF;
  SELECT * INTO s FROM desk_settings WHERE organization_id = o;
  RETURN jsonb_build_object('brand', coalesce(s.brand_name, (SELECT name FROM organizations WHERE id = o)), 'intro', coalesce(s.portal_intro, 'How can we help you today?'),
    'categories', coalesce((SELECT jsonb_agg(jsonb_build_object('id', c.id, 'name', c.name, 'description', c.description,
        'articles', (SELECT coalesce(jsonb_agg(jsonb_build_object('title', a.title, 'slug', a.slug) ORDER BY a.helpful_yes DESC, a.title), '[]'::jsonb)
                       FROM desk_articles a WHERE a.category_id = c.id AND a.is_published AND a.is_active)) ORDER BY c.sort_order, lower(c.name))
                       FROM desk_categories c WHERE c.organization_id = o AND c.is_active), '[]'::jsonb),
    'uncategorised', coalesce((SELECT jsonb_agg(jsonb_build_object('title', a.title, 'slug', a.slug) ORDER BY a.title) FROM desk_articles a
                                 WHERE a.organization_id = o AND a.category_id IS NULL AND a.is_published AND a.is_active), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.desk_portal_search(p_key text, p_q text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_portal_org(p_key); q text := btrim(coalesce(p_q, '')); pat text;
BEGIN
  IF o IS NULL OR length(q) < 2 THEN RETURN '[]'::jsonb; END IF;
  pat := '%' || replace(replace(replace(left(lower(q), 80), '\', '\\'), '%', '\%'), '_', '\_') || '%';
  RETURN coalesce((SELECT jsonb_agg(jsonb_build_object('title', a.title, 'slug', a.slug, 'snippet', left(regexp_replace(a.body, '\s+', ' ', 'g'), 160)))
                     FROM (SELECT * FROM desk_articles a WHERE a.organization_id = o AND a.is_published AND a.is_active AND (lower(a.title) LIKE pat ESCAPE '\' OR lower(a.body) LIKE pat ESCAPE '\')
                           ORDER BY (lower(a.title) LIKE pat ESCAPE '\') DESC, a.helpful_yes DESC LIMIT 10) a), '[]'::jsonb);
END $$;

CREATE OR REPLACE FUNCTION public.desk_portal_article(p_key text, p_slug text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_portal_org(p_key); a desk_articles;
BEGIN
  IF o IS NULL THEN RETURN NULL; END IF;
  UPDATE desk_articles SET views = views + 1 WHERE organization_id = o AND slug = p_slug AND is_published AND is_active RETURNING * INTO a;
  IF NOT FOUND THEN RETURN NULL; END IF;
  RETURN jsonb_build_object('title', a.title, 'slug', a.slug, 'body', a.body, 'updated_at', a.updated_at, 'category', (SELECT name FROM desk_categories WHERE id = a.category_id));
END $$;

CREATE OR REPLACE FUNCTION public.desk_portal_rate(p_key text, p_slug text, p_yes boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_portal_org(p_key);
BEGIN
  IF o IS NULL THEN RETURN; END IF;
  UPDATE desk_articles SET helpful_yes = helpful_yes + CASE WHEN p_yes THEN 1 ELSE 0 END, helpful_no = helpful_no + CASE WHEN p_yes THEN 0 ELSE 1 END
   WHERE organization_id = o AND slug = p_slug AND is_published AND is_active;
END $$;

CREATE OR REPLACE FUNCTION public.desk_portal_new(p_key text, p_name text, p_email text, p_subject text, p_body text) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_portal_org(p_key); cid uuid; tid uuid; n bigint; tok text; em text := lower(btrim(coalesce(p_email, '')));
BEGIN
  IF o IS NULL THEN RAISE EXCEPTION 'not available' USING ERRCODE = 'P0002'; END IF;
  IF length(btrim(coalesce(p_subject, ''))) < 1 OR length(btrim(p_subject)) > 200 THEN RAISE EXCEPTION 'give your request a subject (up to 200 characters)' USING ERRCODE = '22023'; END IF;
  IF length(btrim(coalesce(p_body, ''))) < 1 OR length(btrim(p_body)) > 10000 THEN RAISE EXCEPTION 'tell us how we can help (up to 10,000 characters)' USING ERRCODE = '22023'; END IF;
  IF em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' THEN RAISE EXCEPTION 'enter a valid email address' USING ERRCODE = '22023'; END IF;
  IF btrim(coalesce(p_name, '')) = '' THEN RAISE EXCEPTION 'enter your name' USING ERRCODE = '22023'; END IF;
  IF (SELECT count(*) FROM desk_tickets t JOIN desk_contacts c ON c.id = t.contact_id WHERE t.organization_id = o AND lower(c.email) = em AND t.created_at > now() - interval '1 hour') >= 5
     OR (SELECT count(*) FROM desk_tickets WHERE organization_id = o AND channel = 'web_form' AND created_at > now() - interval '1 hour') >= 200 THEN
    RAISE EXCEPTION 'too many requests, please try again later' USING ERRCODE = '54000'; END IF;
  cid := desk_contact_upsert(o, p_name, em, NULL, NULL);
  n := desk_next_no(o);
  INSERT INTO desk_tickets (organization_id, number, subject, channel, contact_id) VALUES (o, n, btrim(p_subject), 'web_form', cid) RETURNING id, token INTO tid, tok;
  INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery) VALUES (o, tid, 'customer', (SELECT name FROM desk_contacts WHERE id = cid), btrim(p_body), 'received');
  RETURN jsonb_build_object('number', n, 'token', tok);
END $$;

CREATE OR REPLACE FUNCTION public.desk_portal_ticket(p_token text) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE t desk_tickets; s desk_settings; cat text;
BEGIN
  IF p_token !~ '^[a-f0-9]{32}$' THEN RETURN NULL; END IF;
  SELECT * INTO t FROM desk_tickets WHERE token = p_token;
  IF NOT FOUND OR NOT dv_org_has_product(t.organization_id, 'deskverge') THEN RETURN NULL; END IF;
  SELECT * INTO s FROM desk_settings WHERE organization_id = t.organization_id;
  cat := desk_status_category(t.organization_id, t.status_key);
  RETURN jsonb_build_object('number', t.number, 'subject', t.subject, 'created_at', t.created_at,
    'status', (SELECT x->>'label' FROM jsonb_array_elements(desk_statuses_for(t.organization_id)) x WHERE x->>'key' = t.status_key LIMIT 1),
    'is_solved', cat = 'solved', 'brand', coalesce(s.brand_name, (SELECT name FROM organizations WHERE id = t.organization_id)),
    'can_rate', coalesce(s.csat_enabled, true) AND cat = 'solved' AND t.csat_score IS NULL, 'rating', t.csat_score,
    'messages', coalesce((SELECT jsonb_agg(jsonb_build_object('who', CASE WHEN m.kind = 'customer' THEN 'you' ELSE 'agent' END, 'name', m.author_name, 'body', m.body, 'created_at', m.created_at) ORDER BY m.created_at, m.id)
                            FROM desk_messages m WHERE m.ticket_id = t.id AND m.kind IN ('customer','agent')), '[]'::jsonb));
END $$;

CREATE OR REPLACE FUNCTION public.desk_portal_reply(p_token text, p_body text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE t desk_tickets; bd text := btrim(coalesce(p_body, '')); ok text; cat text;
BEGIN
  IF p_token !~ '^[a-f0-9]{32}$' THEN RAISE EXCEPTION 'not available' USING ERRCODE = 'P0002'; END IF;
  SELECT * INTO t FROM desk_tickets WHERE token = p_token FOR UPDATE;
  IF NOT FOUND OR NOT dv_org_has_product(t.organization_id, 'deskverge') THEN RAISE EXCEPTION 'not available' USING ERRCODE = 'P0002'; END IF;
  IF length(bd) < 1 OR length(bd) > 10000 THEN RAISE EXCEPTION 'write a message (up to 10,000 characters)' USING ERRCODE = '22023'; END IF;
  IF (SELECT count(*) FROM desk_messages WHERE ticket_id = t.id AND kind = 'customer' AND created_at > now() - interval '1 hour') >= 20 THEN RAISE EXCEPTION 'too many messages, please try again later' USING ERRCODE = '54000'; END IF;
  INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery) VALUES (t.organization_id, t.id, 'customer', (SELECT name FROM desk_contacts WHERE id = t.contact_id), bd, 'received');
  cat := desk_status_category(t.organization_id, t.status_key);
  IF cat <> 'open' THEN
    SELECT x->>'key' INTO ok FROM jsonb_array_elements(desk_statuses_for(t.organization_id)) x WHERE x->>'category' = 'open' AND (x->>'is_active')::boolean LIMIT 1;
    UPDATE desk_tickets SET status_key = coalesce(ok, status_key), solved_at = NULL, snooze_until = NULL WHERE id = t.id;
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery) VALUES (t.organization_id, t.id, 'system', 'Customer', 'Customer replied, ticket reopened', 'saved');
  END IF;
  UPDATE desk_tickets SET last_message_at = now(), updated_at = now() WHERE id = t.id;
END $$;

CREATE OR REPLACE FUNCTION public.desk_portal_csat(p_token text, p_score int, p_comment text) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE t desk_tickets;
BEGIN
  IF p_token !~ '^[a-f0-9]{32}$' OR p_score NOT BETWEEN 1 AND 5 THEN RAISE EXCEPTION 'not available' USING ERRCODE = '22023'; END IF;
  SELECT * INTO t FROM desk_tickets WHERE token = p_token FOR UPDATE;
  IF NOT FOUND OR NOT dv_org_has_product(t.organization_id, 'deskverge') THEN RAISE EXCEPTION 'not available' USING ERRCODE = 'P0002'; END IF;
  IF t.csat_score IS NOT NULL OR desk_status_category(t.organization_id, t.status_key) IS DISTINCT FROM 'solved' THEN RAISE EXCEPTION 'this request cannot be rated' USING ERRCODE = '22023'; END IF;
  UPDATE desk_tickets SET csat_score = p_score, csat_comment = nullif(btrim(left(coalesce(p_comment, ''), 1000)), ''), csat_at = now() WHERE id = t.id;
  INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery) VALUES (t.organization_id, t.id, 'system', 'Customer', 'Customer rated the support ' || p_score || ' out of 5', 'saved');
END $$;

REVOKE ALL ON FUNCTION public.desk_portal_org(text), public.desk_portal_home(text), public.desk_portal_search(text,text), public.desk_portal_article(text,text), public.desk_portal_rate(text,text,boolean),
  public.desk_portal_new(text,text,text,text,text), public.desk_portal_ticket(text), public.desk_portal_reply(text,text), public.desk_portal_csat(text,integer,text) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.desk_portal_org(text), public.desk_portal_home(text), public.desk_portal_search(text,text), public.desk_portal_article(text,text), public.desk_portal_rate(text,text,boolean),
  public.desk_portal_new(text,text,text,text,text), public.desk_portal_ticket(text), public.desk_portal_reply(text,text), public.desk_portal_csat(text,integer,text) TO service_role;

-- next free, available member of a team with the fewest open tickets
CREATE OR REPLACE FUNCTION public.desk_pick_agent(p_org uuid, p_group uuid) RETURNS uuid
LANGUAGE sql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
  SELECT m.user_id FROM desk_group_members m
    JOIN organization_users ou ON ou.organization_id = m.organization_id AND ou.user_id = m.user_id
    LEFT JOIN desk_agents a ON a.organization_id = m.organization_id AND a.user_id = m.user_id
   WHERE m.organization_id = p_org AND m.group_id = p_group AND m.is_active AND coalesce(a.available, true)
     AND (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = p_org AND t.assignee_id = m.user_id AND desk_status_category(p_org, t.status_key) IS DISTINCT FROM 'solved') < coalesce(a.max_open, 20)
   ORDER BY (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = p_org AND t.assignee_id = m.user_id AND desk_status_category(p_org, t.status_key) IS DISTINCT FROM 'solved'), random()
   LIMIT 1;
$$;

CREATE OR REPLACE FUNCTION public.desk_apply_rules() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE t desk_tickets; c desk_contacts; r desk_rules; c_ jsonb; a jsonb; ok boolean; hay text; applied text[] := '{}'; tg text[]; s desk_settings; pick uuid; rr boolean; txt text;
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
        SELECT coalesce(array_agg(DISTINCT x), '{}') INTO tg FROM (SELECT unnest((SELECT tags FROM desk_tickets WHERE id = t.id)) x UNION SELECT lower(btrim(v)) FROM jsonb_array_elements_text(a->'add_tags') v WHERE btrim(v) <> '') s_;
        UPDATE desk_tickets SET tags = tg[1:10] WHERE id = t.id;
      END IF;
      applied := applied || r.name;
    END IF;
  END LOOP;
  IF cardinality(applied) > 0 THEN
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery)
    VALUES (t.organization_id, t.id, 'system', 'Automation', 'Rule applied: ' || array_to_string(applied, ', '), 'saved');
  END IF;
  SELECT * INTO t FROM desk_tickets WHERE id = NEW.ticket_id;
  IF t.assignee_id IS NULL AND t.group_id IS NOT NULL THEN
    SELECT round_robin INTO rr FROM desk_groups WHERE id = t.group_id;
    IF rr THEN
      pick := desk_pick_agent(t.organization_id, t.group_id);
      IF pick IS NOT NULL THEN
        UPDATE desk_tickets SET assignee_id = pick WHERE id = t.id;
        INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery)
        VALUES (t.organization_id, t.id, 'system', 'Automation', 'Assigned to ' || coalesce(desk_person(pick), 'an agent') || ' (team round-robin)', 'saved');
      END IF;
    END IF;
  END IF;
  SELECT * INTO s FROM desk_settings WHERE organization_id = t.organization_id;
  IF s.auto_reply_enabled THEN
    txt := coalesce(s.auto_reply_text, 'Hi {first_name}, thanks for getting in touch. We have your message (ticket #{ticket_number}) and will reply as soon as we can.');
    txt := replace(replace(replace(txt, '{first_name}', split_part(coalesce(c.name, 'there'), ' ', 1)), '{customer_name}', coalesce(c.name, 'there')), '{ticket_number}', t.number::text);
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery)
    VALUES (t.organization_id, t.id, 'agent', coalesce(s.brand_name, 'Support'), left(txt, 2000), 'saved');
  END IF;
  RETURN NEW;
END $$;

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
              AND t.created_at + make_interval(secs => (s.sla_hours->>t.priority)::numeric * 3600) < now() LOOP
    nxt := CASE r.priority WHEN 'low' THEN 'normal' WHEN 'normal' THEN 'high' ELSE 'urgent' END;
    UPDATE desk_tickets SET priority = nxt, tags = (array_append(tags, 'escalated'))[1:10], updated_at = now() WHERE id = r.id;
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery) VALUES (r.organization_id, r.id, 'system', 'Automation', 'Escalated to ' || nxt || ': first reply is overdue', 'saved');
    escalated := escalated + 1;
  END LOOP;
  RETURN jsonb_build_object('woke', woke, 'closed', closed, 'escalated', escalated);
END $$;
REVOKE ALL ON FUNCTION public.desk_run_timers(), public.desk_pick_agent(uuid, uuid), public.desk_apply_rules() FROM PUBLIC, anon, authenticated;

SELECT cron.schedule('desk-timers', '*/10 * * * *', 'select public.desk_run_timers()');

CREATE OR REPLACE FUNCTION public.desk_contact_get(p_id uuid) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); c desk_contacts;
BEGIN
  SELECT * INTO c FROM desk_contacts WHERE id = p_id AND organization_id = o;
  IF NOT FOUND THEN RAISE EXCEPTION 'customer not found' USING ERRCODE = 'P0002'; END IF;
  RETURN jsonb_build_object('id', c.id, 'name', c.name, 'email', c.email, 'phone', c.phone, 'company', c.company, 'notes', c.notes, 'created_at', c.created_at,
    'tickets', coalesce((SELECT jsonb_agg(jsonb_build_object('id', t.id, 'number', t.number, 'subject', t.subject, 'status_key', t.status_key, 'priority', t.priority, 'created_at', t.created_at, 'csat_score', t.csat_score) ORDER BY t.created_at DESC)
                           FROM (SELECT * FROM desk_tickets WHERE contact_id = c.id ORDER BY created_at DESC LIMIT 50) t), '[]'::jsonb),
    'statuses', desk_statuses_for(o));
END $$;

CREATE OR REPLACE FUNCTION public.desk_contact_import(p_rows jsonb) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); r jsonb; em text; nm text; added int := 0; skipped int := 0;
BEGIN
  IF jsonb_typeof(p_rows) <> 'array' THEN RAISE EXCEPTION 'nothing to import' USING ERRCODE = '22023'; END IF;
  IF jsonb_array_length(p_rows) > 500 THEN RAISE EXCEPTION 'import up to 500 customers at a time' USING ERRCODE = '22023'; END IF;
  FOR r IN SELECT * FROM jsonb_array_elements(p_rows) LOOP
    em := nullif(lower(btrim(coalesce(r->>'email', ''))), ''); nm := btrim(coalesce(r->>'name', ''));
    IF (em IS NULL AND nm = '') OR (em IS NOT NULL AND em !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$') OR (em IS NOT NULL AND EXISTS (SELECT 1 FROM desk_contacts WHERE organization_id = o AND lower(email) = em)) THEN
      skipped := skipped + 1;
    ELSE
      INSERT INTO desk_contacts (organization_id, name, email, phone, company, created_by)
      VALUES (o, left(coalesce(nullif(nm, ''), em), 120), em, nullif(left(btrim(coalesce(r->>'phone', '')), 40), ''), nullif(left(btrim(coalesce(r->>'company', '')), 120), ''), auth.uid());
      added := added + 1;
    END IF;
  END LOOP;
  RETURN jsonb_build_object('added', added, 'skipped', skipped);
END $$;

CREATE OR REPLACE FUNCTION public.desk_reports_extra(p_days int DEFAULT 30) RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); since timestamptz := date_trunc('day', now()) - make_interval(days => least(greatest(coalesce(p_days, 30), 1), 365) - 1);
BEGIN
  RETURN jsonb_build_object(
    'csat_count', (SELECT count(*) FROM desk_tickets WHERE organization_id = o AND csat_at >= since),
    'csat_avg', (SELECT round(avg(csat_score)::numeric, 2) FROM desk_tickets WHERE organization_id = o AND csat_at >= since),
    'csat_spread', coalesce((SELECT jsonb_object_agg(csat_score::text, n) FROM (SELECT csat_score, count(*) n FROM desk_tickets WHERE organization_id = o AND csat_at >= since GROUP BY csat_score) x), '{}'::jsonb),
    'csat_recent', coalesce((SELECT jsonb_agg(jsonb_build_object('number', number, 'score', csat_score, 'comment', csat_comment, 'at', csat_at) ORDER BY csat_at DESC)
                               FROM (SELECT * FROM desk_tickets WHERE organization_id = o AND csat_at >= since AND csat_comment IS NOT NULL ORDER BY csat_at DESC LIMIT 5) x), '[]'::jsonb),
    'top_articles', coalesce((SELECT jsonb_agg(jsonb_build_object('title', title, 'views', views, 'yes', helpful_yes, 'no', helpful_no) ORDER BY views DESC)
                                FROM (SELECT * FROM desk_articles WHERE organization_id = o AND is_published AND is_active AND views > 0 ORDER BY views DESC LIMIT 5) x), '[]'::jsonb),
    'follow_ups', (SELECT count(*) FROM desk_tickets WHERE organization_id = o AND snooze_until IS NOT NULL));
END $$;

DO $$ DECLARE f text; BEGIN
  FOREACH f IN ARRAY ARRAY['desk_contact_get(uuid)','desk_contact_import(jsonb)','desk_reports_extra(integer)'] LOOP
    EXECUTE format('REVOKE ALL ON FUNCTION public.%s FROM PUBLIC, anon', f);
    EXECUTE format('GRANT EXECUTE ON FUNCTION public.%s TO authenticated, service_role', f);
  END LOOP;
END $$;
