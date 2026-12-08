-- DeskVerge: every incoming customer message (web form, email, chat, customer page) is scanned for signs of a complaint.
-- No outside service is used: a weighted phrase list scores the text. Tickets that look like complaints are flagged,
-- tagged, and (for real complaints) raised in priority, with a note that says why. Agents can clear or raise a flag.
ALTER TABLE public.desk_tickets
  ADD COLUMN IF NOT EXISTS complaint_level text CHECK (complaint_level IN ('unhappy', 'complaint', 'formal')),
  ADD COLUMN IF NOT EXISTS complaint_score integer,
  ADD COLUMN IF NOT EXISTS complaint_reasons text[] NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS complaint_at timestamptz,
  ADD COLUMN IF NOT EXISTS complaint_cleared_at timestamptz,
  ADD COLUMN IF NOT EXISTS complaint_cleared_by uuid;
CREATE INDEX IF NOT EXISTS desk_tickets_complaint_idx ON public.desk_tickets (organization_id, complaint_level) WHERE complaint_level IS NOT NULL;

CREATE OR REPLACE FUNCTION public.desk_complaint_scan(p text) RETURNS jsonb
LANGUAGE plpgsql IMMUTABLE SET search_path TO 'public', 'pg_temp' AS $$
DECLARE
  raw text := left(coalesce(p, ''), 20000);
  txt text;
  score int; themes text[]; formal boolean; letters int; upper_n int; bangs int; positive boolean;
BEGIN
  -- take out phrases that mean the opposite
  txt := lower(raw);
  txt := regexp_replace(txt, 'no complaints?|not (a )?complain(t|ing)|nothing to complain|not (unhappy|angry|upset|annoyed)|no (problem|issue)s? (at all )?with', ' ', 'g');
  SELECT coalesce(sum(w), 0), coalesce(array_agg(theme ORDER BY w DESC, theme), '{}'), coalesce(bool_or(is_formal), false)
    INTO score, themes, formal
    FROM (VALUES
      ('Mentions a regulator or legal action', 10, true, 'ombudsman|\mfos\M|\mfca\M|trading standards|solicitor|legal action|take legal|\msue\M|\msuing\M|small claims|\mcourt\M|data protection|\mico\M|subject access|breach of|regulator|watchdog|\mmy mp\M|citizens advice'),
      ('Asks to make a formal complaint', 10, true, 'formal complaint|official complaint|formal grievance|lodge a complaint|file a complaint|make a complaint|raise a complaint|put in a complaint|submit a complaint'),
      ('Uses the word complaint', 8, false, 'complain'),
      ('Threatens public reviews or the press', 6, false, 'trustpilot|bad review|leave a review|social media|twitter|facebook|go public|newspaper|journalist|tell everyone'),
      ('Asks for a manager', 5, false, 'speak (to|with) (a |your |the )?(manager|supervisor|someone senior)|your manager|\msupervisor\M|someone (more )?senior|\mescalate\M|who is in charge'),
      ('Angry or strong language', 4, false, 'unacceptable|disgrace|disgusting|appalled|appalling|furious|outraged|livid|shocking|ridiculous|terrible|awful|dreadful|pathetic|incompetent|useless|\mrude\M|\mworst\M|\mabsurd\M'),
      ('Money taken or charged wrongly', 4, false, 'wrongly charged|overcharged|double charged|charged twice|taken too much|took (my )?money|taken (my )?money|mis-?sold|misled|misleading|incorrectly (charged|taken)|error on your|your (fault|mistake)|\mfraud\M|\mscam\M|\mstolen\M|\mstole\M'),
      ('Says they were lied to', 4, false, '\mlied\M|\mlying\M|\mliar\M|dishonest|deceiv|misinformation|false information'),
      ('Unhappy with the service', 3, false, 'unhappy|not happy|dissatisfied|disappointed|disappointing|frustrated|frustrating|fed up|sick of|had enough|let down|poor service|bad service|not good enough|not acceptable|\mupset\M'),
      ('Says they have been ignored or kept waiting', 3, false, 'no response|no reply|not heard back|never heard|haven.?t heard|still waiting|been waiting|ignored|ignoring|(nobody|no one) (has )?(called|replied|responded|got back|contacted)|\mchas(ed|ing)\M|several times|many times|third time|again and again|how many times|waste of (my )?time'),
      ('Threatens to leave', 3, false, 'cancel (my|the|our)|close my account|take my business|go(ing)? elsewhere|switch (to|provider)|never (use|deal)|stop (using|paying)'),
      ('Asks for money back', 2, false, 'refund|money back|reimburse|compensation')
    ) AS v(theme, w, is_formal, re)
   WHERE txt ~ v.re;

  letters := length(regexp_replace(raw, '[^A-Za-z]', '', 'g'));
  upper_n := length(regexp_replace(raw, '[^A-Z]', '', 'g'));
  bangs := length(raw) - length(replace(raw, '!', ''));
  IF letters >= 30 AND upper_n::numeric / letters > 0.6 THEN score := score + 2; themes := array_append(themes, 'Shouting in capitals'); END IF;
  IF bangs >= 3 THEN score := score + 1; themes := array_append(themes, 'Strong emphasis'); END IF;

  -- a thank-you softens a mild message
  positive := txt ~ 'thank(s| you)|grateful|appreciate|great service|brilliant|excellent|lovely';
  IF positive AND NOT formal AND score < 8 THEN score := greatest(score - 3, 0); END IF;
  score := least(score, 30);

  RETURN jsonb_build_object('score', score, 'themes', to_jsonb(themes),
    'level', CASE WHEN formal THEN 'formal' WHEN score >= 8 THEN 'complaint' WHEN score >= 4 THEN 'unhappy' ELSE NULL END);
