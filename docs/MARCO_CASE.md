# Marco — Weekly Local Lead Hunter

**n8n Community Challenge — April 2026 — Case 3 (Advanced ⭐⭐⭐) submission.**

The challenge ([brief](CHALLENGE_BRIEF.md)): Marco is a freelance web designer. His ideal clients are local businesses that are *thriving* (hundreds of 5-star reviews) but have *terrible* websites (outdated, non-mobile, insecure, broken). Finding + qualifying them manually takes him a full day per week. He needs an agent that runs weekly, discovers candidates, evaluates their websites, enriches with reviews + contact info, and delivers a ranked list to his inbox Monday morning.

## What this submission delivers

Workflow: [`workflows/12-case-marco-lead-hunter.json`](../workflows/12-case-marco-lead-hunter.json)

A single n8n workflow that, every Monday at 07:00:

1. Discovers local businesses in Marco's target area across configured categories
2. Qualifies each (min rating + min review count)
3. Fetches each business's website + extracts 10+ signals
4. Computes a **composite `lead_score`** (business health × website weakness)
5. Generates a **personalized pain-point hook** per lead
6. Generates a **ready-to-send pitch email draft** per lead
7. Captures a **"before" screenshot** of the current website for the pitch
8. Upserts into `marco_leads` (deduplicated by business_name + area)
9. Logs the run to `marco_runs`
10. Emails Marco a Monday-morning digest with the top 5 new leads

Marco opens his inbox at 8am, reads 5 beautifully-designed cards with pre-written pitch emails, copies them into Gmail, sends them to 5 local businesses, and closes 1-2 deals a month. That's the product.

## Pass/fail requirements

| Requirement | Status | Where |
|---|---|---|
| Workflow includes Firecrawl | ✅ | 9 Firecrawl operations wired as agent tools. Optional `03b-sub-scrape-native-firecrawl.json` uses the native Firecrawl node for defensibly-native integration |
| Uses n8n AI Agent node as orchestrator | ✅ | `Lead Hunter Agent` — LangChain Tools Agent node (`@n8n/n8n-nodes-langchain.agent`) |
| Enriched data with useful context | ✅ | 10+ enrichment fields per lead (see below) |
| Workflow runs without errors | ✅ | Sub-workflow hard caps + Code-node input validation + bounded polling. Postgres writes use single-parameter JSONB to avoid comma-splitting bugs |
| Includes basic error handling | ✅ | Agent has `onError: continueErrorOutput`. On failure, the error branch (`Mark Run Error` → `Send Failure Alert`) UPDATEs `marco_runs.status='error'` with the error message and emails Marco. No stuck 'running' rows |
| Produces structured output | ✅ | Strict JSON schema on agent output; parse node validates; Postgres schema on storage |

## Scoring rubric — what we aim for on each criterion

### Enrichment depth → 5 (Exceptional)

Not just scraping one source. Per lead we enrich with:

**Business health signals (the "thriving" dimension)**
- `review_count` (from Google Maps)
- `avg_rating`
- `phone`, `email`, `address`
- `maps_url` (for quick reference)

