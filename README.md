# Marco's Lead Hunter — n8n Firecrawl Web Crawler Agent

![Canvas](screenshots/canvas-main.png)

**n8n Community Challenge submission — April 2026 — Case 3 (Advanced ⭐⭐⭐).**

A scheduled [n8n](https://n8n.io) workflow that solves **Marco's weekly lead-hunting problem** ([challenge brief](docs/CHALLENGE_BRIEF.md)): every Monday at 07:00 it discovers local businesses with thriving reviews but outdated websites, enriches each with 10+ signals, computes a composite lead score, generates a **personalized pitch email draft**, and emails Marco a Monday-morning digest he can action in 20 minutes.

Built on a LangChain Tools Agent (Claude Sonnet 4.6 via OpenRouter) wired to **all 9 Firecrawl operations** with a Postgres credit ledger, 24h scrape cache, and strict JSON output validation.

![n8n](https://img.shields.io/badge/n8n-template-EA4B71?logo=n8n) ![Firecrawl](https://img.shields.io/badge/Firecrawl-9_tools-FF6B35) ![LangChain](https://img.shields.io/badge/LangChain-Tools%20Agent-121212) ![Claude](https://img.shields.io/badge/Claude-Sonnet_4.6-D97757) ![License](https://img.shields.io/badge/License-MIT-yellow.svg)

> Part of the **[n8n-ai-agents catalog](https://github.com/MinaSaad1/n8n-ai-agents)** — shared [architecture principles](https://github.com/MinaSaad1/n8n-ai-agents/blob/main/docs/architecture-principles.md), [security framework](https://github.com/MinaSaad1/n8n-ai-agents/blob/main/docs/security-framework.md), and [output conventions](https://github.com/MinaSaad1/n8n-ai-agents/blob/main/docs/output-conventions.md) every template follows.

---

## The case

Marco is a freelance web designer. His ideal clients are local businesses that are thriving (hundreds of 5-star reviews) but stuck with terrible websites (outdated, non-mobile, insecure, broken). Finding and qualifying them manually takes him a full day per week. He asked for an agent that runs weekly, discovers candidates, evaluates their websites, and adds them to his database enriched with quality signals + contact info.

**What this submission delivers:**

Every Monday at 07:00, the agent:

1. Discovers local businesses in Marco's target area across configured categories
2. Qualifies each candidate against a minimum rating + review floor
3. Fetches each business's website and extracts 10+ signals (HTTPS, mobile viewport, copyright year, CMS detection, design era, more)
4. Computes a **composite `lead_score`** (business health × website weakness)
5. Generates a **personalized pain-point hook** per lead
6. Generates a **ready-to-send pitch email draft** per lead
7. Captures a **"before" screenshot** of the current website for the pitch
8. Upserts into `marco_leads` (deduplicated by business + area)
9. Logs the run to `marco_runs`
10. Emails Marco a Monday-morning digest with the top 5 new leads as pre-drafted outreach cards

Marco goes from "spend a day finding leads" to "spend 20 minutes sending 5 pre-written emails". See [docs/MARCO_CASE.md](docs/MARCO_CASE.md) for the full submission writeup.

## Scoring rubric targets

| Criterion | Target | How |
|---|---|---|
| **Enrichment depth** | 5 / 5 | 10+ signals per lead: reviews, rating, phone, email, HTTPS, mobile viewport, copyright year, CMS, design era, composite quality score, pain-point hook, pitch email draft, before-screenshot |
| **Smart orchestration** | 5 / 5 | Cost-ordered tool chain: cheap `search_web` → filter via `think` → `check_credits` → targeted `batch_scrape` → single `extract_data` with JSON Schema. `crawl_site` explicitly forbidden (blind crawling wastes credits on pages that don't qualify a lead) |
| **Output quality** | 5 / 5 | Three shaped outputs — strict JSON from agent, indexed Postgres schema with dedup + 2 convenience views, hand-crafted HTML email digest with copy-paste-ready pitch cards |
| **Solution fit** | 5 / 5 | Solves the full workflow Marco described PLUS delivers what he didn't ask for: pitch drafts + before-screenshots + composite scoring + CRM field stubs + weekly rollup view |
| **Creativity** | 5 / 5 | Composite lead_score formula + pitch-email generation + self-policing credit budget (none of the 11 published Firecrawl templates on n8n.io have these) |

## Pass/fail requirements

| Requirement | Status |
|---|---|
| Workflow includes Firecrawl | ✅ 9 operations wired as agent tools |
| Uses n8n AI Agent node as orchestrator | ✅ LangChain Tools Agent |
| Enriched data with useful context | ✅ 10+ fields per lead, composite score, outreach assets |
| Workflow runs without errors | ✅ Sub-workflow hard caps + Code-node input validation + bounded async polling |
| Includes basic error handling | ✅ Agent parse validation + `marco_runs.status` tracks `ok` / `partial` / `error` |
| Produces structured output | ✅ Strict JSON schema at agent boundary + Postgres schema for storage |

## Architecture

```
 Manual Trigger ─┐
                 ├─► Set Config ─► Log Run Start ─► Merge Run ID
 Monday 07:00 ───┘
                                              │
                                              ▼
                           ┌────── Lead Hunter Agent (Tools Agent) ──────┐
                           │      Claude Sonnet 4.6 · maxIterations: 30   │
                           │      onError: continueErrorOutput            │
                           └──┬───────────────────────────────────────┬───┘
                              │                                       │
              ┌───────────────┤                                       │
              │               │ success                               │ error
              │      returns strict JSON                      error payload
              ▼               ▼                                       ▼
   (LLM + 9 Firecrawl       Parse + Split Leads                Mark Run Error
    tools + think)                │                       (UPDATE marco_runs
                                  ▼                        status='error')
                            Upsert Lead                           │
                  (INSERT ... ON CONFLICT, single                 ▼
                   JSONB parameter — comma-safe)           Send Failure Alert
                                  │                             (Gmail)
                                  ▼
                          Aggregate Leads
                                  │
                                  ▼
                       Build HTML Digest
                                  │
                                  ▼
                        Log Run Complete
                                  │
                                  ▼
                     Send Monday Digest (Gmail)

         Every Firecrawl call writes one row to firecrawl_credit_ledger.
         scrape_url + batch_scrape read/write the 24h scrape cache.
```

Full walkthrough in [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Case-specific breakdown in [docs/MARCO_CASE.md](docs/MARCO_CASE.md).

## The 9 Firecrawl tools

| Tool | Purpose in Marco's workflow | Cost |
|---|---|---|
| `search_web` | Discover candidate businesses via "top [category] [area]" queries | 2c per 10 results |
| `firecrawl_autopilot` | Fallback Google Maps enumeration when search is thin | Variable (~5-30c) |
| `map_site` | Used if a local directory site surfaces during search | 1c flat |
| `scrape_url` | Per-business website fetch (with 24h cache, screenshot capture) | 1c (0c if cached) |
| `batch_scrape` | Parallel website scraping for 5-25 candidates at once | 1c per URL |
| `extract_data` | One structured-extraction pass across all websites with a JSON Schema | 5c per URL |
| `browser_session` | Fallback for JS-heavy review sites needing clicks | ~1c per op |
| `check_credits` | Budget guard — called every 5 tool calls | 0c (Postgres aggregate) |
| `think` | Scratchpad for filtering candidates + scoring + authoring pitch drafts | 0c |

**Intentionally omitted:** `crawl_site`. Blind recursive crawling burns credits on pages that don't help qualify a lead. The system prompt forbids the agent from calling it.

## Requirements

- **n8n** ≥ 1.78 (self-hosted or cloud) with LangChain community nodes
- **Firecrawl** account + API key — n8n Cloud users get 100K credits on connect
- **Postgres 14+** — Supabase / Neon / RDS / self-hosted
- **OpenRouter** API key — or swap the LLM node for any tool-calling-capable provider
- **Gmail** OAuth2 credential for the Monday digest email (optional — can swap for Slack/SMTP/Resend)

## Quickstart

### 1. Prepare Postgres

Run in order:

```bash
psql "$DATABASE_URL" -f sql/01-setup.sql          # chat memory, credit ledger, scrape cache, allowlist
psql "$DATABASE_URL" -f sql/03-marco-schema.sql   # marco_leads + marco_runs + 2 convenience views
```

`01-setup.sql` creates the `firecrawl_agent_rw` role (scoped to these tables only). `03-marco-schema.sql` adds Marco's CRM schema on top.

### 2. Import the workflows

In n8n → Workflows → Import from File. **Subs first, main last:**

1. `workflows/03-sub-scrape-cached.json` through `workflows/11-sub-credit-ledger.json` (9 sub-workflows)
2. `workflows/12-case-marco-lead-hunter.json` ← **the Case 3 submission**

**Optional — native Firecrawl node variant:** `workflows/03b-sub-scrape-native-firecrawl.json` is a drop-in alternative to `03-sub-scrape-cached.json` that uses the native Firecrawl node (n8n Cloud integration or the `n8n-nodes-firecrawl` community node) instead of HTTP Request. On n8n Cloud this also gets you the 100K-credit partnership via one-click Connect. To use it: import the file, then in the `scrape_url` tool node of `12-case-marco-lead-hunter` change the workflow dropdown from the HTTP variant to this one. Cache logic is skipped in the native variant — the point is to demo defensibly-native Firecrawl usage.

The repo also ships `01-main-firecrawl-agent.json` and `02-webhook-firecrawl-agent.json` — those are a generic conversational variant of the same toolset. Not part of the challenge submission; keep or discard as you wish.

After importing the Marco workflow, open it and re-link each of the 9 tool nodes to the matching sub-workflow (n8n assigns fresh IDs on import — the JSON references are placeholders).

### 3. Create credentials

| Credential | Type | Attach to |
|---|---|---|
| **Firecrawl API** | HTTP Header Auth — Name: `Authorization`, Value: `Bearer fc-YOUR_KEY` | Every HTTP Request node inside sub-workflows 03-10 |
| **OpenRouter API** | Predefined OpenRouter | `OpenRouter Chat Model` in `12-case-marco-lead-hunter` |
| **Postgres** | Postgres — use `firecrawl_agent_rw` from `01-setup.sql` | Every Postgres node in subs + `Log Run Start` / `Upsert Lead` / `Log Run Complete` in Marco |
| **Gmail OAuth2** | Gmail | `Send Monday Digest` (optional — disable node if using Slack / SMTP / Resend instead) |

### 4. Configure the run

Open `12-case-marco-lead-hunter` → `Set Config` node. Edit:

- `area` — e.g. `"Boston, MA"`
- `categories` — array, e.g. `["dentist", "restaurant", "fitness studio"]`
- `rating_floor` — minimum avg rating (default 4.0)
- `min_reviews` — minimum review count (default 20)
- `max_leads_per_category` — cap per category (default 8)
- `credit_cap` — Firecrawl budget for the run (default 200)
- `digest_email_to` — Marco's inbox

### 5. Activate and test

Activate all 9 sub-workflows + the Marco workflow. Click "Execute Workflow" on the Manual Trigger to test immediately. Expected wall time: 3-5 minutes. Expected credit burn: 50-150.

Schedule Trigger fires every Monday at 07:00 from then on.

The full demo walkthrough — what to say on camera, where to pause, what to click — is in [docs/DEMO_SCRIPT.md](docs/DEMO_SCRIPT.md).

## What shipped in this repo

```
n8n-firecrawl-web-crawler-agent/
├── README.md                                ← you're here
├── LICENSE
├── .gitignore
├── workflows/
│   ├── 01-main-firecrawl-agent.json         (bonus: generic chat variant)
│   ├── 02-webhook-firecrawl-agent.json      (bonus: programmatic webhook variant)
│   ├── 03-sub-scrape-cached.json            sub-workflow: scrape with 24h cache (HTTP)
│   ├── 03b-sub-scrape-native-firecrawl.json sub-workflow: scrape via NATIVE Firecrawl node (optional alt)
│   ├── 04-sub-search.json                   sub-workflow: search
│   ├── 05-sub-map-site.json                 sub-workflow: map URLs
│   ├── 06-sub-crawl-bounded.json            sub-workflow: bounded crawl
│   ├── 07-sub-batch-scrape.json             sub-workflow: batch scrape
│   ├── 08-sub-extract-structured.json       sub-workflow: structured extract + validate
│   ├── 09-sub-firecrawl-agent.json          sub-workflow: Firecrawl autopilot
│   ├── 10-sub-browser-sandbox.json          sub-workflow: browser sessions
│   ├── 11-sub-credit-ledger.json            sub-workflow: credit aggregation
│   └── 12-case-marco-lead-hunter.json       ← THE CHALLENGE SUBMISSION
├── sql/
│   ├── 01-setup.sql                         role, chat memory, credit ledger, cache, allowlist
│   ├── 02-demo-data.sql                     analytics views + cleanup SQL
│   └── 03-marco-schema.sql                  marco_leads, marco_runs, 2 views
├── docs/
│   ├── MARCO_CASE.md                        ← case-specific submission writeup
│   ├── CHALLENGE_BRIEF.md                   verbatim challenge brief (reference)
│   ├── ARCHITECTURE.md                      tool-by-tool deep dive
│   ├── SECURITY.md                          10-layer defense model
│   ├── CREDIT_MANAGEMENT.md                 Firecrawl pricing + ledger + cache patterns
│   ├── DEMO_SCRIPT.md                       3-minute video script
│   └── CASE_EXAMPLES.md                     how the generic agent could also solve Aisha + Daniel
└── screenshots/
    └── canvas-main.png                      (capture before recording)
```

## Documentation index

- **[MARCO_CASE.md](docs/MARCO_CASE.md)** — the submission writeup, with scoring rubric mapping and sample output
- **[CHALLENGE_BRIEF.md](docs/CHALLENGE_BRIEF.md)** — full challenge brief from n8n's Notion
- **[ARCHITECTURE.md](docs/ARCHITECTURE.md)** — shared architecture across Marco + bonus workflows (sub-workflow pattern, agent loop, storage)
- **[SECURITY.md](docs/SECURITY.md)** — 10-layer security model adapted for web-crawler agents
- **[CREDIT_MANAGEMENT.md](docs/CREDIT_MANAGEMENT.md)** — Firecrawl pricing cheat sheet + the credit ledger + scrape cache + map-first pattern
- **[DEMO_SCRIPT.md](docs/DEMO_SCRIPT.md)** — 3-minute video narration script with exact pauses + reveals
- **[CASE_EXAMPLES.md](docs/CASE_EXAMPLES.md)** — reference material showing how the same infrastructure could solve Case 1 (Aisha) and Case 2 (Daniel)

## Bonus: generic chat + webhook variants

Along with the Marco submission, the repo includes two **optional** generic-purpose workflows that expose the same 9 Firecrawl tools via different triggers:

- `01-main-firecrawl-agent.json` — Chat Trigger, conversational UX, citation-first research output
- `02-webhook-firecrawl-agent.json` — POST webhook, structured JSON output (optional caller-supplied schema)

These aren't part of the challenge submission — they're companion infrastructure demonstrating that the sub-workflow substrate is reusable for different UX surfaces. Feel free to ignore them for judging.

## Troubleshooting

| Symptom | Fix |
|---|---|
| "Agent stopped due to max iterations" | Raise `maxIterations` in the Lead Hunter Agent node, or tighten the category list so the agent has less to do per run |
| "Node does not have any credentials set" | You imported JSON but forgot to attach a credential on a sub-workflow HTTP/Postgres node. Open the sub and attach |
| Tool workflow refs show "workflow not found" | After import, open each of the 9 tool nodes in `12-case-marco-lead-hunter` and re-select the sub from the dropdown |
| `check_credits` returns 0 after tool calls | Verify the Postgres role `firecrawl_agent_rw` has INSERT on `firecrawl_credit_ledger` (included in `01-setup.sql`) |
| Agent returns prose instead of JSON | The strict-JSON instruction in the system prompt failed. Check the user message — it may be appending extra instructions. Lower temperature to 0.15 |
| Parse + Split Leads throws "Missing leads[] array" | Agent output didn't include the expected schema root. Re-run with a cleaner Set Config (maybe fewer categories) |
| Supabase SSL handshake error | Enable "Ignore SSL Issues (Insecure)" in the Postgres credential |
| Firecrawl 429 rate limit | Reduce concurrent tool calls — tighten `max_leads_per_category` |

## Security

See [docs/SECURITY.md](docs/SECURITY.md) for the full 10-layer defense model. For the Marco workflow specifically:

- **Schedule Trigger is unauthenticated** — anyone with workflow canvas access can modify the schedule. Restrict n8n admin access in production.
- **Gmail credential has SEND rights** — rotate on schedule, use a dedicated service account
- **Postgres role is write-capable** on `marco_leads` — scope justified because the workflow must insert/update; locked down to this table only via grants

## License

MIT — see [LICENSE](LICENSE).

## Credits

Built by [Mina Saad](https://github.com/MinaSaad1) for the n8n April 2026 Community Challenge. Pull requests welcome.

---

## Need this running in your business?

This template is free and MIT, and it is meant to be forked. Getting one into
production against your real data, your credentials and your edge cases is a
different job, and it is the one I do.

I work out what is actually costing a business, then build whatever fixes it: an
AI agent, an automation, or a full application. Handed over so your team owns it.

[Book a call](https://cal.com/minasaad/60min) · [mina-saad.com](https://www.mina-saad.com)