END $$;

CREATE OR REPLACE FUNCTION public.desk_complaint_rank(l text) RETURNS int
LANGUAGE sql IMMUTABLE AS $$ SELECT CASE l WHEN 'formal' THEN 3 WHEN 'complaint' THEN 2 WHEN 'unhappy' THEN 1 ELSE 0 END $$;

-- shared by the live trigger and the back-fill. quiet = true skips the note and the priority change.
CREATE OR REPLACE FUNCTION public.desk_complaint_apply(p_ticket uuid, p_text text, p_quiet boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE s jsonb := desk_complaint_scan(p_text); lvl text := s->>'level'; t desk_tickets; reasons text[]; label text;
BEGIN
  IF lvl IS NULL THEN RETURN; END IF;
  SELECT * INTO t FROM desk_tickets WHERE id = p_ticket FOR UPDATE;
  IF NOT FOUND THEN RETURN; END IF;
  -- an agent said "not a complaint": only a formal-complaint signal brings it back
  IF t.complaint_cleared_at IS NOT NULL AND lvl <> 'formal' THEN RETURN; END IF;
  SELECT coalesce(array_agg(x), '{}') INTO reasons FROM jsonb_array_elements_text(s->'themes') x;
  IF desk_complaint_rank(lvl) <= desk_complaint_rank(t.complaint_level) THEN
    UPDATE desk_tickets SET complaint_score = greatest(coalesce(complaint_score, 0), (s->>'score')::int),
      complaint_reasons = (SELECT coalesce(array_agg(DISTINCT r), '{}') FROM unnest(complaint_reasons || reasons) r)
     WHERE id = p_ticket AND complaint_level IS NOT NULL;
    RETURN;
  END IF;
  UPDATE desk_tickets SET complaint_level = lvl, complaint_score = (s->>'score')::int, complaint_reasons = reasons,
      complaint_at = now(), complaint_cleared_at = NULL, complaint_cleared_by = NULL,
      tags = CASE WHEN lvl IN ('complaint', 'formal') AND NOT ('complaint' = ANY (tags)) AND cardinality(tags) < 10 THEN array_append(tags, 'complaint') ELSE tags END,
      priority = CASE WHEN p_quiet THEN priority WHEN lvl = 'formal' THEN 'urgent' WHEN lvl = 'complaint' AND priority IN ('low', 'normal') THEN 'high' ELSE priority END,
      updated_at = now()
   WHERE id = p_ticket;
  IF NOT p_quiet THEN
    label := CASE lvl WHEN 'formal' THEN 'a formal complaint' WHEN 'complaint' THEN 'a complaint' ELSE 'an unhappy customer' END;
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery, created_at)
    VALUES (t.organization_id, t.id, 'system', 'Complaint check', 'Flagged as ' || label || ': ' || array_to_string(reasons, ', ') ||
      CASE WHEN lvl = 'formal' THEN '. Priority set to urgent' WHEN lvl = 'complaint' AND t.priority IN ('low', 'normal') THEN '. Priority raised to high' ELSE '' END, 'saved', clock_timestamp());
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.desk_complaint_trigger() RETURNS trigger
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE subj text;
BEGIN
  -- the subject counts with the first message only
  IF (SELECT count(*) FROM desk_messages WHERE ticket_id = NEW.ticket_id AND kind = 'customer') <= 1 THEN
    SELECT subject INTO subj FROM desk_tickets WHERE id = NEW.ticket_id;
  END IF;
  PERFORM desk_complaint_apply(NEW.ticket_id, coalesce(subj || E'\n', '') || NEW.body, false);
  RETURN NULL;
