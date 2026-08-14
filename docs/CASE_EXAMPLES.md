# Case Examples — reference patterns

The challenge brief ([CHALLENGE_BRIEF.md](CHALLENGE_BRIEF.md)) presents three scenarios: **Aisha** (starter), **Daniel** (intermediate), and **Marco** (advanced).

**This repo's submission targets Marco (Case 3 — Advanced).** See [MARCO_CASE.md](MARCO_CASE.md) for the shipped workflow + full submission writeup.

This document keeps Aisha and Daniel as **reference patterns** for readers who want to adapt the same sub-workflow substrate to the other cases. They're *not shipped* as standalone workflows — only Marco is. But the patterns below are concrete enough to implement in an afternoon using the existing 9 sub-workflows.

---

## ✅ Case 3 — Marco: Local Lead Enrichment (SHIPPED)

**Difficulty:** Advanced ⭐⭐⭐ · **Status:** Shipped as `workflows/12-case-marco-lead-hunter.json`

See [MARCO_CASE.md](MARCO_CASE.md) for the full submission writeup: architecture, scoring rubric mapping, setup, example output, and extension points.

**TL;DR:** Every Monday at 07:00, discovers local businesses with thriving reviews + outdated websites, computes a composite lead score, generates personalized pitch email drafts, upserts into `marco_leads`, and emails Marco a Monday-morning digest with 5 ready-to-send outreach cards.

---

## Reference: Case 1 — Aisha: Package evaluator (Starter ⭐)

**Not shipped — reference pattern only.**

**Client problem:** Aisha evaluates new npm libraries twice a week. Manual research across npm, GitHub, docs, and vulnerability databases takes 30 min per package.

**What she needs:** An on-demand structured snapshot she can share in Slack.

### Implementation sketch using this repo's substrate

Create `workflows/13-case-aisha-package-eval.json` (not in this repo) mirroring the Marco pattern:

- **Trigger:** Webhook `POST /package-eval` with body `{package_name: "firecrawl-js"}`. Or Slack slash command node → webhook.
- **Agent:** Reuse the 9 sub-workflows. System prompt tailored to:
  1. `search_web("firecrawl-js npm")` → find npmjs page + GitHub repo
  2. `batch_scrape([npm_url, github_url, docs_url])` → parallel fetch
  3. `search_web("firecrawl-js vulnerabilities OR CVE")` → surface security issues
  4. `search_web("firecrawl-js alternatives OR vs")` → discover 2-3 alternatives
  5. `batch_scrape([alt1_url, alt2_url, alt3_url])` → their pages
  6. `extract_data(all_urls, schema={license, weekly_downloads, stars, open_issues, last_commit_age_days, typescript_support, bundle_kb})`
  7. `think` → compute `verdict` (adopt/trial/avoid) based on maintenance + popularity + vulnerabilities
- **Output:** Structured JSON
  ```json
  {
    "package": "firecrawl-js",
    "verdict": "adopt | trial | avoid",
    "npm_stats": { "weekly_downloads": 12000, "last_release_days_ago": 14 },
    "github_stats": { "stars": 1800, "open_issues": 12, "last_commit_days_ago": 3 },
    "license": "MIT",
    "vulnerabilities": [],
    "alternatives": [
      { "name": "playwright", "tradeoff": "heavier but broader" }
    ],
    "risks": ["small maintainer team (bus factor 1)"],
    "sources": [{ "url": "...", "type": "npm" }]
  }
  ```
- **Delivery:** Slack Block Kit. The structured JSON maps cleanly to Block Kit sections.

### Why this would hit 5/5 on the rubric

- **Enrichment depth:** npm + GitHub + vuln + alternatives + bundle size in one agent turn
- **Smart orchestration:** search → parallel batch scrape → extract with schema — cost-ordered, right tool each step
- **Output quality:** Slack-ready blocks with verdict chip ("Trial" badge in green) + readable sections
- **Solution fit:** directly answers "should we adopt this?" — team lead acts without further research
- **Creativity:** the alternatives comparison with tradeoffs is the unexpected twist — most package scrapers stop at one library

### Effort estimate

