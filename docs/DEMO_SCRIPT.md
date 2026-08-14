# Demo Script — Marco's Lead Hunter (Case 3)

3-minute walkthrough script for the submission video. Covers the Marco workflow end-to-end: trigger → agent → enrichment → database → email digest.

## Pre-flight

Before recording:

1. Run `sql/01-setup.sql` and `sql/03-marco-schema.sql` on a fresh Postgres.
2. Create the three credentials: Firecrawl API, OpenRouter API, Postgres (`firecrawl_agent_rw`), Gmail OAuth2.
3. Import all 11 sub-workflows + `12-case-marco-lead-hunter.json`.
4. Open `12-case-marco-lead-hunter` and re-link each tool node to its sub-workflow.
5. Edit `Set Config` → set `area` to your test market (Boston works well — lots of real dentists), pick 2 categories to keep demo length reasonable, set `digest_email_to` to your own inbox.
6. `TRUNCATE public.marco_leads;` and `TRUNCATE public.marco_runs;` for a clean slate.
7. Activate the workflow. Open the canvas in one browser window, Executions panel in a second, and your Gmail inbox in a third.

## Opening (0:00 – 0:20)

**Narration (voiceover or on-camera):**

> "This month's n8n challenge asks you to build an AI-powered web crawler agent with Firecrawl. I picked Case 3 — Marco, the freelance web designer. Marco spends a full day every week manually finding local businesses with outdated websites. I built him an agent that runs every Monday at 7am, does the whole job, and emails him 5 ready-to-send pitch emails before he finishes his first coffee."

**Screen:** workflow canvas at fit-to-view.

## Act 1 — The architecture in 20 seconds (0:20 – 0:40)

**Narration:**

> "Here's the whole thing. On the left: a Schedule Trigger fires every Monday morning. In the middle: a LangChain Tools Agent with 9 Firecrawl tools wired in. On the right: the agent's output gets parsed, upserted into a Postgres leads table, deduplicated against prior weeks, and formatted into a Monday-morning email digest."

**Screen:** pan across the canvas left-to-right. Pause on the agent node, then on the tool fan-out, then on the Upsert → Build Digest → Send Email chain.

## Act 2 — Running it live (0:40 – 2:00)

**Narration:**

> "Let me run it right now."

**Action:** click Manual Trigger → Execute Workflow.

> "While it's running, let me show you what's actually happening. The agent discovers candidates with `search_web` — that's cheap, 2 credits per 10 results. It uses `think` to filter them against Marco's criteria: 4-star minimum, 20+ reviews. Then it `batch_scrape`s the websites — one call, up to 25 URLs in parallel, way cheaper than looping. Then `extract_data` pulls the structured signals: HTTPS, mobile viewport, copyright year, detected CMS, design era. All in one Firecrawl call with a JSON Schema for validation."

**Screen:** Executions panel showing the agent node expanding. Point to the tool-call cascade as it happens.

> "And — this is the part other Firecrawl agents don't have — it's calling `check_credits` mid-run. That's a pure Postgres aggregate. Zero Firecrawl credits. The agent knows exactly how much of its budget it's burned, and it stops itself if it hits 80%."

**Screen:** click on a `check_credits` tool call output, show the response:

```json
{
  "spent_this_session": 47,
  "credit_cap": 200,
  "remaining_budget": 153,
  "advice": "153 credits remaining. OK to continue."
}
```

> "For each qualified lead, the agent computes a composite score: business health — that's the review count and rating — multiplied by website weakness. A thriving business with a great website scores low. A thriving business with no website scores 5. That's Marco's dream lead."

## Act 3 — The database (2:00 – 2:20)

**Narration:**

> "While it finishes, let me show you the database."

**Screen:** switch to a Postgres client. Run:

```sql
SELECT id, business_name, category, lead_score, avg_rating, review_count,
       website_quality_score, pain_point_hook
FROM marco_leads
ORDER BY lead_score DESC, discovered_at DESC
LIMIT 5;
```

> "Here's what just got written. Five leads, all scored 4 or 5. Every row has a personalized pain-point hook already generated. The agent isn't just surfacing data — it's writing the opener Marco will use to start the conversation."

**Screen:** scroll right to show the `pitch_email_draft` column.

> "And here — it wrote a complete pitch email. Subject line, 3 lines of body, personalized to each business. Marco can literally copy-paste this into Gmail."

## Act 4 — The Monday digest email (2:20 – 2:45)

**Narration:**

> "Now watch."

**Screen:** switch to Gmail inbox. A new email titled "🎯 Marco's Monday leads — 5 new in Boston, MA" appears.

**Action:** open the email.

> "This is what Marco gets at 7am every Monday. Five cards. Each card has the business name, the category, the review count, the score. The highlighted quote is the pain-point hook. The code block below is the full pitch email, ready to send. Marco's entire workflow for this week is: read these cards, pick the 5 he likes, paste each one into Gmail, hit send. 20 minutes total."

**Screen:** scroll through the email showing all 5 lead cards.

## Act 5 — Credit accounting + closing (2:45 – 3:00)

**Narration:**

> "One last thing. This whole run — discovering 15 businesses across 3 categories, scraping websites, extracting structured signals, generating pitch emails — used about 70 Firecrawl credits. Marco has 100,000 free credits from the n8n/Firecrawl partnership. That's over a thousand weekly runs before he pays a cent."

**Screen:** run:

```sql
SELECT * FROM v_marco_weekly_summary LIMIT 3;
```

Show the rollup row for this week.

> "Everything's logged. Weekly rollups in one view, per-session credit spend in the ledger table, run status in `marco_runs`. Marco's never surprised by his bill and never has to trust the agent blindly — every tool call is traceable back to a Postgres row."

**Screen:** back to the workflow canvas, zoomed out so the whole solution is visible.

> "One agent. Nine Firecrawl tools. A Postgres ledger, a scrape cache, a Monday-morning email. That's Marco's lead hunter. Case 3, solved."

## Optional extended cuts (if you have time)

**The dedup feature:**

Run the workflow a second time, same area + categories. Show that `marco_leads` now has 0 new rows, 5 updated rows (last_seen_at refreshed). The email digest says "0 new, 5 re-verified" instead. Demonstrates the weekly run doesn't spam Marco with duplicates.

**The credit cap in action:**

Edit Set Config → set `credit_cap` to 30. Run. The agent will call `check_credits`, see it's near-cap after 2 `batch_scrape` calls, and gracefully stop with fewer leads — documenting the partial state in `marco_runs.notes`.

**The generic agent (brief mention, 10 seconds):**

> "One more thing — this repo also ships a generic chat-based Firecrawl agent with all the same tools, if you want an interactive variant. But the Marco workflow is the submission for this challenge."

## Narration style notes

- Stay concrete. Never say "intelligent" or "powerful" — show the SQL row, show the email.
- Use present tense for what's happening on screen ("it's calling check_credits"), past tense for what just finished ("the agent wrote this email").
- Avoid the words "just", "simply", "basically". Judges notice filler.
- End on the specific time savings: "a full day → 20 minutes".

## Timing budget

| Segment | Time |
|---|---|
| Opening | 0:20 |
| Architecture | 0:20 |
| Live run narration | 1:20 |
| Database reveal | 0:20 |
| Email digest reveal | 0:25 |
| Closing | 0:15 |
| **Total** | **~3:00** |

If you're over 3 minutes, cut the Act 3 database reveal — the email digest in Act 4 is strictly more impactful.
