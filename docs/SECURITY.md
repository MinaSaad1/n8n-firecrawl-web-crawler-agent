# Security

Applies the catalog's layered defense model (see [docs/security-framework.md](https://github.com/MinaSaad1/n8n-ai-agents/blob/main/docs/security-framework.md)) to a web-crawler agent. Scraping the open web is fundamentally different from querying your own data, so Layer 3 (data-source RLS) is replaced with a domain allowlist + robots.txt respect, and Layer 5 (PII masking) covers output-side scrubbing instead of column-level masks.

| # | Layer | Default state | What enforces it |
|---|---|---|---|
| 1 | Auth | Chat: public, Webhook: unauth | Chat trigger `public` flag; webhook `Header Auth` option |
| 2 | Identity passthrough | On | `sessionId` propagates to every sub-workflow call |
| 3 | Data-source scoping | Off by default | `firecrawl_allowed_domains` table (empty = all allowed) + robots.txt signals from Firecrawl |
| 4 | Scoped role | On | `firecrawl_agent_rw` Postgres role, only 4 tables |
| 5 | PII masking | Off by default | Opt-in output filter documented below |
| 6 | Query guards | On | Code-node input validation + URL hostname check + hard caps |
| 7 | Audit + rate limit | On | `firecrawl_credit_ledger` records every call; per-session credit cap |
| 8 | Output filter | On | Post-processor strips `javascript:` and data URLs from markdown |
| 9 | Cost caps | On | `maxIterations: 12`, per-operation URL/page caps, session credit cap |
| 10 | Memory hygiene | Manual | Nightly cleanup SQL documented below |

## Layer 1: Authentication

**Chat trigger (default):** `public: true`. Anyone with the URL can chat. Fine for personal use and demos; not fine for anything with a sensitive credit budget.

**Production hardening:**

1. Set `public: false` on the Chat Trigger.
2. Embed via the `@n8n/chat` widget with a JWT in `metadata` (n8n exposes this via `$('When chat message received').item.json.metadata`).
3. Add a Code node immediately after the trigger that validates the JWT and rejects unsigned/stale tokens.

**Webhook:** Default is unauthenticated. Enable `Header Auth` on the webhook node (n8n UI → webhook node → Authentication → Header Auth) with a shared secret. For public deployments put the webhook behind an API gateway (Cloudflare Worker, AWS API Gateway, Vercel edge fn) and enforce rate limits + IP allowlists at the edge.

## Layer 2: Identity passthrough

Every tool call injects the caller's `sessionId` (chat) or request-provided `session_id` (webhook) as a parameter. Every sub-workflow logs that session_id to the ledger. Result: you can always answer "which session burned those 300 credits?" by querying `firecrawl_credit_ledger GROUP BY session_id`.

The webhook workflow auto-generates `session_id` per request if the caller omits it. Callers who want conversation-scoped ledger aggregation must supply a stable `session_id`.

## Layer 3: Data-source scoping (domain allowlist + robots.txt)

**Domain allowlist (optional):** `firecrawl_allowed_domains` table. If it has any rows, `scrape_url` refuses to fetch URLs whose hostname doesn't match. If the table is empty, all domains are allowed. Check is done in `03-sub-scrape-cached.json` (`Check Allowlist` → `Allowlist Guard` nodes).

To switch to strict mode:

```sql
INSERT INTO public.firecrawl_allowed_domains (domain, reason, added_by) VALUES
  ('firecrawl.dev',  'Firecrawl docs',  'alice'),
  ('docs.n8n.io',    'n8n docs',        'alice'),
  ('blog.n8n.io',    'n8n blog',        'alice')
ON CONFLICT (domain) DO NOTHING;
```

Note: the allowlist is currently applied only in `scrape_url`. For full enforcement, extend `batch_scrape` and `crawl_site` sub-workflows with the same guard, the pattern copies directly.

**robots.txt:** Firecrawl respects `robots.txt` server-side and returns errors on disallowed URLs. The agent is instructed in the system prompt to surface any "blocked" error to the user rather than attempt alternative extractions.

