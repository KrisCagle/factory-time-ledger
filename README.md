# Factory Time Ledger

Logs human time to Harvest per ticket automatically, even when an AI factory works a batch of tickets at once.

- **Direct time** (reviewing or QAing a ticket) goes straight to that ticket.
- **Batch overhead** (kicking off a batch, fixing a shared CI break) is pooled and split across the batch's tickets by agent points, agent time, or evenly.
- **Agent time and cost** are tracked per ticket for margin and efficiency reporting. They are never billed.
- Entries are built as **drafts** you review and approve. Nothing reaches Harvest until you send it, and it runs in **dry-run** until Harvest credentials are added.

It is factory-agnostic. Events use [Scarif](https://github.com/twinsunllc/scarif-web)'s vocabulary (work items keyed by Jira key, Scarif's `event_type` names, agent runs with cost), so ai-dev-factory, Scarif, and local Claude Code can all report into it.

## Run it locally

Requirements: Ruby 3.2+, Bundler, and Docker Desktop (running).

```bash
git clone https://github.com/KrisCagle/factory-time-ledger.git
cd factory-time-ledger
bin/setup            # installs gems, starts Postgres in Docker, builds the database (with demo data the first time)
bin/dev              # starts the app on port 3001
```

Open http://localhost:3001. To use a different port: `PORT=4000 bin/dev`.

The app's database runs in Docker on port **5434**, so it won't clash with Scarif's or any other Postgres on 5432. `bin/setup` starts it for you.

`bin/setup` is safe to re-run: it only creates and migrates, and never deletes data. Demo data is loaded only into a brand-new database. To wipe everything and start over with fresh demo data, run `bin/setup --reset` (don't do this once you're logging real time).

**Prefer your own Postgres?** In `.env`, set `DB_USER`, `DB_PASSWORD` and `DB_PORT` to match it, set `USE_DOCKER_DB=false`, then run `bin/setup`.

## Click-through tour (demo data)

The demo is dated relative to today. The **previous weekday** has a full day; **today** has a morning.

1. **Today** → click **← Prev**. You'll see a timeline of the demo developer's day: green blocks on tickets, amber blocks of batch overhead, grey unattributed time. The table shows each ticket's direct time plus its share of overhead.
2. **Batches** → *Acme morning batch*. See how 40 minutes of overhead splits across five tickets by agent points (ACME-103, at 5 points, takes the biggest share). Open *Beacon batch*: one ticket is unsized, so the split falls back to agent time.
3. **Tickets** → *ACME-103*. Human time vs. agent time and cost, one rework loop, and the full pipeline timeline.
4. **Harvest drafts** → **← Prev**. Drafts for the day, one already approved. Edit hours or notes, approve, then **Send approved (dry run)** and expand *Payload* to see exactly what would be posted. Beacon tickets show *Not mapped* because that project has no Harvest IDs yet.
5. **Settings**. Change the split rule and watch the Batches and Today pages change. The Harvest connection card walks through going live.
6. **Report** → *Last 30 days*. Per-ticket human time, agent cost, and rework rate, with totals. **Download CSV** to share it.
7. On **Today** or any ticket, use **Track active time → Start working**. Heartbeats every 30 seconds (paused when the tab is hidden or you've been idle for 2 minutes) build a live attention span. Stop, reload, and it's on the timeline.

## Going live with Harvest

**Settings → Harvest connection** has a *Going live* checklist that tracks each step:

1. **Add your Harvest token.** Create a personal access token at https://id.getharvest.com/developers (the page also shows your account ID), put both in `.env`, and restart `bin/dev`:
   ```
   HARVEST_ACCESS_TOKEN=...
   HARVEST_ACCOUNT_ID=...
   ```
2. **Test the connection.** Shows the account and person the token belongs to, and confirms the account tracks durations. It also adds you as a person if you aren't one yet.
3. **Load your projects from Harvest.** Pulls in every project you're assigned to, with the tasks assigned to each.
4. **Map a repo.** In *Projects → Harvest*, pick a Harvest project for each repo. Tasks that look like development, QA, and project management are filled in for you; check them, then **Save**.
5. **Run a test entry.** Creates a 0.01-hour entry on the project, reads it back, deletes it, and confirms it's gone. Nothing is left in your timesheet.
6. **Send and verify a real entry.** Add a real ticket on the **Tickets** page (or let a factory send one), track time on it with **Start working**, refresh drafts, approve, and send. Each sent entry is read back from Harvest and marked *verified*. **Undo** deletes it from Harvest and puts the draft back to approved.

**Before step 6, remove the demo data** (Settings → *Remove demo data*, or `bin/rails ledger:remove_demo`) so your Today page and drafts only show real work. Real tickets, projects, people, and Harvest settings are kept.

### Safety checks

While Harvest is connected, a draft is only sent when:

- **Test connection** has passed, and the account tracks **durations**. Accounts set to start/end times are blocked, since v1 only sends hours; a Harvest admin can switch the account setting.
- The draft's Harvest project is one **loaded from your Harvest**, and its task is **assigned to that project**.

So demo data (which uses made-up Harvest IDs) and mistyped IDs are refused with a clear message instead of landing on the wrong project. Re-run **Load projects from Harvest** whenever your Harvest assignments change.

Entries post as the token's owner. To post for a teammate, the token needs Harvest admin or manager rights and the person needs a Harvest user ID in Settings.

## Connecting Scarif (read-only)

The ledger can read your work from [Scarif](https://github.com/twinsunllc/scarif-web) without any change to Scarif. It only sends `GET` requests, and everything it reads needs just the **`work_item:read`** scope.

1. In Scarif, open **Settings → API tokens** and create a token with only `work_item:read`.
2. Add it to `.env` and restart `bin/dev`:
   ```
   SCARIF_API_TOKEN=...
   ```
   (`SCARIF_URL` defaults to `https://scarif.twinsun.dev`.)
3. In **Settings → Scarif connection**, click **Test connection**, then **Sync now**.

After that it syncs in the background every 5 minutes while the app runs (`SCARIF_SYNC_MINUTES` to change, `SCARIF_POLL=false` to turn off). `bin/rails scarif:sync` runs one sync from a terminal.

What it reads, and what it becomes here:

| Scarif `/api/v2` | In the ledger |
|---|---|
| `GET /me` | Who the token belongs to, and its scopes |
| `GET /work_items` (newest first, cursor paging) | Tickets: Jira key, summary, repo, agent points, status |
| `GET /work_items/:id/node_runs` | Agent runs with timing and cost (factory items) |
| `GET /work_items/:id` → `stages` | Agent runs with timing (older, non-factory items) |
| `GET /factory_asks?state=all&jira_key=` | Waiting on you / answered, review approvals (`approve`), rework (`revise`, `reject`) |
| Same person, enqueued within 10 minutes | An inferred batch |

- By default it only reads work items **you** enqueued (Settings: *Only work items I enqueued*). The first sync looks back 14 days; later syncs re-read only items that changed.
- Agent cost always matches Scarif's `total_cost_usd`. Any cost Scarif doesn't itemize per run goes on one "cost not itemized by Scarif" row.
- Scarif doesn't record active human time, so that still comes from heartbeats (the tracker, or a factory's UI).
- Repos from Scarif show up under **Settings → Projects → Harvest**; map them to a Harvest project before their time can be sent.

## Connecting Foreman (read-only)

[Foreman](https://github.com/twinsunllc/foreman) follows each Jira story through Twin Sun's process. The ledger can show, on each ticket, which step it's at and how long each step **waited for someone** versus **was worked on**. Nothing changes in Foreman: apart from the sign-in exchange, every call is a `GET`.

1. In **Settings → Foreman connection**, click **Sign in to Foreman**. Use a browser where you're signed in to Foreman.
2. Foreman asks you to approve `factory-time-ledger`. Pick **everything you can do** (the read endpoints are on the administration API, which "task surface only" can't reach), and how long the sign-in lasts, up to 12 hours.
3. Foreman sends you back to `http://127.0.0.1:3001/callback`, and the ledger reads your tickets.

This is Foreman's own command-line sign-in (`foreman login`): a one-time code plus a secret only the ledger holds (PKCE). The token is stored in the ledger's local database, ends on its own, and can be revoked any time in Foreman's token list. Sign-ins don't renew, so sign in again when Settings says it has ended.

| Foreman `/api/administration/v1` | In the ledger |
|---|---|
| `GET /me` | Who you're signed in as, and your scopes |
| `GET /inferred-runs/jira:<KEY>` | The ticket's workflow, current step, and each step's entered / claimed / left times |
| `GET /stories/<KEY>/timeline` | The engine's timeline, where your account has a granted scope (skipped quietly otherwise) |

- Reading inferred runs needs a roster entry in Foreman; timelines need a granted scope. Both come from a Foreman administrator.
- "Picked up by" shows **You** when Foreman's claimer is your Harvest user. Other people show by type, since Foreman identifies them by Jira or Harvest IDs.
- It refreshes hourly while signed in (Foreman saves inferred runs hourly); `FOREMAN_SYNC_MINUTES` changes that.
- No money figures come from Foreman.

## Sending events from a factory

`POST /api/v1/events` with JSON. Send `{"events": [ ... ]}` to post several at once. Re-sending an event with the same `source` + `event_id` is ignored, so retries are safe.

```json
{
  "source": "ai-dev-factory",
  "event_id": "unique-per-source",
  "event_type": "stage_completed",
  "occurred_at": "2026-10-20T14:05:00-05:00",
  "jira_key": "ACME-101",
  "summary": "Add CSV export",
  "repo": "twinsunllc/acme-portal",
  "batch_id": "batch-2026-10-20-a",
  "batch_label": "Tuesday morning batch",
  "agent_points": 2,
  "person_email": "you@example.com",
  "data": { "stage_id": "st_123", "stage_type": "implement", "cost_usd": 2.10, "tokens": 310000 }
}
```

Required: `source`, `event_id`, `event_type`, `occurred_at`, `jira_key`. Everything else is optional and only needs sending once (on the first event for a ticket is fine).

Event types with side effects:

| event_type | Effect |
|---|---|
| `pipeline_started`, `wait_human_resolved` | Ticket status → in progress |
| `wait_human_entered`, `escalation` | Ticket status → waiting on human |
| `pipeline_completed` / `pipeline_cancelled` | Ticket done / cancelled |
| `stage_claimed` | Starts an agent run (needs `data.stage_id`) |
| `stage_completed`, `stage_failed`, `stage_cancelled` | Ends the run; records `data.cost_usd`, `data.tokens` |
| `agent_points_recorded` | Sets `data.agent_points` |
| `human_review_changes_requested` | Counts as a rework loop |

Any other `event_type` (for example `pr_created`, `pr_merged`, `ci_check`) is stored on the ticket's timeline.

## Sending attention heartbeats

`POST /api/v1/attention` whenever a person is actively working on something, about every 30 seconds:

```json
{ "person_email": "you@example.com", "activity": "review", "jira_key": "ACME-101" }
```

For batch-level work, send `"source"` and `"batch_id"` instead of `jira_key`. `activity` is one of `development`, `review`, `qa`, `supervision`. Heartbeats within the idle limit (Settings, default 3 minutes) extend one span; a longer gap starts a new one.

If `LEDGER_API_TOKEN` is set in `.env`, send it as an `X-Ledger-Token` header. If it's blank, local requests are accepted without one in development.

Quick test from a terminal:

```bash
curl -X POST localhost:3001/api/v1/attention -H 'Content-Type: application/json' \
  -d '{"person_email":"demo.developer@example.com","activity":"review","jira_key":"BEACON-22"}'
```

## How attribution works

The rules live in `lib/attribution/engine.rb`, plain Ruby with no Rails dependency:

1. Attention is single-threaded. If spans overlap, the later one wins.
2. Time on a ticket is direct time for that ticket.
3. Time on a batch is overhead, split across the batch's tickets. Agent points falls back to agent time if any ticket is unsized; agent time falls back to an even split. Splits are in whole seconds and always add back up exactly.
4. Time on neither is unattributed. It's shown on Today but never drafted.

Refreshing drafts re-runs this for the day. Approved and sent drafts are never changed by a refresh.

## Factory time

While a factory works your tickets, you're free to do other things, and the factory's working time on each ticket becomes time on your draft for it. At the end of the day you review one draft per ticket, approve, and send.

The rules (`lib/attribution/factory_time.rb`):

- A ticket's factory time is when at least one agent run was working on it. Two runs on the same ticket at once count once.
- When several tickets are worked at the same moment, by default they **share** that stretch, so the day's total never exceeds the time that actually passed. Settings can give each ticket its **full** time instead, or turn factory time **off**.
- Time with nothing running isn't counted, and time you tracked by hand isn't counted twice.
- It's logged as **Development** by default (Settings can change it), with a note like "includes 80m of factory time".
- Approved and sent drafts never change when more factory time arrives later.
- With Scarif connected, today's drafts for the person the Scarif token belongs to are refreshed after every Scarif check (every 5 minutes), so they're current when you open them. **Refresh drafts** still works for other days and other people.

Agent runs come from the factories: Scarif's node runs (Settings → Scarif connection) and events from any factory (see *Sending events from a factory*).

## Ticket metrics report

**Report** shows, for the person picked in the header and a date range (presets, or pick dates):

| Column | What it is |
|---|---|
| Hands-on | Time tracked on the ticket plus its share of batch overhead |
| Factory | The factory working the ticket while you were free (see *Factory time*) |
| Human total | Hands-on + factory: what the Harvest drafts are built from |
| Sent | Hours actually sent to Harvest for those days |
| Agent time / cost | Agent runs that started in the range (never billed) |
| Reviews | Each approval or send-back. A ticket finished with no recorded approval counts one passing review |
| Rework / rework rate | Send-backs, and send-backs ÷ reviews |

Totals add first-pass rate (reviewed tickets never sent back) and agent cost per ticket. **Download CSV** gives the same rows plus a totals line, ready to share. The figures are computed by `lib/metrics/ticket_report.rb`, plain Ruby like the attribution rules.

## Tests

```bash
bin/rails test                                   # everything
ruby -Ilib test/lib/attribution_engine_test.rb   # just the attribution rules, no database needed
ruby -Ilib test/lib/ticket_report_test.rb        # just the report math, no database needed
```

Harvest is tested against `test/support/fake_harvest_client.rb`, an in-memory stand-in that answers like the real API, so tests never touch a real Harvest account.

GitHub Actions runs every migration from scratch and the full suite on each push to `main` (`.github/workflows/ci.yml`).

## Roadmap

- **ai-dev-factory**: post events and attention heartbeats from the factory UI's inbox and review walkthrough.
- **Local Claude Code**: hooks that post events for sessions tied to a Jira key.
- **Foreman**: read-only process view done (see *Connecting Foreman*). Next, possibly, Foreman inbox activity as attention time, and the ledger as a Foreman implementor for a log-time step (needs a registry contract).
- **Scarif**: read-only adapter done (see *Connecting Scarif*). Next, optionally, Scarif sending attention pings from its ask and review pages, so time answering asks is tracked automatically.
- Harvest timestamp-mode accounts, per-person views for a team lead, and weekly rollups.
