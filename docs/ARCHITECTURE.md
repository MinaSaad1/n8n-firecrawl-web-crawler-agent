# Architecture

## What it is

A LangChain Tools Agent wired to 10 tools that together give Claude full coverage of Firecrawl's capability surface (scrape, search, map, crawl, batch scrape, structured extract, autopilot agent, browser sandbox, credit ledger, plus a `think` scratchpad). The agent turns natural-language research questions into citation-dense briefs, with persistent memory and per-session credit tracking.

Two main workflows share the same 9 sub-workflows:

- **`01-main-firecrawl-agent`** — Chat Trigger, conversational UX.
- **`02-webhook-firecrawl-agent`** — POST webhook, programmatic JSON responses (optional output schema).

## The loop

```
User message ─► Tools Agent (Claude Sonnet 4.6, maxIterations 12)
                  │
                  ├── system prompt: winning patterns + hard rules + output format
                  ├── Postgres Chat Memory (last 20 messages, sessionId-scoped)
                  ├── OpenRouter LLM
                  └── Tools ───► 10 registered
                                   │
                                   ├── search_web          (sub 04)
                                   ├── map_site            (sub 05)
                                   ├── scrape_url          (sub 03 — 24h cache)
                                   ├── batch_scrape        (sub 07)
                                   ├── crawl_site          (sub 06)
                                   ├── extract_data        (sub 08)
                                   ├── firecrawl_autopilot (sub 09)
                                   ├── browser_session     (sub 10)
                                   ├── check_credits       (sub 11)
                                   └── think               (inline Code tool)
```

## Sub-workflow pattern

Every sub-workflow follows the same six-stage shape:

1. **Trigger** — `executeWorkflowTrigger` with `inputSource: passthrough`. Receives primitives declared in the parent agent's `workflowInputs.schema`.
2. **Prep** — Code node that validates inputs, enforces hard caps (e.g. max 25 URLs on batch_scrape, max 50 pages on crawl_site), normalizes types, and computes derived values (e.g. `url_hash` for cache).
3. **Cache lookup** — for `scrape_url` only, Postgres SELECT on `firecrawl_scrape_cache` with a 24h TTL.
4. **Firecrawl call** — HTTP Request to `api.firecrawl.dev/v1/*` authenticated via the shared `Firecrawl API` credential (HTTP Header Auth, `Authorization: Bearer fc-…`). Async ops (`crawl`, `batch/scrape`, `extract`) do a Wait + Poll dance with 2 poll attempts.
5. **Shape + validate** — Code node extracts the response payload, caps text lengths (50K chars for scrape, 12K per page for crawl), and runs lightweight JSON Schema validation where applicable (extract_data only).
6. **Ledger + cache write** — Postgres INSERTs into `firecrawl_credit_ledger` (always) and `firecrawl_scrape_cache` (for scrape ops). Both routes end at a Set node that returns a flat, agent-friendly JSON shape.

This is the same shape the catalog's Supabase and Power BI templates follow — only the external API and the cache table differ.

## Tool-by-tool walkthrough

### scrape_url (sub 03)
Single URL, 1 credit. Pipeline: `Prep + Hash URL → Cache Lookup → IF Cache Hit → [true: Return Cached, false: Allowlist Guard → Firecrawl /scrape → Shape → Upsert Cache → Ledger → Return]`. Cache key is SHA-256 of the lowercased URL. TTL is 24h. `force_refresh: true` bypasses the cache.

### search_web (sub 04)
Firecrawl `/search`, 2 credits per 10 results (plus 1 per result if `scrape_results: true`). Returns ranked title/url/description and optional markdown. `limit` hard-capped to 20.

### map_site (sub 05)
Firecrawl `/map`, 1 credit flat. Returns up to 5000 URLs (hard-capped) with optional keyword filter. The cheapest way to scope a site — always use this before crawl_site or batch_scrape.

### crawl_site (sub 06)
Firecrawl `/crawl` (async), 1 credit per scraped page. Hard caps: **max 50 pages, max depth 3**. Enforced in the Prep Code node, not just the prompt — an LLM going off-script still can't exceed them. Polling: wait 10s → GET → if not completed, wait 30s → GET. Returns whatever is ready with a `complete: false` note if still running.

### batch_scrape (sub 07)
Firecrawl `/batch/scrape` (async), 1 credit per successful URL. Hard cap: **25 URLs**. Same wait-and-poll pattern as crawl (15s + 20s). Dedupes URLs before submitting. Intended as the destination for filtered `map_site` output — this is how you get efficient "scrape only the pages that matter" behavior.