END $$;
DROP TRIGGER IF EXISTS trg_desk_complaint_scan ON public.desk_messages;
CREATE TRIGGER trg_desk_complaint_scan AFTER INSERT ON public.desk_messages
  FOR EACH ROW WHEN (NEW.kind = 'customer') EXECUTE FUNCTION public.desk_complaint_trigger();

-- agents: raise or clear the flag by hand
CREATE OR REPLACE FUNCTION public.desk_complaint_set(p_ticket uuid, p_on boolean) RETURNS void
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('edit'); t desk_tickets;
BEGIN
  SELECT * INTO t FROM desk_tickets WHERE id = p_ticket AND organization_id = o FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'ticket not found' USING ERRCODE = 'P0002'; END IF;
  IF p_on THEN
    UPDATE desk_tickets SET complaint_level = CASE WHEN complaint_level IN ('complaint', 'formal') THEN complaint_level ELSE 'complaint' END,
      complaint_reasons = (SELECT coalesce(array_agg(DISTINCT r), '{}') FROM unnest(complaint_reasons || ARRAY['Flagged by an agent']) r),
      complaint_at = coalesce(complaint_at, now()), complaint_cleared_at = NULL, complaint_cleared_by = NULL,
      tags = CASE WHEN NOT ('complaint' = ANY (tags)) AND cardinality(tags) < 10 THEN array_append(tags, 'complaint') ELSE tags END,
      updated_at = now() WHERE id = p_ticket;
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery, created_at)
    VALUES (o, p_ticket, 'system', desk_person(auth.uid()), 'Flagged as a complaint', 'saved', clock_timestamp());
  ELSE
    UPDATE desk_tickets SET complaint_level = NULL, complaint_cleared_at = now(), complaint_cleared_by = auth.uid(),
      tags = array_remove(tags, 'complaint'), updated_at = now() WHERE id = p_ticket;
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery, created_at)
    VALUES (o, p_ticket, 'system', desk_person(auth.uid()), 'Complaint flag cleared', 'saved', clock_timestamp());
  END IF;
END $$;

-- back-fill: scan the customer messages already on file (flags and tags only, no notes, no priority change)
DO $$
DECLARE r record; txt text;
BEGIN
  FOR r IN SELECT t.id, t.subject FROM desk_tickets t WHERE t.complaint_level IS NULL AND EXISTS (SELECT 1 FROM desk_messages m WHERE m.ticket_id = t.id AND m.kind = 'customer') LOOP
    PERFORM desk_complaint_apply(r.id, r.subject || E'\n' || (SELECT string_agg(body, E'\n') FROM desk_messages WHERE ticket_id = r.id AND kind = 'customer'), true);
  END LOOP;
END $$;

-- readers
CREATE OR REPLACE FUNCTION public.desk_ticket_list(p_filter jsonb DEFAULT '{}'::jsonb, p_limit integer DEFAULT 50, p_offset integer DEFAULT 0)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); me uuid := auth.uid();
  scope text := coalesce(p_filter->>'scope', 'all'); cat text := nullif(p_filter->>'category', ''); stk text := nullif(p_filter->>'status', '');
  pri text := nullif(p_filter->>'priority', ''); grp uuid := nullif(p_filter->>'group_id', '')::uuid; asg uuid := nullif(p_filter->>'assignee_id', '')::uuid;
  tg text := nullif(p_filter->>'tag', ''); ctc uuid := nullif(p_filter->>'contact_id', '')::uuid; q text := nullif(btrim(coalesce(p_filter->>'q', '')), '');
  cmp boolean := coalesce(p_filter->>'complaint', '') IN ('1', 'true');
  pat text; lim int := least(greatest(coalesce(p_limit, 50), 1), 100); off int := greatest(coalesce(p_offset, 0), 0);
  sts jsonb := desk_statuses_for(o); res jsonb;