~3-4 hours to implement on top of the existing substrate. The sub-workflows require no changes; only a new main workflow with a webhook trigger + Slack delivery node.

---

## Reference: Case 2 — Daniel: Job Scout Hunter (Intermediate ⭐⭐)

**Not shipped — reference pattern only.**

**Client problem:** Daniel spends 30 min/day scrolling job boards for remote senior Python backend roles. By the time he finds one, 200+ applicants are ahead.

**What he needs:** Weekly Monday-morning email brief of new roles (last 7 days) with company context, salary range, and listing age.

### Implementation sketch using this repo's substrate

Create `workflows/14-case-daniel-job-scout.json` (not in this repo) mirroring the Marco pattern:

- **Trigger:** Schedule Trigger weekly Monday 07:00 (same cron as Marco)
- **Agent:** Reuse the 9 sub-workflows. System prompt tailored to:
  1. `search_web("senior Python backend remote last 7 days", limit=15)` → aggregator listings
  2. `map_site("weworkremotely.com/categories/remote-back-end-programming-jobs")` → recent postings
  3. `think` → filter to roles posted in the last 7 days, Python + backend
  4. `batch_scrape(filtered_urls)` → 5-10 postings
  5. For each company: `search_web("<company_name> funding size")` + `extract_data([company_urls], schema={size, tech_stack, funding_round, remote_policy, glassdoor_rating})`
  6. `think` → score each role by fit (stack match + salary + company size preference) + freshness
- **Output:** Structured JSON
  ```json
  {
    "week_starting": "2026-04-22",
    "roles": [
      {
        "title": "Senior Python Backend Engineer",
        "company": "Example Corp",
        "url": "...",
        "posted_days_ago": 3,
        "salary_range": "$160K - $200K",
        "location": "Remote (US)",
        "company_size": "50-200",
        "funding": "Series B, $60M",
        "tech_stack": ["Python","FastAPI","Postgres","AWS"],
        "glassdoor_rating": 4.3,
        "fit_score": 5,
        "notes": "Matches stack exactly; listing is 3 days old so applicant pool still shallow"
      }
    ]
  }
  ```
- **Delivery:** Gmail node with HTML digest (reuse the Marco digest pattern — just different card template)

### Why this would hit 5/5 on the rubric

- **Enrichment depth:** role + company + funding + stack + age + Glassdoor — all in one weekly pass
- **Smart orchestration:** cheap `search_web` + `map_site` first, `batch_scrape` for content, premium `extract_data` for company signals — cost cascade identical to Marco
- **Output quality:** HTML digest sortable by fit score, each card shows age + salary prominently (the two signals that matter most)
- **Solution fit:** Monday morning delivery per the brief, 7-day freshness window, fit score matches Daniel's stack
- **Creativity:** listing-age ranking tied to applicant-pool size inference — gives Daniel the "be faster than everyone else" edge he asked about

### Effort estimate

~4-5 hours. Slightly more than Aisha because company enrichment is a second extract_data pass per role.

---

## Shared infrastructure

Both reference patterns would reuse, unchanged:

- All 9 sub-workflows (`03` through `11`)
- The Postgres credit ledger + scrape cache — so follow-up evaluations of the same package / company don't burn fresh credits
- The domain allowlist pattern (optional — e.g. restrict Aisha's agent to `npmjs.com`, `github.com`, `osv.dev`)
- The `check_credits` budget self-policing loop
- The JSON output validation pattern in the main workflow's Parse node

That's the value of building on this substrate: the hard infrastructure work is already shipped. Adding a new case is a new main workflow with a new system prompt, nothing more.

---

## Why one case beats three

The challenge rubric scores each submission against a specific client's problem. Building all three cases at once means every one of them is shallow — each client's pitch email or Slack block or company enrichment would be a generic template rather than a case-specific polish.

**Marco's submission goes deep**: the composite `lead_score` formula, the pitch email drafting, the before-screenshot capture, the weekly rollup view, the CRM field stubs — these are the "additional value the client didn't think to ask for" that moves Solution fit from 3 to 5.

The path to 5/5 is always the same: pick one, go deep. This repo does that for Marco.