### extract_data (sub 08)
Firecrawl `/extract` (async, LLM-backed), **5 credits per URL**. Hard cap: 10 URLs per call. Supports either a natural-language `prompt` or a full JSON Schema. Performs lightweight schema validation after the response arrives and returns `schema_valid` + `validation_errors` so the agent can retry with a tighter schema.

### firecrawl_autopilot (sub 09)
Firecrawl `/agent` sync mode. Hands off the goal entirely — Firecrawl's own server-side agent navigates, scrapes, and returns results. Variable credit cost (5-30 typical). Intended for multi-page tasks where the site structure isn't known upfront.

### browser_session (sub 10)
Firecrawl `/sandbox/*`. Four actions routed via a single Code node: `create` (opens a session, returns id), `execute` (runs JS/python/bash in the session, returns output + optional screenshot), `delete` (closes — the system prompt reminds the agent to always call this), `list` (lists active sessions). Needed for login-gated or heavy-JS sites.

### check_credits (sub 11)
Pure Postgres read — **0 credits**. Aggregates `firecrawl_credit_ledger` for the current session, returns:
- `spent_this_session` — integer
- `remaining_budget` — `credit_cap - spent`
- `over_budget` — boolean
- `near_cap` — true when <20% remaining
- `by_operation` — `{ "scrape": 5, "map": 1, ... }`
- `recent_calls` — last 10
- `advice` — a human-readable line the LLM can lift into the user-facing observations section

The system prompt instructs the agent to call this every 5 tool calls and before any crawl/batch/extract. When `over_budget` or `near_cap` comes back, the agent stops initiating new expensive ops and summarizes.

### think (inline)
Code tool. Accepts `{ thought: string }`, returns it with a timestamp. Useful for decomposing multi-step research, filtering `map_site` output down to the 10 URLs worth scraping, and diagnosing tool errors before retrying. This is the same pattern used in the Supabase and Power BI templates.

## Winning patterns (encoded in the system prompt)

These are the behaviors that separate this template from the other ~11 Firecrawl templates on n8n.io. They live in the system message so Claude applies them automatically.

**1. Map-first research.** For any question about a *site* (vs a specific URL), the agent is required to: `map_site` → filter via `think` → `batch_scrape` the filtered list. Never blind-crawl. In practice this saves 30-80% of credits vs `crawl_site` while producing better-targeted content.

**2. Cache awareness.** `scrape_url` and `batch_scrape` return `cache_hit: true` when they served from the 24h Postgres cache (0 credits charged). The agent is told to trust this unless the user asks for fresh data.

**3. Credit discipline.** The agent calls `check_credits` every 5 tools and before anything expensive. If near or over cap, it stops cold and summarizes.

**4. Citation-first output.** Every factual claim in the final response carries an inline `[n]` linked to a numbered Sources table. No citation = no claim. This is the Perplexity/Claude convention and is the single biggest hallucination mitigation for scraped-web agents.

**5. Tool-selection decision table** (excerpt from the system prompt):

| User intent | Right tool |
|---|---|
| "What does X say?" (single URL) | `scrape_url` |
| "Find pages about X" | `search_web` |
| "What's on site Y?" | `map_site` → `batch_scrape` |
| "Scrape these 10 URLs" | `batch_scrape` |
| "Exhaustive crawl of a section" | `crawl_site` with tight `include_patterns` |
| "Extract prices / job titles / spec fields" | `extract_data` with a schema |
| "Navigate JS-heavy or logged-in site" | `browser_session` |
| "Do the whole thing, figure it out" | `firecrawl_autopilot` |
| "How much have I spent?" | `check_credits` |

## Output format

A deliberate departure from the catalog's data-analyst templates (Supabase, Power BI), which embed a chart in 80% of responses. Web research is text-dominant and evidence-first, so the format is:

1. **Bold headline** — one-sentence key finding with the most important numbers, each number carrying an inline citation
2. **Summary** — 2-4 paragraphs, every factual claim `[n]`-cited
3. **Evidence table** — `Finding | Source | Confidence` (high/medium/low)
4. **Sources** — numbered list, one line per source: `[n] Title — URL (scraped YYYY-MM-DD)`
5. **Observations** — 2-4 non-obvious bullets, including a credit-usage line

The webhook variant produces the same content as a JSON object with keys `headline`, `summary`, `evidence[]`, `sources[]`, `observations[]`, `credits_used_this_request`, unless the caller supplied an `output_schema` to override.

## Storage

Four Postgres tables (all created by `sql/01-setup.sql`):

