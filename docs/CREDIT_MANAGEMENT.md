# Credit Management

The differentiator of this template. Most n8n + Firecrawl workflows have no visibility into credit burn — you only find out you've blown through your allocation when Firecrawl starts returning 429s. This template ships with per-session, per-operation credit tracking baked in.

## Firecrawl pricing cheat sheet

| Operation | Credit cost | How it's billed |
|---|---|---|
| `scrape` (single URL) | 1 | Per page |
| `search` | 2 per 10 results | Plus 1 per result if `scrape_results: true` |
| `map` | 1 | Flat, regardless of URLs returned |
| `crawl` | 1 per page | Based on pages actually scraped (not attempted) |
| `batch/scrape` | 1 per URL | Only successes charged |
| `extract` | 5 per URL | LLM-backed premium op |
| `agent` (autopilot) | Variable (5-30 typical) | Per page visited |
| `sandbox/create` | ~1 | Per session |
| `sandbox/execute` | ~1 | Per execution |

Updated for Firecrawl v2 pricing as of April 2026. The authoritative source is [firecrawl.dev/pricing](https://firecrawl.dev/pricing) — verify before making decisions.

## How this template tracks credits

Every Firecrawl call flows through a sub-workflow. Each sub-workflow ends with a `Log Credit Ledger` Postgres node that writes one row to `firecrawl_credit_ledger`:

```sql
SELECT operation, credits_used, url, status, created_at
FROM public.firecrawl_credit_ledger
WHERE session_id = 'your-session-id'
ORDER BY created_at DESC;
```

| Column | Example | Notes |
|---|---|---|
| `session_id` | `chat-abc123` | From the Chat Trigger or webhook request |
| `execution_id` | `exec-xyz789` | n8n's internal execution id |
| `operation` | `scrape` | Enum matching the sub-workflow purpose |
| `credits_used` | `1` | Actual credits consumed (0 for cache hits) |
| `url` | `https://firecrawl.dev` | When the op is URL-specific |
| `status` | `ok` | `ok` / `partial` / `error` |
| `metadata` | `{"cache_hit": false}` | Operation-specific details |
| `created_at` | `2026-04-23T14:30:00Z` | |

### The `check_credits` tool

The agent calls `check_credits` as a tool. It returns a summary the LLM can reason about:

```json
{
  "session_id": "chat-abc123",
  "spent_this_session": 17,
  "credit_cap": 500,
  "remaining_budget": 483,
  "over_budget": false,
  "near_cap": false,
  "call_count": 4,
  "by_operation": { "map": 1, "batch_scrape": 10, "search": 2, "scrape": 4 },
  "recent_calls": [
    { "operation": "scrape", "credits_used": 1, "url": "https://firecrawl.dev/pricing", "status": "ok", "created_at": "..." },
    ...
  ],
  "advice": "483 credits remaining. OK to continue."
}
```

The `advice` field is deliberately human-readable so the agent can lift it verbatim into its final Observations section ("Used 17 Firecrawl credits this turn — budget is healthy").

## The 24h scrape cache

The scrape cache is the single biggest credit saver. When the agent calls `scrape_url` on a URL it already fetched in the last 24 hours, the sub-workflow returns the cached markdown with `cache_hit: true, credits_used: 0`.

**How it works:**

1. `Prep + Hash URL` → SHA-256 the lowercased URL → look up the hash in `firecrawl_scrape_cache`.
2. If `scraped_at > NOW() - INTERVAL '24 hours'` and `force_refresh` is false → return cached row, skip Firecrawl API entirely.
3. Otherwise → call Firecrawl → UPSERT the result back into the cache for future hits.

**Why this matters:** Research is inherently iterative. The first question ("what does firecrawl.dev say about crawl?") scrapes 3 pages. The follow-up ("now summarize their pricing page") would re-fetch pricing.html at 1 credit, but the cache serves it for free. Over a real 10-turn research session, cache hits typically cut credit burn by 40-70%.

**Inspecting cache state:**

```sql
SELECT url, scraped_at, LENGTH(markdown) AS bytes
FROM public.firecrawl_scrape_cache
ORDER BY scraped_at DESC
LIMIT 20;
```

**Invalidating:**

```sql
-- Drop a single URL
DELETE FROM public.firecrawl_scrape_cache WHERE url = 'https://...';

-- Force refresh of everything (agent will re-scrape on next visit)
TRUNCATE public.firecrawl_scrape_cache;
```

The agent can also bypass the cache per-call by passing `force_refresh: true` to `scrape_url` — the system prompt tells it to only do this when the user asks for fresh data.

## Optimization patterns

### Pattern 1: Map-first is the big win

A common anti-pattern in other Firecrawl agents:

```
User: Research what Firecrawl does.
Agent: crawl_site('firecrawl.dev', max_pages=50)   ← 50 credits
```

This template's system prompt mandates:

```
User: Research what Firecrawl does.
Agent:
  1. map_site('firecrawl.dev')                                  ← 1 credit, returns 87 URLs
  2. think('filter to pricing + docs + landing')
  3. batch_scrape([pricing, docs, landing])                     ← 3 credits
  Total: 4 credits (vs 50) — same or better answer
```

### Pattern 2: Per-session soft cap

Default session cap is 500 credits. The webhook variant accepts `credit_cap` in the request body, so a caller doing lightweight research can set it to 50, and a caller doing deep research can raise it to 2000. The agent self-polices via `check_credits`:

- `remaining_budget > 20% of cap` → proceed normally
- `remaining_budget < 20% of cap` (`near_cap: true`) → warn, avoid crawl/batch/extract
- `remaining_budget < 0` (`over_budget: true`) → stop, summarize with what you have

### Pattern 3: Cheap discovery before expensive action

The system prompt orders tools by cost:

1. Cheap: `search_web`, `map_site`, `check_credits`, `think`
2. Moderate: `scrape_url` (1c, cached), `batch_scrape` (n×1c)
3. Expensive: `crawl_site` (up to 50c), `extract_data` (n×5c), `firecrawl_autopilot` (5-30c)

Agent is told: run cheap tools to scope the problem, only call expensive tools once you know exactly what you need.

### Pattern 4: Extract with tight schemas

`extract_data` charges 5 credits per URL and calls an LLM server-side. Two bad habits to avoid:

- **Scraping first, then asking LLM locally:** defeats the purpose. Just call `extract_data`.
- **Vague prompts:** "extract useful info" returns bloated, low-value JSON. A tight schema (`{ type: 'object', required: ['price_monthly','plan_name'], ... }`) produces cleaner output and validates on return.

## Analytics

Two ready-made views (`sql/02-demo-data.sql`):

**Per-session rollup:**

```sql
SELECT * FROM public.v_firecrawl_session_totals ORDER BY total_credits DESC LIMIT 10;
```

**Per-session per-operation breakdown:**

```sql
SELECT * FROM public.v_firecrawl_session_spend WHERE session_id = 'chat-abc123';
```

**Daily credit burn:**

```sql
SELECT date_trunc('day', created_at) AS day,
       SUM(credits_used) AS credits,
       COUNT(*) AS calls
FROM public.firecrawl_credit_ledger
GROUP BY 1
ORDER BY 1 DESC;
```

**Most expensive sessions (budget review):**

```sql
SELECT session_id, SUM(credits_used) AS credits, COUNT(*) AS calls,
       MIN(created_at) AS started, MAX(created_at) AS ended
FROM public.firecrawl_credit_ledger
GROUP BY session_id
HAVING SUM(credits_used) > 100
ORDER BY credits DESC;
```

Forward these to Grafana/Metabase/Looker if you want dashboards.

## Troubleshooting

**"The agent keeps hitting my credit cap."** Raise it: pass a higher `credit_cap` on the webhook or change the default in the `check_credits` sub-workflow's Prep Input node. Also check `v_firecrawl_session_spend` to see which operation is dominating — if `crawl` is the culprit, tighten the system prompt to prefer map + batch_scrape.

**"The cache isn't hitting for URLs I know were scraped."** Check the URL normalization — the cache key is SHA-256 of the *lowercased* URL. Trailing slashes matter: `firecrawl.dev/pricing` and `firecrawl.dev/pricing/` hash to different keys. If this matters for your use case, add URL canonicalization to the `Prep + Hash URL` Code node.

**"Ledger rows aren't being written."** Verify the Postgres credential attached to each sub-workflow's Postgres nodes has INSERT on `firecrawl_credit_ledger`. `sql/01-setup.sql` grants this to `firecrawl_agent_rw` — if you're using a different role, add the grant manually.

**"check_credits returns 0 even after calls."** Check that the main workflow's tool definitions pass `session_id` correctly. The `{{ $('When chat message received').item.json.sessionId }}` expression fails silently if the chat trigger doesn't produce a sessionId — verify by inspecting a recent execution in the n8n Executions panel.