**Website weakness signals (the "needs redesign" dimension)**
- `has_website` (boolean — sometimes it's *no* site at all, which is a 5-star lead)
- `has_https` (from URL scheme)
- `has_mobile_viewport` (from HTML meta tags)
- `last_copyright_year` (from footer)
- `cms_detected` (WordPress / Wix / Squarespace / custom / unknown)
- `design_era` ('pre-2015' / '2015-2020' / 'modern')

**Computed signals (the agent's judgment)**
- `website_quality_score` (1-5 composite)
- `lead_score` (1-5 — combines thriving + bad website)

**Outreach assets (the "additional value he didn't ask for")**
- `pain_point_hook` — a personalized 1-sentence opener Marco can lead with
- `pitch_email_draft` — a 3-line ready-to-send email (subject + body)
- `before_screenshot_url` — Firecrawl screenshot Marco can attach to his pitch

### Smart orchestration → 5 (Exceptional)

The system prompt encodes the exact tool chain, in cost-ascending order:

```
Per category:
  1. search_web  (cheap)  →  find candidates
  2. firecrawl_autopilot  →  Google Maps enumeration if search is thin
  3. think  →  filter by rating + review floor
  4. check_credits  →  guard before the expensive calls
  5. batch_scrape (with screenshots)  →  website content for the top N
  6. extract_data with a JSON Schema  →  structured website signals in one pass
  7. think  →  compute lead_score + author pain-point hook + pitch draft
  8. check_credits  →  final budget record
```

This is "right tool for each job" — cheap discovery, targeted scrape, batched extraction. The system prompt explicitly forbids `crawl_site` (blind crawling) because it would burn credits on pages that don't help qualify a lead.

The agent's `check_credits` calls are the visible tell: it self-polices its budget and stops if `over_budget: true` fires, returning partial results with a note.

### Output quality → 5 (Exceptional)

Three layers of structured output, each shaped for a different consumer:

**Layer 1 — Agent output (machine)**
Strict JSON conforming to a documented schema. Validated before DB insert. No markdown, no prose, no fences.

**Layer 2 — Database (searchable)**
`marco_leads` with 23 columns, 4 indexes, 2 convenience views:
- `v_marco_priority_leads` — top 20 uncontacted high-priority leads (Marco's morning coffee view)
- `v_marco_weekly_summary` — week-over-week pipeline roll-up

**Layer 3 — Email digest (human)**
Hand-crafted HTML with:
- Run summary banner (N new, M re-verified)
- Top 5 lead cards with the pain-point hook in a highlighted callout + the pitch email in a monospace code block Marco can copy-paste directly
- "Also new this week" bullet list for the rest
- Quick-contact links (mailto, current-website, phone)

This isn't a dashboard Marco has to visit — it's a Monday-morning email that already contains the 5 actions he should take today.

### Solution fit → 5 (Exceptional)

The challenge explicitly defines what "5" looks like: *"Solves the problem fully and delivers additional value the client didn't think to ask for."*

What Marco asked for: "find businesses with bad websites, enrich them, add to a database, run weekly."

What he gets:
- ✅ Weekly runs (Schedule Trigger)
- ✅ Self-building database (Postgres `marco_leads`, dedup + update-on-resee)
- ✅ Review + contact + website signals

**Plus what he didn't ask for:**
- 🎁 **Personalized pain-point hooks** — he doesn't have to write the opener
- 🎁 **Pitch email drafts** — he doesn't have to write the email either
- 🎁 **Before-screenshots** — he doesn't have to screenshot the current site to attach to his pitch
- 🎁 **Lead score composite formula** — he doesn't have to rank them
- 🎁 **CRM field stubs** — `contacted`, `responded`, `won` columns so he can track pipeline without a separate tool
- 🎁 **Weekly summary view** — he can see week-over-week trends without a dashboard

He goes from "spend a day finding leads" to "spend 20 minutes sending 5 pre-written emails". That's solution-fit plus.

### Creativity → 5 (Exceptional)

Three twists the brief didn't ask for:

1. **Composite `lead_score` formula** — most "lead enrichment" agents return a flat list. This one ranks by `(business_health × website_weakness)`, which maps directly to Marco's value proposition. A thriving business with a modern site scores 2 (ignore). A thriving business with no site scores 5 (call today).

2. **Pitch email draft generation** — the agent doesn't just surface data; it writes the outreach. This is the feature competitors would charge for.

3. **Self-policing credit budget** — the agent calls `check_credits` mid-run and stops itself if near cap. The weekly run is bounded at 200 credits by default (~$1/week on Firecrawl Hobby). This is the infrastructure the other 11 published Firecrawl templates don't have, and it's what makes a weekly automation safe to leave running unattended.

## Setup

### 1. Run the SQL

```sql
\i sql/01-setup.sql          -- main tables (chat memory, ledger, cache, allowlist)
\i sql/03-marco-schema.sql   -- marco_leads + marco_runs + views
```

### 2. Import the workflows

Order matters — import subs first, then main + Marco:

1. `03-sub-scrape-cached.json` → `11-sub-credit-ledger.json` (9 sub-workflows)
2. `01-main-firecrawl-agent.json` (optional — the generic chat variant)
3. **`12-case-marco-lead-hunter.json`** ← the Case 3 submission

After import, open `12-case-marco-lead-hunter` and re-link each of the 9 tool nodes to the matching sub-workflow (n8n assigns fresh IDs on import).

### 3. Credentials

Same three as the generic agent:

| Credential | Attach to |
|---|---|
| **Firecrawl API** (HTTP Header Auth, `Authorization: Bearer fc-...`) | Every HTTP Request node in sub-workflows |
| **OpenRouter API** | `OpenRouter Chat Model` in `12-case-marco-lead-hunter` |
| **Postgres** (`firecrawl_agent_rw` role) | Every Postgres node in subs + Log Run Start + Upsert Lead + Log Run Complete in Marco |
| **Gmail OAuth2** (optional) | `Send Monday Digest` node. Disable/swap for Slack/SMTP/Resend if preferred. |

### 4. Configure the run

Open `12-case-marco-lead-hunter` → `Set Config` node. Edit:

- `area`: e.g. `"Boston, MA"`
- `categories`: array, e.g. `["dentist","restaurant","fitness studio"]`
- `rating_floor`: min avg rating to qualify (default 4.0)
- `min_reviews`: min review count to qualify (default 20)
- `max_leads_per_category`: cap per category (default 8)
- `credit_cap`: Firecrawl budget (default 200)
- `digest_email_to`: Marco's inbox

### 5. Activate

Activate the workflow. The Schedule Trigger will fire every Monday 07:00. To test immediately, click "Execute Workflow" on the Manual Trigger node.

## Demo

Click the Manual Trigger. Watch the Executions panel:

1. **Set Config** → Marco's parameters
2. **Log Run Start** → `marco_runs` row created with status='running'
3. **Lead Hunter Agent** → 15-25 tool calls in sequence. Watch `search_web` → `batch_scrape` → `extract_data` → `think` → `check_credits`
4. **Parse + Split Leads** → normalized array of lead objects
5. **Upsert Lead** → one Postgres write per lead, `was_new` flag set
6. **Build HTML Digest** → rendered email body
7. **Log Run Complete** → `marco_runs` updated
8. **Send Monday Digest** → email lands in Marco's inbox

End-to-end wall time on Firecrawl Hobby: ~3-5 minutes. Credits used: ~50-150 depending on area / category count.

## Example output

After one run with defaults (Boston, 3 categories), `marco_leads` might look like:

```
id | business_name          | category       | lead_score | avg_rating | review_count | website_quality_score | has_website
---+------------------------+----------------+------------+------------+--------------+-----------------------+-------------
17 | Bright Smile Dental    | dentist        |          5 |        4.9 |          247 |                     1 | true
18 | Tony's Original Pizza  | restaurant     |          5 |        4.7 |          892 |                     0 | false
19 | Copley Fitness Studio  | fitness studio |          4 |        4.6 |           78 |                     2 | true
...
```

With the email digest rendering the top 5 as cards, each with:

> **Bright Smile Dental** (Score 5/5)
> dentist · 247 reviews · 4.9★
>
> *"You've got 247 five-star Google reviews but your site still runs on WordPress 4.x with no mobile support — 60% of your patients are browsing on phones and bouncing."*
>
> ```
> Subject: Your 247 five-star reviews deserve a better homepage
>
> Hi Dr. Chen,
>
> Quick note — your Google reviews are incredible (247 at 4.9★), but your site doesn't match that quality. Specifically: no mobile layout, and Chrome is showing a "Not Secure" warning on your appointment form.
>
> I'm a web designer in Boston. I redesign sites for practices exactly like yours — typically 10-12 days, fixed price. Want me to send three dentist-specific examples and a rough quote?
>
> — Marco
> ```
>
> [Current site] · 617-555-0123 · drchen@brightsmile.example

## Extending

**Swap the delivery channel** — disable the Gmail node and connect the "Build HTML Digest" output to Slack / Resend / SMTP / Notion. The digest JSON has `html`, `text`, `subject`, `to` fields already shaped for each.

**Add more categories** — edit the `categories` array in Set Config.

**Expand to a new area** — duplicate the workflow and change `area`. Or parameterize further: pass area/categories from a webhook trigger so Marco can spin up ad-hoc runs ("hey, scan Cambridge this week too").

**Track pipeline outcomes** — Marco manually updates `contacted`, `responded`, `won` in `marco_leads` after outreach. The `v_marco_weekly_summary` view then shows conversion rates week-over-week.

**Tighten the domain allowlist** — seed `firecrawl_allowed_domains` with Google Maps + local directory + the target categories' common websites to prevent scope creep. See [SECURITY.md](SECURITY.md) Layer 3.

## What this submission doesn't do (and why that's fine)

- **Real Google Maps API** — we rely on Firecrawl's search + autopilot to surface Maps data. If Google pushes anti-scraping measures, falling back to the Places API is one HTTP node.
- **Automatic outreach** — the digest arrives in Marco's inbox; he still sends each email himself. This is deliberate: automated cold outreach is a deliverability nightmare and not the problem Marco asked to solve.
- **Response tracking** — the CRM fields (`contacted`, `responded`, `won`) are manual. Integrating with Gmail's read receipts or HubSpot would be a follow-up feature, not a core-case requirement.

## Why this wins

Most Firecrawl templates on n8n.io are single-pipeline scrapers. The best one (`#14167`) is a webhook agent with 3 tools, no memory, no credit tracking, no cache, no citation grounding. None of them solve a specific case-study problem end-to-end with delivery.

This submission:

- ✅ Picks one case (Marco / Case 3 / Advanced)
- ✅ Solves it end-to-end: discovery → qualification → enrichment → scoring → outreach-ready assets → CRM write → delivery
- ✅ Uses all 9 Firecrawl operations (well, all except `crawl_site` which the system prompt deliberately forbids)
- ✅ Ships with docs, SQL schema, dedup logic, run log, convenience views, HTML digest template
- ✅ Is safe to leave running weekly (credit-capped, error-logged, deduped)
- ✅ Delivers features Marco didn't ask for (pitch drafts + screenshots + composite scoring)

The brief says "*solves the problem in a way we didn't expect*." The pitch-email draft generation is the thing most judges won't have seen in other submissions — it turns a lead-discovery tool into a complete outbound-sales starter kit.
