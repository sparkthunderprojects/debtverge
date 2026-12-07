-- Communications report: volumes, response times, busiest times, tags and teammates for a date range.
-- Manager only. Read-only aggregate; no new tables. Counts agent replies as outbound, sender_type 'agent',
-- not failed, not private notes. Times are UK time. Replies are looked for up to 14 days after the range ends.
CREATE OR REPLACE FUNCTION public.dv_comms_report(p_from date, p_to date) RETURNS jsonb
LANGUAGE plpgsql SECURITY DEFINER SET search_path TO 'public', 'pg_temp' AS $$
DECLARE
  o uuid := dv_reply_gate();
  t0 timestamptz; t1 timestamptz; t2 timestamptz;
  totals jsonb; heat jsonb; tags jsonb; mates jsonb; chans jsonb;
BEGIN
  IF NOT dv_is_manager(o) THEN RAISE EXCEPTION 'reports are for managers' USING ERRCODE = '42501'; END IF;
  IF p_from IS NULL OR p_to IS NULL OR p_to < p_from OR p_to - p_from > 366 THEN RAISE EXCEPTION 'choose a date range of up to a year' USING ERRCODE = '22023'; END IF;
  t0 := p_from::timestamp AT TIME ZONE 'Europe/London';
  t1 := (p_to + 1)::timestamp AT TIME ZONE 'Europe/London';
  t2 := t1 + interval '14 days';

  CREATE TEMP TABLE IF NOT EXISTS _rep_msgs (thread_id uuid, direction text, sender_type text, agent_name text, channel text, created_at timestamptz, status text) ON COMMIT DROP;
  TRUNCATE _rep_msgs;
  INSERT INTO _rep_msgs
  SELECT c.thread_id, c.direction, c.sender_type, c.agent_name, c.channel, c.created_at, c.status
    FROM debtverge_communications c JOIN debt_cases d ON d.id = c.case_id
   WHERE d.organization_id = o AND d.deleted_at IS NULL AND c.deleted_at IS NULL AND c.thread_id IS NOT NULL
     AND c.channel <> 'internal_note' AND c.created_at >= t0 AND c.created_at < t2;

  -- reply facts for every inbound message that arrived in the range
  CREATE TEMP TABLE IF NOT EXISTS _rep_resp (thread_id uuid, at timestamptz, channel text, replied_at timestamptz, replier text) ON COMMIT DROP;
  TRUNCATE _rep_resp;
  INSERT INTO _rep_resp
  SELECT i.thread_id, i.created_at, i.channel, r.created_at, coalesce(nullif(btrim(r.agent_name), ''), 'Unknown')
    FROM _rep_msgs i
    LEFT JOIN LATERAL (SELECT m.created_at, m.agent_name FROM _rep_msgs m
                        WHERE m.thread_id = i.thread_id AND m.direction = 'outbound' AND m.sender_type = 'agent'
                          AND coalesce(m.status, '') <> 'failed' AND m.created_at > i.created_at
                        ORDER BY m.created_at LIMIT 1) r ON true
   WHERE i.direction = 'inbound' AND i.created_at < t1;

  -- conversations that began in the range, with first inbound and first agent reply
  CREATE TEMP TABLE IF NOT EXISTS _rep_th (thread_id uuid, first_at timestamptz, first_in timestamptz, first_reply timestamptz) ON COMMIT DROP;
  TRUNCATE _rep_th;
  INSERT INTO _rep_th
  SELECT g.thread_id, g.first_at, g.first_in,
         (SELECT min(m.created_at) FROM debtverge_communications m
           WHERE m.thread_id = g.thread_id AND m.deleted_at IS NULL AND m.direction = 'outbound' AND m.sender_type = 'agent'
             AND m.channel <> 'internal_note' AND coalesce(m.status, '') <> 'failed' AND g.first_in IS NOT NULL AND m.created_at > g.first_in)
    FROM (SELECT c.thread_id, min(c.created_at) AS first_at, min(c.created_at) FILTER (WHERE c.direction = 'inbound') AS first_in
            FROM debtverge_communications c JOIN debt_cases d ON d.id = c.case_id
           WHERE d.organization_id = o AND d.deleted_at IS NULL AND c.deleted_at IS NULL AND c.thread_id IS NOT NULL AND c.channel <> 'internal_note'
           GROUP BY c.thread_id) g
   WHERE g.first_at >= t0 AND g.first_at < t1;

  SELECT jsonb_build_object(
    'new_conversations', (SELECT count(*) FROM _rep_th),
    'client_messages', (SELECT count(*) FROM _rep_resp),
    'agent_replies', (SELECT count(*) FROM _rep_msgs WHERE direction = 'outbound' AND sender_type = 'agent' AND coalesce(status, '') <> 'failed' AND created_at < t1),
    'answered_pct', (SELECT CASE WHEN count(*) = 0 THEN NULL ELSE round(100.0 * count(replied_at) / count(*), 1) END FROM _rep_resp),
    'avg_response_minutes', (SELECT round((avg(extract(epoch FROM replied_at - at)) / 60)::numeric, 1) FROM _rep_resp WHERE replied_at IS NOT NULL),
    'median_response_minutes', (SELECT round((percentile_cont(0.5) WITHIN GROUP (ORDER BY extract(epoch FROM replied_at - at)) / 60)::numeric, 1) FROM _rep_resp WHERE replied_at IS NOT NULL),
    'avg_first_reply_hours', (SELECT round((avg(extract(epoch FROM first_reply - first_in)) / 3600)::numeric, 2) FROM _rep_th WHERE first_reply IS NOT NULL),
    'first_reply_within_1h_pct', (SELECT CASE WHEN count(*) = 0 THEN NULL ELSE round(100.0 * count(*) FILTER (WHERE first_reply IS NOT NULL AND first_reply - first_in <= interval '1 hour') / count(*), 1) END FROM _rep_th WHERE first_in IS NOT NULL),
    'waiting_no_reply', (SELECT count(*) FROM _rep_th WHERE first_in IS NOT NULL AND first_reply IS NULL)
  ) INTO totals;

  SELECT coalesce(jsonb_agg(jsonb_build_object('dow', dow, 'band', band, 'n', n) ORDER BY dow, band), '[]'::jsonb) INTO heat
    FROM (SELECT (extract(isodow FROM at AT TIME ZONE 'Europe/London')::int - 1) AS dow,
                 (extract(hour FROM at AT TIME ZONE 'Europe/London')::int / 2) AS band, count(*) AS n
            FROM _rep_resp GROUP BY 1, 2) h;

  SELECT coalesce(jsonb_agg(jsonb_build_object('channel', channel, 'n', n) ORDER BY n DESC), '[]'::jsonb) INTO chans
    FROM (SELECT channel, count(*) AS n FROM _rep_resp GROUP BY channel) c;

  SELECT coalesce(jsonb_agg(jsonb_build_object('tag', tag, 'n', n) ORDER BY n DESC, tag), '[]'::jsonb) INTO tags
    FROM (SELECT coalesce(x.tag, '(no tag)') AS tag, count(*) AS n
            FROM (SELECT DISTINCT thread_id FROM _rep_msgs WHERE created_at < t1) a
            LEFT JOIN dv_thread_labels l ON l.thread_id = a.thread_id AND l.organization_id = o
            LEFT JOIN LATERAL unnest(CASE WHEN coalesce(array_length(l.tags, 1), 0) = 0 THEN ARRAY[NULL::text] ELSE l.tags END) x(tag) ON true
           GROUP BY 1 ORDER BY 2 DESC LIMIT 20) q;

  SELECT coalesce(jsonb_agg(jsonb_build_object('name', name, 'replies', replies, 'conversations', convs, 'share_pct', share,
           'avg_response_minutes', avg_min) ORDER BY replies DESC), '[]'::jsonb) INTO mates
    FROM (SELECT s.name, count(*) AS replies, count(DISTINCT s.thread_id) AS convs,
                 round(100.0 * count(*) / nullif(sum(count(*)) OVER (), 0), 1) AS share,
                 (SELECT round((avg(extract(epoch FROM r.replied_at - r.at)) / 60)::numeric, 1) FROM _rep_resp r
                   WHERE r.replied_at IS NOT NULL AND r.replier = s.name) AS avg_min
            FROM (SELECT coalesce(nullif(btrim(m.agent_name), ''), 'Unknown') AS name, m.thread_id
                    FROM _rep_msgs m
                   WHERE m.direction = 'outbound' AND m.sender_type = 'agent' AND coalesce(m.status, '') <> 'failed' AND m.created_at < t1) s
           GROUP BY s.name LIMIT 50) t;

  RETURN jsonb_build_object('from', p_from, 'to', p_to, 'totals', totals, 'heat', heat, 'channels', chans, 'tags', tags, 'teammates', mates);
END $$;
REVOKE ALL ON FUNCTION public.dv_comms_report(date, date) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.dv_comms_report(date, date) TO authenticated;
