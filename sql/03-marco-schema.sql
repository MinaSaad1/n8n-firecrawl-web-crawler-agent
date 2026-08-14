-- Marco's Local Lead Hunter — dedicated schema for Challenge Case 3.
-- Run this AFTER 01-setup.sql.

-- ------------------------------------------------------------------
-- 1. The leads table — Marco's self-building CRM
-- ------------------------------------------------------------------
-- One row per unique business per target area. Updated weekly when
-- the agent finds the same business again (last_seen_at refreshes).
CREATE TABLE IF NOT EXISTS public.marco_leads (
  id                      BIGSERIAL PRIMARY KEY,

  -- Identity
  business_name           TEXT NOT NULL,
  category                TEXT NOT NULL,        -- dentist | restaurant | salon | fitness | ...
  area                    TEXT NOT NULL,        -- e.g. "Boston, MA"

  -- Contact
  phone                   TEXT,
  email                   TEXT,
  website_url             TEXT,
  maps_url                TEXT,
  address                 TEXT,

  -- Business health (the "thriving" signals)
  review_count            INTEGER,
  avg_rating              NUMERIC(3,2),

  -- Website weakness (the "needs redesign" signals)
  has_website             BOOLEAN,
  has_https               BOOLEAN,
  has_mobile_viewport     BOOLEAN,
  last_copyright_year     INTEGER,
  cms_detected            TEXT,                 -- WordPress | Wix | Squarespace | custom | unknown
  design_era              TEXT,                 -- 'pre-2015' | '2015-2020' | 'modern'
  website_quality_score   SMALLINT CHECK (website_quality_score BETWEEN 1 AND 5),

  -- The composite lead score = thriving × bad_website
  -- 5 = many 5-star reviews AND terrible website (Marco's dream lead)
  -- 1 = few reviews OR modern website (skip)
  lead_score              SMALLINT CHECK (lead_score BETWEEN 1 AND 5),

  -- Outreach helpers (the "additional value" the agent generates)
  pain_point_hook         TEXT,                 -- 1-line personalized opener
  pitch_email_draft       TEXT,                 -- 3-line ready-to-send email body
  before_screenshot_url   TEXT,                 -- Firecrawl screenshot URL for the pitch

  -- Provenance
  sources                 JSONB,                -- [{url, type}] — where this data came from
  discovered_at           TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  last_seen_at            TIMESTAMPTZ NOT NULL DEFAULT NOW(),

  -- Marco's CRM fields (for him to fill in)
  contacted               BOOLEAN NOT NULL DEFAULT FALSE,
  contacted_at            TIMESTAMPTZ,
  responded               BOOLEAN NOT NULL DEFAULT FALSE,
  won                     BOOLEAN NOT NULL DEFAULT FALSE,
  notes                   TEXT,

  UNIQUE (business_name, area)
);

CREATE INDEX IF NOT EXISTS marco_leads_score_idx
  ON public.marco_leads (lead_score DESC, discovered_at DESC);
CREATE INDEX IF NOT EXISTS marco_leads_category_idx
  ON public.marco_leads (category);
CREATE INDEX IF NOT EXISTS marco_leads_contacted_idx
  ON public.marco_leads (contacted, lead_score DESC);
CREATE INDEX IF NOT EXISTS marco_leads_area_idx
  ON public.marco_leads (area, lead_score DESC);

GRANT SELECT, INSERT, UPDATE ON public.marco_leads TO firecrawl_agent_rw;
GRANT USAGE, SELECT ON SEQUENCE public.marco_leads_id_seq TO firecrawl_agent_rw;

-- ------------------------------------------------------------------
-- 2. Run log — weekly audit trail of the hunter workflow
-- ------------------------------------------------------------------
-- One row per scheduled run. Useful for "how many leads last month?"
-- and for surfacing runs that failed vs succeeded.
CREATE TABLE IF NOT EXISTS public.marco_runs (
  id                BIGSERIAL PRIMARY KEY,
  area              TEXT NOT NULL,
  categories        TEXT[] NOT NULL,
  credit_cap        INTEGER,
  leads_discovered  INTEGER NOT NULL DEFAULT 0,
  leads_new         INTEGER NOT NULL DEFAULT 0,
  leads_updated     INTEGER NOT NULL DEFAULT 0,
  credits_used      INTEGER NOT NULL DEFAULT 0,
  status            TEXT NOT NULL DEFAULT 'ok',    -- 'ok' | 'partial' | 'error'
  notes             TEXT,
  started_at        TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  completed_at      TIMESTAMPTZ
);

CREATE INDEX IF NOT EXISTS marco_runs_started_idx
  ON public.marco_runs (started_at DESC);

GRANT SELECT, INSERT, UPDATE ON public.marco_runs TO firecrawl_agent_rw;
GRANT USAGE, SELECT ON SEQUENCE public.marco_runs_id_seq TO firecrawl_agent_rw;

-- ------------------------------------------------------------------
-- 3. Convenience views
-- ------------------------------------------------------------------

-- Top 20 untouched high-priority leads — the morning coffee view
CREATE OR REPLACE VIEW public.v_marco_priority_leads AS
SELECT id, business_name, category, area, phone, email, website_url,
       review_count, avg_rating, website_quality_score, lead_score,
       pain_point_hook, pitch_email_draft, discovered_at
FROM public.marco_leads
WHERE contacted = FALSE
  AND lead_score >= 4
ORDER BY lead_score DESC, review_count DESC NULLS LAST, discovered_at DESC
LIMIT 20;

GRANT SELECT ON public.v_marco_priority_leads TO firecrawl_agent_rw;

-- Weekly roll-up — for the email digest and for tracking pipeline health
CREATE OR REPLACE VIEW public.v_marco_weekly_summary AS
SELECT
  date_trunc('week', discovered_at)::date    AS week_starting,
  category,
  area,
  COUNT(*)                                    AS leads_found,
  COUNT(*) FILTER (WHERE lead_score >= 4)     AS high_priority,
  AVG(lead_score)::NUMERIC(3,2)               AS avg_lead_score,
  AVG(website_quality_score)::NUMERIC(3,2)    AS avg_website_quality,
  COUNT(*) FILTER (WHERE contacted)           AS contacted,
  COUNT(*) FILTER (WHERE responded)           AS responded,
  COUNT(*) FILTER (WHERE won)                 AS won
FROM public.marco_leads
GROUP BY 1, 2, 3
ORDER BY 1 DESC, 2, 3;

GRANT SELECT ON public.v_marco_weekly_summary TO firecrawl_agent_rw;

-- ------------------------------------------------------------------
-- 4. Seed categories Marco cares about (optional — for auto-population)
-- ------------------------------------------------------------------
-- The workflow takes categories as a parameter, so seeding isn't
-- required. This is purely documentation of Marco's ideal targets.
COMMENT ON TABLE public.marco_leads IS
  'Local businesses with thriving reviews + outdated websites. Target categories: dentists, restaurants, salons, fitness studios, chiropractors, pet groomers, small-town law firms, independent real estate agents.';