## Layer 4: Scoped Postgres role

`sql/01-setup.sql` creates `firecrawl_agent_rw` with grants limited to:

- `SELECT / INSERT / DELETE` on `n8n_chat_histories` (memory)
- `SELECT / INSERT` on `firecrawl_credit_ledger`
- `SELECT / INSERT / UPDATE / DELETE` on `firecrawl_scrape_cache`
- `SELECT` on `firecrawl_allowed_domains`
- `SELECT / INSERT` on `firecrawl_sources`

No access to `pg_catalog`, no access to any other application schemas, no DDL rights. The agent cannot escalate privilege even if the LLM produced a destructive query, there's no `run_sql` tool in this template.

**Secret rotation:** To rotate the role password: `ALTER ROLE firecrawl_agent_rw PASSWORD 'new_password';` then update the Postgres credential in n8n UI. No workflow changes needed.

## Layer 5: PII masking (opt-in)

Scraped content frequently contains emails, phone numbers, and other PII. Default behavior leaves content unmodified, if you're scraping a public corporate homepage, you want `contact@company.com` visible.

**Opt-in strict mode:** Add a Code node between `Call Firecrawl Scrape` and `Shape Response` in `03-sub-scrape-cached.json` (and equivalent position in batch/crawl subs):

```js
// PII scrubber: insert before Shape Response
const input = $input.first().json;
const scrub = (text) => (text || '')
  .replace(/\b[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Z|a-z]{2,}\b/g, '[redacted-email]')
  .replace(/\+?\d{1,3}[- ]?\(?\d{3}\)?[- ]?\d{3}[- ]?\d{4}/g, '[redacted-phone]');

if (input.data && input.data.markdown) input.data.markdown = scrub(input.data.markdown);
return [{ json: input }];
```

Document this choice in a SECURITY.md section for your deployment so downstream users know the data has been scrubbed.

## Layer 6: Query guards

Input validation in every sub-workflow's `Prep` Code node:

- URL parameter must match `^https?://` or be auto-prefixed
- Invalid URLs throw immediately (before any Firecrawl call)
- Array inputs (urls[]) are parsed, deduped, and clamped to caps
- Numeric inputs (limit, max_pages, max_depth) are clamped to hard caps regardless of LLM value
- Enums (browser_session.action, scrape formats) are validated against explicit allowlists

Example clamps:

| Tool | Parameter | Hard cap |
|---|---|---|
| `search_web` | `limit` | 20 |
| `map_site` | `limit` | 5000 |
| `crawl_site` | `max_pages` | 50 |
| `crawl_site` | `max_depth` | 3 |
| `batch_scrape` | `urls[]` length | 25 |
| `extract_data` | `urls[]` length | 10 |
| `firecrawl_autopilot` | `max_wait` | 300 |

These are the ceiling, not the default. The agent is instructed in the system prompt to use tighter values whenever possible.

## Layer 7: Audit + rate limiting

Every Firecrawl call writes one row to `firecrawl_credit_ledger` with:

- `session_id`
- `execution_id` (n8n's internal id: useful for tracing in the Executions panel)
- `operation` (`scrape`, `search`, `map`, `crawl`, `batch_scrape`, `extract`, `autopilot`, `sandbox_*`)
- `credits_used`
- `url` (if single-URL ops)
- `status` (`ok` | `partial` | `error`)
- `error_message` (when status != ok)
- `metadata` (JSONB: full request metadata)
- `created_at`

**Rate limiting:** Implemented as a per-session credit cap (default 500, configurable per request via the webhook's `credit_cap` param). The `check_credits` tool returns `over_budget` and `near_cap` flags; the system prompt instructs the agent to stop tool calls and summarize when either fires.

**Not implemented (gaps for operators to close):**

- Hard rate limits (n requests per minute per IP), add at the API gateway layer
- Global daily cap across sessions: add via a scheduled workflow that checks sum-of-ledger for the last 24h and activates a feature flag
- Alerting on credit burn rate: forward `firecrawl_credit_ledger` to Grafana/Datadog

## Layer 8: Output filter

Scraped markdown can contain malicious URLs (`javascript:`, `data:text/html,...`). If your chat UI renders the agent's response with an inline markdown renderer, those URLs become XSS vectors.

**Default output filter**: applied in `Shape Response` of each scrape sub:

- Markdown capped at 50K chars (scrape) / 12K chars per page (crawl) / 10K per page (batch)
- Links array capped at 200 entries
- Binary/screenshot fields are returned as URLs (Firecrawl-hosted) rather than base64

**Add in production:** a Code node that runs after the agent's final response, scanning for `javascript:` / `data:` URL schemes and replacing with `[blocked-url]`. The n8n chat widget does sanitize markdown, but if you're piping the agent's output to another system, scrub at the boundary.

## Layer 9: Cost caps

Three defensive layers, in order of trust:

1. **Firecrawl's own account cap**: set a hard cap on your Firecrawl account. If the agent burns through everything, Firecrawl stops billing.
2. **Per-operation hard caps**: enforced in Code nodes (see Layer 6 table). The LLM cannot override.
3. **Per-session credit cap**: soft cap enforced cooperatively by the agent via `check_credits`. Default 500, overridable per webhook request.

**LangChain limits:**

- `maxIterations: 12`: the agent cannot make more than 12 tool calls in one turn
- Memory window 20 messages: older context is dropped, reducing token cost

**Firecrawl concurrency:** Hobby tier = 5 concurrent browsers. If your `batch_scrape` submits 25 URLs, Firecrawl serializes; this is a rate limit, not a cost increase.

## Layer 10: Memory hygiene

Two things accumulate without bound and must be cleaned periodically:

**Chat memory:**

```sql
DELETE FROM public.n8n_chat_histories
WHERE id IN (
  SELECT id FROM public.n8n_chat_histories
  WHERE (message->>'timestamp')::timestamptz < NOW() - INTERVAL '30 days'
);
```

**Scrape cache (rows beyond the hot TTL):**

```sql
DELETE FROM public.firecrawl_scrape_cache
WHERE scraped_at < NOW() - INTERVAL '7 days';
```

**Credit ledger (retain for analytics but bound size):**

```sql
DELETE FROM public.firecrawl_credit_ledger
WHERE created_at < NOW() - INTERVAL '90 days';
```

Wire these into a cron (`pg_cron`, n8n Schedule Trigger, or a system cron running `psql`). `sql/02-demo-data.sql` includes the full query text commented out.

## Attack surface quick-reference

| Attack | Mitigation in this template |
|---|---|
| Prompt injection via scraped page content | Hard caps + citation-first output makes fabricated content visible; allowlist limits source domains |
| Credit exhaustion (malicious user) | Per-session credit cap; per-op hard caps; LLM `maxIterations: 12` |
| Cache poisoning via URL collision | SHA-256 URL hash means collisions require finding a hash preimage; TTL limits exposure window |
| PII leak via scraped page | Opt-in output scrubber; allowlist keeps scope to known domains |
| SSRF via attacker-controlled URL | Input validation requires `http(s)://`; Firecrawl itself sandboxes all fetches server-side |
| XSS from scraped content surfaced in chat UI | Markdown is capped; rendered in a sandboxed iframe by n8n chat widget; post-processor available for non-n8n UIs |
| Credential leak in logs | Firecrawl API key stored only in n8n Credential vault; never serialized into workflow JSON |

## What is deliberately NOT in scope

- **Full JWT validation library**: template documents the pattern but doesn't ship a validator.
- **Multi-tenant isolation**: sessions are isolated via `sessionId` but there's no per-user quota. For multi-tenant production use, add a `users` table and quota-per-user at Layer 7.
- **Automated secret rotation**: documented manually.
- **SIEM integration**: `firecrawl_credit_ledger` is the feed; forwarding is up to you.