| Table | Purpose | Writer | Reader |
|---|---|---|---|
| `n8n_chat_histories` | LangChain memory, sessionId-scoped | Memory node | Memory node |
| `firecrawl_credit_ledger` | One row per Firecrawl call + credit cost | Every sub-workflow | `check_credits` + analytics views |
| `firecrawl_scrape_cache` | 24h TTL scrape cache | sub 03 + sub 07 | sub 03 |
| `firecrawl_allowed_domains` | Optional domain allowlist (empty = allow all) | Operator (SQL) | sub 03 (guard before call) |
| `firecrawl_sources` | Audit trail of cited URLs (manual — the agent can write here) | Optional | Operator |

The `02-demo-data.sql` file adds two views: `v_firecrawl_session_spend` (spend grouped by operation) and `v_firecrawl_session_totals` (per-session rollup). Useful for dashboards outside n8n.

## Memory

Same pattern as the rest of the catalog: Postgres Chat Memory with `sessionIdKey` bound to the Chat Trigger's auto-generated `sessionId`, 20-message window. The webhook variant runs without persistent memory — each POST is its own session (or the caller supplies a stable `session_id` to stitch requests together).

## Credentials

Three credentials must be attached before activation:

1. **Firecrawl API** (HTTP Header Auth) — name it `Firecrawl API`. Header: `Authorization`, value: `Bearer fc-YOUR_KEY`. Attached to every HTTP Request node inside sub-workflows 03-10.
2. **OpenRouter API** — attached to the `OpenRouter Chat Model` node in both main workflows. Swap the `model` field for any OpenRouter-supported LLM if you prefer.
3. **Postgres** — the `firecrawl_agent_rw` role from `sql/01-setup.sql`. Attached to:
   - The Postgres Chat Memory node in both main workflows
   - Every Postgres node inside sub-workflows 03, 04, 05, 06, 07, 08, 09, 10, 11

## Design decisions

**Why hardcoded sub-workflow IDs in the main workflow?** The catalog convention. `toolWorkflow` references use `mode: "id"` with 16-char IDs chosen at author time. On import, n8n sometimes preserves these IDs and sometimes assigns new ones — the README explicitly tells users to re-select each sub-workflow from the tool dropdown after importing. This is the same post-import fix-up step required by the Supabase and Power BI templates.

**Why HTTP Request instead of a Firecrawl community node?** Portability. The community node (`n8n-nodes-firecrawl`) isn't installed on self-hosted instances by default and won't work on n8n Cloud restricted tiers. Direct HTTP Request + HTTP Header Auth credential runs anywhere.

**Why 24h cache TTL?** Empirically, most research follow-ups ("now summarize the pricing page") happen within minutes of the original question. A 24h window makes the second, third, and fourth question in the same session free. Longer TTLs risk staleness; shorter TTLs lose most of the win.

**Why hard caps in Code nodes and not just the prompt?** Defense in depth. If the LLM hallucinates `max_pages: 500`, the Code node clamps it to 50 before sending to Firecrawl. If someone imports this template and forgets to review the system prompt, they still can't accidentally burn through their 100K credit allocation in a single call.

**Why no chart tool?** Web research output is text + citations. A bar chart of "how many pages mentioned each feature" is possible but almost never what the user actually wanted. Keeping the tool surface tight makes tool selection easier for the LLM.

**Why a separate webhook workflow instead of dual triggers on one workflow?** Cleaner imports. Each workflow has a single trigger type, so a user can activate just the chat variant (for internal research) or just the webhook variant (for backend integrations) without surprise side effects.

## Performance notes

- **Cold scrape:** ~3-8s end-to-end (Firecrawl API) + ~200ms Postgres round-trip
- **Cached scrape:** ~300ms (no API call)
- **Search (5 results):** ~2-4s
- **Map (500 URLs):** ~4-8s
- **Bounded crawl (25 pages):** ~20-40s (dominated by polling)
- **Batch scrape (10 URLs):** ~15-30s (parallelized server-side)
- **Extract (3 URLs with schema):** ~30-60s (LLM-backed on Firecrawl's side)
- **Full research turn (search + map + batch):** ~60-120s + LLM inference time (~10-20s for Claude Sonnet)

Firecrawl's concurrency cap on the Hobby/free tier is 5 browsers — if `batch_scrape` is launched with 25 URLs, Firecrawl serializes internally. Paid tiers raise this.

## What's explicitly out of scope

- **RAG ingestion** — not shipped. A companion workflow that feeds research findings into Supabase pgvector or Pinecone is a reasonable extension but lives in the roadmap.
- **Scheduled monitoring** — the existing Supabase template's `05-briefing-morning.json` shows the pattern; port it if you want daily-digest versions.
- **Full-text JSON Schema validator** — the extract sub does type + required-field checks but not deep format validation. Good enough for 95% of LLM output.
