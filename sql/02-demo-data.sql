-- Optional: seed example data for quick-start demos.
-- Run AFTER 01-setup.sql if you want to try the allowlist + cache features
-- without waiting for real traffic.

-- ------------------------------------------------------------------
-- 1. Pre-populate a conservative domain allowlist (uncomment to enable)
-- ------------------------------------------------------------------
-- By default the allowlist table is empty, which means every domain is
-- allowed. Uncommenting these INSERTs switches the agent into a strict
-- "only allowed domains" mode — useful for scoped research assistants.

-- INSERT INTO public.firecrawl_allowed_domains (domain, reason, added_by) VALUES
--   ('firecrawl.dev',         'Firecrawl product docs',        'demo'),
--   ('docs.firecrawl.dev',    'Firecrawl API reference',       'demo'),
--   ('n8n.io',                'n8n product site',              'demo'),
--   ('docs.n8n.io',           'n8n documentation',             'demo'),
--   ('blog.n8n.io',           'n8n blog / release notes',      'demo'),
--   ('community.n8n.io',      'n8n community forum',           'demo'),
--   ('github.com',            'Open-source references',        'demo')
-- ON CONFLICT (domain) DO NOTHING;

-- ------------------------------------------------------------------
-- 2. Starter session budget (optional — used if you implement quotas)
-- ------------------------------------------------------------------
-- The credit_ledger is the source of truth. This view makes it easy
-- to query "how many credits did session X spend today?".
CREATE OR REPLACE VIEW public.v_firecrawl_session_spend AS
SELECT
  session_id,
  operation,
  SUM(credits_used)                    AS total_credits,
  COUNT(*)                             AS call_count,
  COUNT(*) FILTER (WHERE status != 'ok') AS error_count,
  MIN(created_at)                      AS first_call_at,
  MAX(created_at)                      AS last_call_at
FROM public.firecrawl_credit_ledger
GROUP BY session_id, operation;

GRANT SELECT ON public.v_firecrawl_session_spend TO firecrawl_agent_rw;

-- Convenience view: total spend per session (rollup across operations)
CREATE OR REPLACE VIEW public.v_firecrawl_session_totals AS
SELECT
  session_id,
  SUM(credits_used)   AS total_credits,
  COUNT(*)            AS total_calls,
  MIN(created_at)     AS session_started_at,
  MAX(created_at)     AS last_activity_at
FROM public.firecrawl_credit_ledger
GROUP BY session_id
ORDER BY MAX(created_at) DESC;

GRANT SELECT ON public.v_firecrawl_session_totals TO firecrawl_agent_rw;

-- ------------------------------------------------------------------
-- 3. Nightly cleanup helpers (layer 10 — memory hygiene)
-- ------------------------------------------------------------------
-- Run these on a cron (e.g. pg_cron, n8n Schedule Trigger) to keep
-- the tables bounded.

-- Delete chat history older than 30 days
-- DELETE FROM public.n8n_chat_histories
-- WHERE (message->>'timestamp')::timestamptz < NOW() - INTERVAL '30 days';

-- Expire scrape cache older than 7 days (hot TTL is 24h; this removes
-- rows that haven't been refreshed for a week)
-- DELETE FROM public.firecrawl_scrape_cache
-- WHERE scraped_at < NOW() - INTERVAL '7 days';

-- Trim ledger to last 90 days (keep recent analytics, drop old rows)
-- DELETE FROM public.firecrawl_credit_ledger
-- WHERE created_at < NOW() - INTERVAL '90 days';