BEGIN
  IF q IS NOT NULL THEN pat := '%' || replace(replace(replace(left(q, 100), '\', '\\'), '%', '\%'), '_', '\_') || '%'; END IF;
  WITH cat_keys AS (SELECT s->>'key' AS k FROM jsonb_array_elements(sts) s WHERE cat IS NULL OR s->>'category' = cat),
  f AS (
    SELECT t.* FROM desk_tickets t
     WHERE t.organization_id = o
       AND (cat IS NULL OR t.status_key IN (SELECT k FROM cat_keys)) AND (stk IS NULL OR t.status_key = stk)
       AND (pri IS NULL OR t.priority = pri) AND (grp IS NULL OR t.group_id = grp) AND (asg IS NULL OR t.assignee_id = asg)
       AND (ctc IS NULL OR t.contact_id = ctc) AND (tg IS NULL OR tg = ANY (t.tags))
       AND (NOT cmp OR t.complaint_level IS NOT NULL)
       AND (scope <> 'mine' OR t.assignee_id = me) AND (scope <> 'unassigned' OR t.assignee_id IS NULL)
       AND (q IS NULL OR t.subject ILIKE pat ESCAPE '\' OR t.number::text = ltrim(q, '#')
            OR EXISTS (SELECT 1 FROM desk_contacts c WHERE c.id = t.contact_id AND (c.name ILIKE pat ESCAPE '\' OR c.email ILIKE pat ESCAPE '\'))
            OR EXISTS (SELECT 1 FROM desk_messages m WHERE m.ticket_id = t.id AND m.kind <> 'system' AND m.body ILIKE pat ESCAPE '\'))
  ), page AS (SELECT f.*, count(*) OVER () AS total FROM f ORDER BY f.last_message_at DESC, f.number DESC LIMIT lim OFFSET off)
  SELECT jsonb_build_object('total', coalesce(max(p.total), 0), 'rows', coalesce(jsonb_agg(jsonb_build_object(
      'id', p.id, 'number', p.number, 'subject', p.subject, 'status_key', p.status_key, 'priority', p.priority, 'channel', p.channel, 'tags', p.tags,
      'assignee_id', p.assignee_id, 'assignee', desk_person(p.assignee_id), 'group_id', p.group_id, 'group', g.name,
      'contact', jsonb_build_object('id', c.id, 'name', c.name, 'email', c.email), 'complaint', p.complaint_level,
      'preview', (SELECT left(m.body, 140) FROM desk_messages m WHERE m.ticket_id = p.id AND m.kind <> 'system' ORDER BY m.created_at DESC LIMIT 1),
      'last_message_at', p.last_message_at, 'created_at', p.created_at) ORDER BY p.last_message_at DESC, p.number DESC), '[]'::jsonb))
    INTO res
    FROM page p JOIN desk_contacts c ON c.id = p.contact_id LEFT JOIN desk_groups g ON g.id = p.group_id;
  RETURN res || jsonb_build_object('statuses', sts);
END $$;

CREATE OR REPLACE FUNCTION public.desk_ticket_get(p_ticket uuid)
RETURNS jsonb LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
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
      'token', t.token, 'csat_score', t.csat_score, 'csat_comment', t.csat_comment,
      'complaint', CASE WHEN t.complaint_level IS NULL THEN NULL ELSE jsonb_build_object('level', t.complaint_level, 'score', t.complaint_score, 'reasons', t.complaint_reasons, 'at', t.complaint_at) END),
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

CREATE OR REPLACE FUNCTION public.desk_overview() RETURNS jsonb
LANGUAGE plpgsql STABLE SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE o uuid := desk_gate('view'); me uuid := auth.uid(); sts jsonb := desk_statuses_for(o);
BEGIN
  RETURN jsonb_build_object(
    'statuses', sts,
    'mine', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND t.assignee_id = me AND desk_status_category(o, t.status_key) IS DISTINCT FROM 'solved'),
    'unassigned', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND t.assignee_id IS NULL AND desk_status_category(o, t.status_key) IS DISTINCT FROM 'solved'),
    'open', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND desk_status_category(o, t.status_key) = 'open'),
    'waiting', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND desk_status_category(o, t.status_key) = 'waiting'),
    'solved', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND desk_status_category(o, t.status_key) = 'solved'),
    'complaints', (SELECT count(*) FROM desk_tickets t WHERE t.organization_id = o AND t.complaint_level IS NOT NULL AND desk_status_category(o, t.status_key) IS DISTINCT FROM 'solved'),
    'can_edit', core_has_perm(o, 'DESKVERGE', 'edit'), 'can_manage', core_has_perm(o, 'DESKVERGE', 'manage'), 'me', me);
END $$;

REVOKE ALL ON FUNCTION public.desk_complaint_scan(text), public.desk_complaint_rank(text), public.desk_complaint_apply(uuid, text, boolean), public.desk_complaint_trigger(), public.desk_complaint_set(uuid, boolean) FROM PUBLIC, anon, authenticated;
GRANT EXECUTE ON FUNCTION public.desk_complaint_set(uuid, boolean) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.desk_complaint_scan(text), public.desk_complaint_rank(text) TO service_role;
