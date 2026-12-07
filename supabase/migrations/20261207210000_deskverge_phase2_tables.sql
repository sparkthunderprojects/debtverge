/*
  DeskVerge phase 2, part 1: tables and columns for custom fields, help centre, customer ticket links,
  satisfaction ratings, snooze, followers, agent availability, round-robin teams, desk settings.
  Same lock-down as before: closed tables, gated functions, audit, no deletes.
*/
ALTER TABLE public.desk_tickets
  ADD COLUMN IF NOT EXISTS custom jsonb NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS snooze_until timestamptz,
  ADD COLUMN IF NOT EXISTS followers uuid[] NOT NULL DEFAULT '{}',
  ADD COLUMN IF NOT EXISTS token text NOT NULL DEFAULT encode(extensions.gen_random_bytes(16), 'hex'),
  ADD COLUMN IF NOT EXISTS csat_score int CHECK (csat_score BETWEEN 1 AND 5),
  ADD COLUMN IF NOT EXISTS csat_comment text CHECK (length(csat_comment) <= 1000),
  ADD COLUMN IF NOT EXISTS csat_at timestamptz;
CREATE UNIQUE INDEX IF NOT EXISTS desk_tickets_token_key ON public.desk_tickets (token);

ALTER TABLE public.desk_groups ADD COLUMN IF NOT EXISTS round_robin boolean NOT NULL DEFAULT false;
ALTER TABLE public.desk_replies ADD COLUMN IF NOT EXISTS actions jsonb NOT NULL DEFAULT '{}';
ALTER TABLE public.desk_settings
  ADD COLUMN IF NOT EXISTS brand_name text CHECK (length(brand_name) <= 80),
  ADD COLUMN IF NOT EXISTS portal_key text,
  ADD COLUMN IF NOT EXISTS portal_enabled boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS portal_intro text CHECK (length(portal_intro) <= 500),
  ADD COLUMN IF NOT EXISTS auto_reply_enabled boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS auto_reply_text text CHECK (length(auto_reply_text) <= 2000),
  ADD COLUMN IF NOT EXISTS auto_close_days int NOT NULL DEFAULT 0 CHECK (auto_close_days BETWEEN 0 AND 365),
  ADD COLUMN IF NOT EXISTS csat_enabled boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS escalate_overdue boolean NOT NULL DEFAULT false;
CREATE UNIQUE INDEX IF NOT EXISTS desk_settings_portal_key ON public.desk_settings (portal_key) WHERE portal_key IS NOT NULL;

CREATE TABLE IF NOT EXISTS public.desk_fields (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL,
  key text NOT NULL CHECK (key ~ '^[a-z][a-z0-9_]{1,30}$'),
  label text NOT NULL CHECK (length(btrim(label)) BETWEEN 2 AND 60),
  kind text NOT NULL CHECK (kind IN ('text','number','date','select','checkbox')),
  options text[] NOT NULL DEFAULT '{}', is_required boolean NOT NULL DEFAULT false,
  sort_order int NOT NULL DEFAULT 0, is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organization_id, key));

CREATE TABLE IF NOT EXISTS public.desk_categories (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL,
  name text NOT NULL CHECK (length(btrim(name)) BETWEEN 2 AND 80),
  description text CHECK (length(description) <= 300), sort_order int NOT NULL DEFAULT 0, is_active boolean NOT NULL DEFAULT true,
  created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now());

CREATE TABLE IF NOT EXISTS public.desk_articles (
  id uuid PRIMARY KEY DEFAULT gen_random_uuid(), organization_id uuid NOT NULL, category_id uuid,
  title text NOT NULL CHECK (length(btrim(title)) BETWEEN 3 AND 150),
  slug text NOT NULL CHECK (slug ~ '^[a-z0-9][a-z0-9-]{1,80}$'),
  body text NOT NULL CHECK (length(btrim(body)) BETWEEN 1 AND 30000),
  is_published boolean NOT NULL DEFAULT false, is_active boolean NOT NULL DEFAULT true,
  views int NOT NULL DEFAULT 0, helpful_yes int NOT NULL DEFAULT 0, helpful_no int NOT NULL DEFAULT 0,
  created_by uuid, created_at timestamptz NOT NULL DEFAULT now(), updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (organization_id, slug));

CREATE TABLE IF NOT EXISTS public.desk_agents (
  organization_id uuid NOT NULL, user_id uuid NOT NULL,
  available boolean NOT NULL DEFAULT true, max_open int NOT NULL DEFAULT 20 CHECK (max_open BETWEEN 1 AND 500),
  updated_at timestamptz NOT NULL DEFAULT now(), PRIMARY KEY (organization_id, user_id));

DO $t$ DECLARE tbl text; BEGIN
  FOREACH tbl IN ARRAY ARRAY['desk_fields','desk_categories','desk_articles','desk_agents'] LOOP
    EXECUTE format('ALTER TABLE public.%I ENABLE ROW LEVEL SECURITY', tbl);
    EXECUTE format('REVOKE ALL ON public.%I FROM PUBLIC, anon, authenticated', tbl);
    EXECUTE format('GRANT SELECT ON public.%I TO service_role', tbl);
    BEGIN EXECUTE format('CREATE POLICY deny_all_clients ON public.%I AS RESTRICTIVE FOR ALL TO anon, authenticated USING (false) WITH CHECK (false)', tbl);
    EXCEPTION WHEN duplicate_object THEN NULL; END;
    BEGIN EXECUTE format('CREATE TRIGGER trg_no_delete BEFORE DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_no_delete()', tbl);
    EXCEPTION WHEN duplicate_object THEN NULL; END;
    BEGIN EXECUTE format('CREATE TRIGGER trg_audit_row AFTER INSERT OR UPDATE OR DELETE ON public.%I FOR EACH ROW EXECUTE FUNCTION public.dv_audit_row()', tbl);
    EXCEPTION WHEN duplicate_object THEN NULL; END;
  END LOOP;
END $t$;
