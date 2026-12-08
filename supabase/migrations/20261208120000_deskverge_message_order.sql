-- Automatic messages are stamped after the customer message that triggered them, so they read in the right order.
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
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery, created_at)
    VALUES (t.organization_id, t.id, 'system', 'Automation', 'Rule applied: ' || array_to_string(applied, ', '), 'saved', clock_timestamp());
  END IF;
  SELECT * INTO t FROM desk_tickets WHERE id = NEW.ticket_id;
  IF t.assignee_id IS NULL AND t.group_id IS NOT NULL THEN
    SELECT round_robin INTO rr FROM desk_groups WHERE id = t.group_id;
    IF rr THEN
      pick := desk_pick_agent(t.organization_id, t.group_id);
      IF pick IS NOT NULL THEN
        UPDATE desk_tickets SET assignee_id = pick WHERE id = t.id;
        INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery, created_at)
        VALUES (t.organization_id, t.id, 'system', 'Automation', 'Assigned to ' || coalesce(desk_person(pick), 'an agent') || ' (team round-robin)', 'saved', clock_timestamp());
      END IF;
    END IF;
  END IF;
  SELECT * INTO s FROM desk_settings WHERE organization_id = t.organization_id;
  IF s.auto_reply_enabled THEN
    txt := coalesce(s.auto_reply_text, 'Hi {first_name}, thanks for getting in touch. We have your message (ticket #{ticket_number}) and will reply as soon as we can.');
    txt := replace(replace(replace(txt, '{first_name}', split_part(coalesce(c.name, 'there'), ' ', 1)), '{customer_name}', coalesce(c.name, 'there')), '{ticket_number}', t.number::text);
    INSERT INTO desk_messages (organization_id, ticket_id, kind, author_name, body, delivery, created_at)
    VALUES (t.organization_id, t.id, 'agent', coalesce(s.brand_name, 'Support'), left(txt, 2000), 'saved', clock_timestamp());
  END IF;
  RETURN NEW;
END $$;
