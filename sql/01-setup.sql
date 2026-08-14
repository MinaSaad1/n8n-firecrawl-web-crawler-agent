-- Run these in your Postgres (Supabase, RDS, self-hosted) before activating the workflows.
-- Everything is idempotent — safe to re-run.

-- ------------------------------------------------------------------
-- 1. Scoped role for the Firecrawl agent (writes ledger + cache only)
-- ------------------------------------------------------------------
-- Use a distinct role so the agent's Postgres credential has only the
-- permissions it needs — this is layer 4 of the catalog security model.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = 'firecrawl_agent_rw') THEN
    CREATE ROLE firecrawl_agent_rw LOGIN PASSWORD 'CHANGE_ME_STRONG_PASSWORD';
  END IF;
END
$$;

GRANT CONNECT ON DATABASE postgres TO firecrawl_agent_rw;
GRANT USAGE ON SCHEMA public TO firecrawl_agent_rw;

-- ------------------------------------------------------------------
-- 2. Chat memory table (shared catalog convention)
-- ------------------------------------------------------------------
-- Postgres Chat Memory node writes here. Keyed by sessionId from the
-- Chat Trigger so conversations stay isolated.
CREATE TABLE IF NOT EXISTS public.n8n_chat_histories (
  id          BIGSERIAL PRIMARY KEY,
  session_id  TEXT NOT NULL,
  message     JSONB NOT NULL
);
CREATE INDEX IF NOT EXISTS n8n_chat_histories_session_idx
  ON public.n8n_chat_histories (session_id);

-- Memory needs INSERT/SELECT:
GRANT SELECT, INSERT, DELETE ON public.n8n_chat_histories TO firecrawl_agent_rw;
GRANT USAGE, SELECT ON SEQUENCE public.n8n_chat_histories_id_seq TO firecrawl_agent_rw;

-- ------------------------------------------------------------------
-- 3. Credit ledger — tracks every Firecrawl API call + credit burn
-- ------------------------------------------------------------------
-- Every sub-workflow writes one row per call. The agent can query
-- this via the check_credits tool to enforce its own budget.
CREATE TABLE IF NOT EXISTS public.firecrawl_credit_ledger (
  id             BIGSERIAL PRIMARY KEY,
  session_id     TEXT NOT NULL,
  execution_id   TEXT,
  operation      TEXT NOT NULL,
  credits_used   INTEGER NOT NULL DEFAULT 0,
  url            TEXT,
  status         TEXT NOT NULL DEFAULT 'ok',
  error_message  TEXT,
  metadata       JSONB,
  created_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS firecrawl_ledger_session_idx
  ON public.firecrawl_credit_ledger (session_id, created_at DESC);
CREATE INDEX IF NOT EXISTS firecrawl_ledger_op_idx
  ON public.firecrawl_credit_ledger (operation);

GRANT SELECT, INSERT ON public.firecrawl_credit_ledger TO firecrawl_agent_rw;
GRANT USAGE, SELECT ON SEQUENCE public.firecrawl_credit_ledger_id_seq TO firecrawl_agent_rw;

-- ------------------------------------------------------------------
-- 4. Scrape cache — 24h TTL on scrape/batch_scrape results
-- ------------------------------------------------------------------
-- Repeat research on the same URL within 24h returns cached markdown
-- instead of burning another Firecrawl credit. Keyed by a SHA-256 hash
-- of the URL so identical URLs with different casing/tracking collide
-- only when intended.
CREATE TABLE IF NOT EXISTS public.firecrawl_scrape_cache (
  url_hash     TEXT PRIMARY KEY,
  url          TEXT NOT NULL,
  title        TEXT,
  markdown     TEXT,
  links        JSONB,
  metadata     JSONB,
  scraped_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS firecrawl_cache_url_idx
  ON public.firecrawl_scrape_cache (url);
CREATE INDEX IF NOT EXISTS firecrawl_cache_scraped_at_idx
  ON public.firecrawl_scrape_cache (scraped_at DESC);

GRANT SELECT, INSERT, UPDATE, DELETE ON public.firecrawl_scrape_cache TO firecrawl_agent_rw;

-- ------------------------------------------------------------------
-- 5. Domain allowlist (OPTIONAL — layer 6 of security framework)
-- ------------------------------------------------------------------
-- If this table has rows, the scrape/crawl sub-workflows refuse to
-- fetch URLs whose hostname isn't in the allowlist. If the table is
-- empty, all domains are allowed (default behavior).
CREATE TABLE IF NOT EXISTS public.firecrawl_allowed_domains (
  domain       TEXT PRIMARY KEY,
  reason       TEXT,
  added_by     TEXT,
  created_at   TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

GRANT SELECT ON public.firecrawl_allowed_domains TO firecrawl_agent_rw;

-- ------------------------------------------------------------------
-- 6. Sources cache — persists research sources across conversations
-- ------------------------------------------------------------------
-- Every citation the agent produces goes here. Lets you review what
-- the agent cited across all conversations + build a private corpus.
CREATE TABLE IF NOT EXISTS public.firecrawl_sources (
  id           BIGSERIAL PRIMARY KEY,
  session_id   TEXT NOT NULL,
  url          TEXT NOT NULL,
  title        TEXT,
  snippet      TEXT,
  cited_at     TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
CREATE INDEX IF NOT EXISTS firecrawl_sources_session_idx
  ON public.firecrawl_sources (session_id, cited_at DESC);

GRANT SELECT, INSERT ON public.firecrawl_sources TO firecrawl_agent_rw;
GRANT USAGE, SELECT ON SEQUENCE public.firecrawl_sources_id_seq TO firecrawl_agent_rw;

-- ------------------------------------------------------------------
-- 7. Default-privileges hook (future tables in public)
-- ------------------------------------------------------------------
ALTER DEFAULT PRIVILEGES IN SCHEMA public
  GRANT SELECT ON TABLES TO firecrawl_agent_rw;
