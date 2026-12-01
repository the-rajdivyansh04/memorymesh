# MemoryMesh: Build Specification (for the coding agent)

Project: SNH'26 (SpectoV National Hackathon), AI track, problem SNH-AI-03 "MemoryMesh".
Build window: 1 Dec to 6 Dec 2026. Solo participant. Submission deadline: 6 Dec 2026 (time of day unknown; assume early afternoon IST).

---

## 0. Kickoff prompt (paste this into the agent first)

> You are building MemoryMesh, a deployed temporal memory and conflict-resolution layer for AI agents. Read `BUILD_SPEC.md` completely before writing code. Work one milestone at a time (M0 to M6). After each milestone: run `make test` and `make bench-dev`, commit, write `docs/explain/Mx.md` (at most 15 lines on the design decisions you made and why), update `STATUS.md` (what passes, what fails, what is deferred), and continue. STOP and wait for my reply at the human checkpoints marked **[HUMAN]**. Never edit expected values in benchmark files to make a test pass. Never print or report results you did not produce by running the code. Fix root causes, not tests. Prefer the simplest implementation that satisfies the acceptance criteria. If something in this spec is ambiguous or contradicts itself, stop and ask me instead of guessing.

Files to place in the repo before starting: `db/schema.sql` (provided), `benchmark/cases_dev.json` (provided as `benchmark_cases.json`; rename it).

---

## 1. Product in one paragraph

MemoryMesh is a memory layer that AI agents call over HTTP. An agent sends statements ("Server A was upgraded to Python 3.12"). MemoryMesh extracts a structured fact, decides with deterministic rules whether it duplicates, refines, replaces, coexists with, contradicts or is rejected against existing memory, stores the result with valid time, recorded time, source provenance and confidence, flags dependent facts for revalidation, and later answers questions ("What did Server A run last June?", "What did we believe on 10 January?") with the facts, sources and the rule that decided. A React dashboard shows each decision live. A benchmark proves it beats naive memory baselines.

**Design principle: the LLM proposes, deterministic rules decide.** The LLM only turns free text into structured facts. Everything else is plain, testable code.

## 2. Hard constraints (rules of the hackathon and of this build)

1. Individual project. Original code. Do not copy code from other projects.
2. Everything must be reproducible: seeded benchmark runs, pinned dependencies, one-command local setup.
3. No fabricated results anywhere (README, dashboard, video script). Numbers come from `benchmark/results/*.json` produced by `make bench-*`.
4. The demo may use cached LLM outputs and a rule-based fallback, but the UI and docs must say so ("Extraction: cached" / "Extraction: rule-based" / "Extraction: LLM live").
5. The benchmark is self-written. State that in the README.
6. Disclose all third-party libraries, models and APIs in `docs/disclosure.md`.
7. Keep dependencies small. No GPU, no model downloads over 100 MB, no separate graph database, no vector database.

## 3. Scope tiers

| Tier | Items |
|---|---|
| Must build | Structured ingestion, rules R0 to R9 plus R1b, cascade, two-time storage, provenance, recall, review actions, tests |
| Must demonstrate | One cascade, one historical query, one "what we believed" query, one human-resolved conflict, one stale-document rejection |
| Important | Sealed benchmark with 3 baselines, CI, deployed demo, sandbox key, reset endpoint, load-test number |
| Should (M3, cut if M2 fails) | Free-text LLM extraction with cache and rule fallback, `/v1/ask` |
| Stretch | Memory graph view, SDK, MCP wrapper, embeddings |
| Won't | Accounts, billing, rate limiting, mobile, fine-tuning |

---

## 4. Tech stack (pin exact versions in lockfiles)

- Backend: Python 3.11, FastAPI, Pydantic v2, SQLAlchemy 2.x Core (raw SQL allowed) with psycopg 3, pytest, ruff, httpx for tests.
- Database: PostgreSQL 16 with `btree_gist` and `pgcrypto`. Managed host must support `btree_gist`: **verify before choosing the host**.
- Extraction: provider-agnostic interface. One LLM provider via env var (`LLM_PROVIDER=gemini|openai|none`), temperature 0, strict JSON output validated by Pydantic.
- Retrieval for baselines: scikit-learn TF-IDF (no embedding model needed).
- Frontend: Vite, React 18, TypeScript, Tailwind CSS, React Query. React Flow only for the optional graph view.
- Tooling: Docker Compose (postgres, api, web), GitHub Actions CI, k6 for the load test, Makefile.
- Hosting: backend plus Postgres on a managed host with a free tier that does not delete the database (check limits), frontend on Vercel.

## 5. Repository layout

```
memorymesh/
  BUILD_SPEC.md  STATUS.md  README.md  Makefile  docker-compose.yml  .env.example
  .github/workflows/ci.yml
  db/schema.sql  db/seed.sql
  backend/
    pyproject.toml
    app/
      main.py  config.py  db.py  auth.py  models.py
      engine/  normalize.py  config.py  rules.py  decide.py  apply.py  cascade.py  recall.py  explain.py  review.py
      extraction/  base.py  llm.py  rule_based.py  cache.py  questions.py
      api/  remember.py  recall.py  ask.py  review.py  admin.py
    tests/  unit/  integration/
  benchmark/
    cases_dev.json  cases_test.json (sealed)  run.py  metrics.py  seed.py
    baselines/  append_only.py  latest_wins.py  simple_rules.py
    results/
  demo/scenario.json
  loadtest/recall.js
  web/   (Vite app)
  docs/  architecture.md  api.md  disclosure.md  error_analysis.md  explain/
```

Makefile targets (must exist and work): `make up`, `make down`, `make migrate`, `make seed`, `make test`, `make bench-dev`, `make bench-test`, `make loadtest`, `make lint`, `make dev` (api and web with reload).

---

## 6. Database

Start from the provided `db/schema.sql`. It has been applied to PostgreSQL 16 and its constraints were tested (overlap rejected for active facts, disputed facts coexist, close-then-insert versioning works, wrong insert order fails, unknown-date facts are exempt). It already includes `origin_id` on `memory_sources`, `extraction_confidence` and `new_attribute` on `memories`, a `condition` on `dependencies`, the `review_items` and `llm_cache` tables, and the full list of conflict resolutions. In M0, re-run the three schema tests below against your own Postgres anyway, and do not weaken any constraint to make code pass.

Still to write in M0: `db/seed.sql` with tenant `demo`, the attribute definitions below, default sources, and one hashed sandbox API key.

**Where reliability comes from:** `sources.reliability` is the single source of truth at runtime. When a source is first seen, create its row using the default for its kind from `engine/config.py`; a per-source override is allowed. The engine never reads the kind defaults directly after that.

**Attribute vocabulary (seed):** `python_version` one, `primary_db` one, `database` one, `os_version` one, `region` one, `role` one, `team` one, `support_hours` one, `languages_used` many, `runs_library` many. Unknown attributes default to `one` and set `new_attribute = true` and a review item.

**Versioning model (important):**
- Rows are never edited in place except to set `recorded_to`. A change closes the current version (`recorded_to = now()`) and inserts a new version row with the same `lineage_id`.
- Within one transaction: **first** close old versions, **then** insert new ones, so the exclusion constraint is never violated mid-transaction.
- All timestamps are UTC. A date-only statement becomes midnight UTC with `temporal_certainty = 'approx'`. Unknown dates stay NULL with `temporal_certainty = 'unknown'`. Never invent a date.

**Acceptance test for M0:** a pytest that proves (a) inserting two overlapping active facts for the same single-valued key fails, (b) a disputed fact can coexist with an active one over the same period, (c) a closed version plus a new version do not conflict.

---

## 7. Decision engine specification

### 7.1 Config (`engine/config.py`, one place, tested at boundaries)

```
RELIABILITY = {verified_db: .95, official_doc: .90, user_statement: .60, llm_inferred: .40, unverified_external: .30}
MARGIN = 0.25
EXTRACTION_MIN = 0.60
DUP_BUMP = 0.25            # confidence += (1 - c) * reliability * DUP_BUMP, only for independent origin
SUSPECT_FACTOR = 0.5
CASCADE_MAX_DEPTH = 3
```
Ablation flags (env or constructor): `cascade_enabled`, `reliability_enabled` (if false, every reliability = 0.5), `known_at_enabled` (if false, recall ignores `as_known_at`).

### 7.2 Statement (input to the engine)

```
Statement { tenant_id, entity, attribute, value, context="default",
            valid_from?, valid_to?, change_cue: bool, retracts_text?: str,
            depends_on: [ref], source{name, kind, origin_id?}, extraction_confidence,
            raw_text, stated_at }
```

### 7.3 Normalisation (`engine/normalize.py`)
- Entity: trim, collapse spaces, case-insensitive match against entity name and aliases. Create the entity if missing.
- Attribute: lower-case, map aliases to the canonical name.
- Value: lower-case, trim, collapse whitespace, strip a leading `v`, alias map (`postgres` to `postgresql`, `mongo` to `mongodb`, `py` to `python`). No fuzzy matching in M1 to M2.
- `refines(existing, incoming)`: true if incoming is the existing value plus extra dotted-version components (`3.12` to `3.12.1`) or existing is a whole-word prefix of incoming with extra detail (`postgresql` to `postgresql 16`), and values are not equal.

### 7.3b Action and rule names (must match the benchmark files exactly)

| Rule id | Action name |
|---|---|
| R0 | INSERT |
| R1 | DUPLICATE |
| R1b | MODIFY |
| R2, R3 | COEXIST |
| R4 | QUARANTINE |
| R5 | SUPERSEDE |
| R6 | INSERT_HISTORICAL |
| R7 | DISPUTE |
| R8 | NEEDS_REVIEW |
| R9 | RETRACT |
| (none) | LOW_EXTRACTION |

`change_cue` is an explicit boolean on every statement. Structured input and benchmark `incoming` objects carry it; the extractors set it from phrases like "migrated to", "upgraded to", "moved to".

### 7.4 Decision order (first match wins)

Input: the statement plus all current-belief rows (`recorded_to IS NULL`) for the same tenant, entity and attribute. `same_ctx` = those with the same context.

```
if statement.retracts_text or an explicit retraction target is found -> R9 RETRACT
if extraction_confidence < EXTRACTION_MIN -> LOW_EXTRACTION (store incoming as disputed, review item, no other change)
if no current-belief rows for entity+attribute            -> R0 INSERT (active)
if any same_ctx row with equal value_norm that is active, or historical with a window overlapping the incoming window -> R1 DUPLICATE
   (an equal value whose old window already closed and whose incoming window starts later is NOT a duplicate: fall through, it is a return to an old value. An undated incoming statement is treated as 'valid now' for this overlap check, so it never matches a closed historical window.)
if any same_ctx active row where refines(row, incoming) and no window conflict -> R1b MODIFY
if attribute cardinality == many                          -> R2 COEXIST
if same_ctx is empty (other contexts exist)               -> R3 COEXIST
current = the single active row in same_ctx
   (if there is none, only historical rows exist in this context: skip R4 and R5; apply R6 if the incoming window ends before the earliest known window; otherwise insert it as active with R0 semantics)
if reliability(incoming) < reliability(current) - MARGIN  -> R4 QUARANTINE
later_start = incoming.valid_from is not None and (current.valid_from is None or incoming.valid_from > current.valid_from)
undated_change = incoming.valid_from is None and change_cue
if later_start or undated_change                          -> R5 SUPERSEDE
if incoming.valid_to is not None and incoming.valid_to <= earliest valid_from among same_ctx rows -> R6 HISTORICAL
if incoming has no valid_from and not change_cue and current.valid_from is not None -> R8 NEEDS_REVIEW
otherwise (overlapping or both undated, comparable reliability) -> R7 DISPUTE
```

### 7.5 Effects of each outcome (all inside one DB transaction; every effect writes a `memory_events` row and the decision gets an explanation)

- **R0 INSERT:** insert active, confidence = reliability x extraction_confidence.
- **R1 DUPLICATE:** add a `memory_sources` row. If `origin_id` is new for this lineage: `c = c + (1 - c) x reliability x DUP_BUMP`. If not new: no confidence change. No new fact row.
- **R1b MODIFY:** close the current version (`recorded_to = now`), insert a new version with the same lineage, the refined value, the same valid window, merged provenance. Valid time is not touched.
- **R2/R3 COEXIST:** insert the incoming fact as active (separate lineage).
- **R4 QUARANTINE:** insert as `quarantined`. Conflict row with rule R4 and the margin used. Existing facts untouched. Promotion: a later statement with an independent origin and sufficient reliability that agrees with a quarantined value, or a reviewer's approve action, re-runs the decision for it.
- **R5 SUPERSEDE:** close the current version; insert a version of the same lineage with `valid_to = incoming.valid_from` (NULL if the incoming has no date) and status `historical`; insert the incoming as a new lineage, status `active`, `supersedes_lineage` set. Then run the cascade for the replaced lineage. If the incoming had no date, mark `temporal_certainty = 'unknown'` and do not invent `valid_to`.
- **R6 HISTORICAL:** insert as `historical` with the stated window.
- **R7 DISPUTE:** new versions of the existing fact and the incoming fact, both `disputed`. Conflict row, review item.
- **R8 NEEDS_REVIEW:** existing untouched; incoming stored as `disputed`; conflict row; review item. `valid_from` stays NULL.
- **R9 RETRACT:** find the target lineage (by explicit id, or by matching the most recent statement from the same source about the same entity and attribute). New version of the target with status `rejected` (valid window NOT closed). If the target had `supersedes_lineage`, create a new version of the predecessor with `valid_to = NULL`, status `active`. Store `retracted_by` in the event detail so it is reversible. Run the cascade for the target and restore dependents of the predecessor that were made suspect by its supersession.
- **LOW_EXTRACTION:** store as `disputed` with the extraction confidence, review item of kind `low_extraction`.

### 7.6 Cascade (`engine/cascade.py`)
When a lineage leaves `active` (R5 replaced, R9 rejected), for each dependent lineage in `dependencies` where `required_lineage` is the leaving lineage and the dependent is `active`: insert a version with status `suspect`, `confidence = confidence x SUSPECT_FACTOR`, write an event with the reason, create a review item of kind `suspect`. Recurse to depth `CASCADE_MAX_DEPTH` with a visited set (cycle guard). Suspect means "needs revalidation", not "false".

### 7.7 Review actions (`engine/review.py`)
- Conflict items: `accept_incoming` (apply as R5-style replacement), `keep_existing` (reject incoming, existing stays active), `keep_both` (both remain visible as alternatives, flagged resolved).
- Suspect items: `still_valid` (restore status and confidence), `replace` (accept a new value through the normal decision), `reject`.
- Every action writes `memory_events` with the reviewer string and is reversible by a counter-action.

### 7.8 Recall (`engine/recall.py`)
Parameters: `entity`, `attribute`, `context?`, `as_of_valid?` (default now), `as_known_at?` (default now).
- Primary rows: status in (`active`, `historical`, `suspect`; suspect rows are returned with a `needs_revalidation: true` flag) where `valid_during @> as_of_valid`, and `recorded_from <= as_known_at AND (recorded_to IS NULL OR recorded_to > as_known_at)`.
- Alternatives: `disputed` rows for the same key.
- If several contexts match and `context` is not given: return results grouped by context.
- Each result includes: value, validity window, status, confidence, sources (name, kind, origin, stated_at), the rule and explanation that created or last changed it, and `lost_to` for competing facts that lost.

### 7.9 Explanation object (returned by every decision)
```
{ action, rule_id, summary: "plain English", compared_with: [lineage ids],
  reliabilities: {incoming, existing}, margin_used, affected: [{lineage_id, before, after}],
  cascade: [lineage ids flagged], needs_review: bool }
```

---

## 8. Extraction layer (Should; M3)

Interface: `Extractor.extract(text, stated_at) -> list[Statement-fragment]` (entity, attribute, value, context, valid_from, valid_to, change_cue, retracts_text, depends_on_hints, extraction_confidence).

- **Rule-based extractor (always available):** regex templates for the demo domain: "X is running/uses Y N", "X was upgraded to/migrated to/moved to Y N" (sets `change_cue`), "X has moved to Y" (undated, `change_cue`), "Ignore what I said ... X never ..." (retraction), "X depends on / requires ...". Confidence 0.9 on a template match.
- **LLM extractor:** system prompt demands JSON only, schema validated by Pydantic, temperature 0, at most 2 retries. Rules in the prompt: copy dates only if explicitly stated; resolve relative dates against `stated_at`; if no date, return null; never guess an attribute outside the vocabulary (return `"attribute": null`). Confidence: 0.8 if all required fields valid; 0.5 if the attribute is not in the vocabulary or a date was inferred from a relative expression.
- **Cache:** key = SHA-256 of (provider, model, prompt version, text). Check the cache before any call. `EXTRACTION_MODE` env: `rule`, `cache_then_llm`, `llm`. If the LLM fails or times out (10 s), fall back to the rule extractor and mark `extraction_mode: "rule_fallback"` in the response.
- **Structured ingestion** (a `fact` object in the request) bypasses extraction with confidence 1.0.

---

## 9. API (FastAPI; Swagger at `/docs`)

Auth: header `X-API-Key`. A single sandbox key for tenant `demo` is documented in the README and shown on `/docs`. Keys are stored hashed. Validation errors return `{"error": {"code": "...", "message": "..."}}`.

| Method and path | Purpose |
|---|---|
| POST `/v1/remember` | Body: `text` OR `fact{entity, attribute, value, context?, valid_from?, valid_to?, change_cue?}`, plus `source{name, kind, origin_id?}`, `stated_at?`, `depends_on?[]`. Returns `{extraction{mode, confidence}, decision(explanation object), memory}` |
| POST `/v1/recall` | Body per section 7.8. Returns results, alternatives, groups |
| POST `/v1/ask` | Body `{question}`. Parse into a recall (rule-based templates, LLM optional), run recall, return a short composed answer plus the structured recall payload |
| GET `/v1/timeline` | Query `entity`, `attribute`, `context?`. Full version history |
| GET `/v1/graph` | Nodes (entities, facts) and edges (supersedes, depends_on, conflicts_with) |
| GET `/v1/review` | Open review items with both facts, sources, confidences and "what happens if accepted" |
| POST `/v1/review/{id}/resolve` | Body `{action, reviewer}` per section 7.7 |
| POST `/v1/dependencies` | Body `{dependent, required, kind, condition?}` |
| GET `/v1/benchmark/latest` | Latest `benchmark/results/*.json` for the dashboard |
| POST `/v1/demo/reset` | Reset the `demo` tenant to the seeded snapshot (only for the demo tenant) |
| GET `/health` | `{status, db, extraction_mode}` |

---

## 10. Frontend (`web/`)

Dark theme, a visible status colour legend (active green, historical grey, disputed amber, suspect orange, quarantined purple, rejected red), loading and empty states, no raw JSON in the main flow. Configure the API base URL by env.

1. **Live Demo (route `/`, main screen):** chat on the left; decision panel on the right. A "Scenario" menu with scripted steps loaded from `demo/scenario.json` (clicking Next sends the next statement). Each decision card shows: action badge, rule id, plain-English explanation, facts affected (before/after status), sources with kind and reliability, cascade flags, and a badge for extraction mode (cached / rule / live LLM). A header badge shows "Demo tenant" and a Reset button.
2. **Timeline (`/timeline`):** pick entity and attribute; two sliders: "what was true on" and "what we believed on"; list of versions with status colours; the answer updates as sliders move.
3. **Review queue (`/review`):** each item shows incoming vs existing, sources, fact and extraction confidence, why flagged, what happens for each choice; three buttons; resolved items move to history.
4. **Benchmark (`/benchmark`):** table per category and overall, MemoryMesh vs three baselines vs ablations, case counts beside every figure, commit hash, "written by the author" notice, and the load-test p95.
5. **Graph (`/graph`, stretch):** React Flow; nodes coloured by status; edges for supersedes, depends_on, conflict; click shows sources and rule.

Definition of done for the frontend: the scenario in section 14 runs end to end on the deployed URL with no console errors.

---

## 11. Benchmark and evaluation

### 11.1 Case format
`benchmark/cases_dev.json` is provided (20 cases, C01 to C20). Each case has `setup` (rows seeded directly into the database with explicit status, valid window and recorded timestamps, bypassing the engine), `incoming` (sent through the engine) or `queries`, and `expected` (checks). The runner must support every `expected` key used in the file (`action`, `rule`, `active_value`, `*_status`, `*_valid_to`, `active_count`, `provenance_count_*`, `confidence_*`, `invented_dates`, `review_item_created`, etc.) and report which checks failed.

### 11.2 Known issues already fixed (and why they matter)
A reference implementation of section 7.4 was run against the 17 testable cases (all except the three query-only cases) and now agrees with every `expected.action` and `expected.rule`. Three defects were found and fixed first: C16's source was changed to `official_doc` (with a `user_statement` source the rule order would quarantine it under R4 before R8); every `incoming` object now carries an explicit `change_cue` (C17 needed it to reach R5); and C08's closed version `m1b` now has `status: historical`. This is why expected values and rule order must be reviewed together. **Do not change expected values to make tests pass without asking the human.** The 20 cases were written alongside the rules, so passing them proves consistency, not accuracy; the sealed test set is what measures accuracy.

### 11.3 Growing and sealing the benchmark (human tasks marked [HUMAN])
- Grow `cases_dev.json` to at least 80 cases across the categories, adding noise (paraphrases, aliases, typos, ambiguous statements, missing dates, misleading sources) and cases for R1b (refinement) and quarantine promotion.
- **[HUMAN]** Create `cases_test.json` (about 30 cases, about 30% of the total) before tuning. To reduce circularity, generate the first draft with a separate AI assistant that is given only the problem statement and the category list, not the rules. Review every case by hand. Keep near-duplicate cases together in one split.
- Commit `cases_test.json` and record its SHA-256 in the README. Do not run `make bench-test` until M5. Never tune against it.

### 11.4 Baselines (same interface: `ingest(statement)`, `recall(query)`)
1. **append_only:** store every statement; recall by TF-IDF cosine similarity, return the top match.
2. **latest_wins:** dict keyed by (entity, attribute); newest overwrites; no sources, no time.
3. **simple_rules:** keyed by (entity, attribute, context); replace if reliability >= existing, else ignore; no valid or recorded time, no cascade.

Baselines are scored only on outcome-level checks they can express: correct current value, correct historical answer, wrong-replacement events, provenance returned. Mark unsupported checks as "n/a", never as pass.

### 11.5 Metrics (`benchmark/metrics.py`)
- Contradiction precision and recall (cases where a conflict should be flagged vs flagged).
- Wrong replacement rate: share of cases where a fact that should have stayed active, coexisted, or been disputed or rejected was replaced.
- Historical and "what we believed" retrieval accuracy.
- Provenance completeness: share of answers with at least one source and a rule id.
- Invented date rate: must be 0.
- Cascade precision and recall.
- p95 latency for `/v1/recall` and `/v1/remember` (structured input, no LLM).
- Always output `n` (case count) next to every figure, per category and overall.

### 11.6 Outputs
`make bench-dev` and `make bench-test` write `benchmark/results/{timestamp}_{split}.json` containing: commit hash, config values, per-system and per-category results with `n`, the list of failed cases with the reason, and ablation results. `make loadtest` writes `benchmark/results/loadtest.json` (k6: 50 virtual users, 60 s, recall endpoint; record p50, p95, error rate and the machine description).

### 11.7 Ablations
Run MemoryMesh with `cascade_enabled=false`, `reliability_enabled=false`, `known_at_enabled=false`. Report the drop in the affected metrics.

### 11.8 Error analysis (`docs/error_analysis.md`)
List real failures with the case id, what the engine did, why, and what would fix it. Include at least five if they exist. Do not hide them.

---

## 12. Testing and quality gates

- Unit tests: normalisation, `refines`, each rule's condition at boundaries (margin exactly 0.25, equal dates, missing dates), confidence arithmetic, cascade cycle guard.
- Integration tests: every benchmark case runs through the real engine and Postgres.
- API tests: auth failure, validation errors, reset endpoint only for the demo tenant.
- CI (`.github/workflows/ci.yml`): start Postgres service, `make migrate`, `make lint`, `make test`, `make bench-dev`; fail on any red.
- Security basics: secrets only from environment variables; `.env` in `.gitignore`; no keys in logs; CORS restricted to the frontend origin.

---

## 13. Deployment

Environment variables (`.env.example`): `DATABASE_URL`, `DEMO_API_KEY`, `LLM_PROVIDER`, `LLM_API_KEY`, `EXTRACTION_MODE`, `CORS_ORIGINS`, `VITE_API_BASE_URL`.

Steps:
1. Provision Postgres with `btree_gist` and `pgcrypto`; run `make migrate` and `make seed` against it.
2. Deploy the backend from the Dockerfile; set env vars; verify `/health` and `/docs`.
3. Deploy the frontend to Vercel; set `VITE_API_BASE_URL`.
4. Pre-warm before any demo or recording (free tiers sleep). Keep a local `docker compose up` fallback.
5. Seed snapshot: `POST /v1/demo/reset` must restore the scripted-scenario starting state in under 3 seconds.

**Do this in M0**: deploy a hello-world API plus frontend so hosting problems appear on Day 1, not Day 6.

---

## 14. Demo scenario (`demo/scenario.json`) and data

Domain: infrastructure knowledge for a DevOps agent. Steps (each is a statement with source, kind, stated_at):
1. "Server A runs Python 3.10." (ops_wiki, official_doc, 2024-01-05)
2. "Library legacy-sdk on Server A requires Python 3.10 or lower." (ops_wiki, official_doc) with a dependency on step 1.
3. "Server A was upgraded to Python 3.12 on 1 March 2026." (change_log, official_doc) -> supersede, cascade flags legacy-sdk as suspect.
4. "An older runbook says Server A still uses Python 3.10." (source old_runbook, kind unverified_external, undated, no change cue) -> R4 QUARANTINE: the engine keeps 3.12 and explains why (0.30 is more than 0.25 below 0.90). Do not use an official source here: a dated official source would match the old historical window and become a DUPLICATE instead.
5. Question: "What Python did Server A use in June 2025, and what does it use now?" -> two answers with provenance.
6. Timeline: "What did we believe on 10 January 2026 about Server B's OS?" The Server B rows from case C08 (with their explicit `recorded_from` and `recorded_to` values) must be inserted by `db/seed.sql` or the reset endpoint directly, not through the engine, because the engine always stamps recorded time as now.
7. Two official sources disagree about Server B's OS -> dispute -> review queue -> reviewer resolves.
8. Reviewer marks legacy-sdk "still valid" (it supports 3.12) -> restored.

The scripted scenario must run with `EXTRACTION_MODE=rule` and cached outputs without network access.

---

## 15. Milestones with acceptance criteria

**M0: Bootstrap and early deploy (Nov 30 evening to Dec 1 morning)**
- Repo layout, Makefile, docker-compose, `.env.example`, CI skeleton.
- Apply and fix `schema.sql`, apply the amendments, write the three schema tests (section 6).
- Hello-world API and frontend deployed; `/health` returns OK on the public URL.
- Done when: `make up && make migrate && make test` is green locally and in CI; public `/health` responds.

**M1: Vertical slice, structured ingestion (Dec 1)**
- Entities, sources, config, normalisation. Implement R0, R1, R1b, R2, R3, R4, R5 for structured input; basic recall (current value only).
- Runner for benchmark cases that need only these rules.
- Done when: cases C01 to C05, C10, C11 to C15 pass in CI; recall returns the right value for those.
- **[HUMAN] checkpoint:** review the engine code and explain-notes; confirm you can explain the decision order.

**M2: Full engine (Dec 2)**
- R6, R7, R8, R9, LOW_EXTRACTION, cascade, review actions, dependencies endpoint, bitemporal recall, explanation objects, audit events.
- Three baselines and the metrics module; `make bench-dev` outputs results JSON.
- Done when: all 20 cases pass or each failure is explained in `STATUS.md`; baseline numbers exist; ablation flags work.
- **[HUMAN] checkpoint (go/no-go):** if the engine is not passing the 20 cases, cut M3's free-text extraction and use structured input plus the scripted rule-based extractor.

**M3: API completeness, extraction, benchmark growth (Dec 3)**
- Provenance in every response, `/v1/ask`, rule-based extractor, LLM extractor with cache and fallback, sandbox key, reset endpoint, `/docs` examples, seed script, `demo/scenario.json`.
- Grow `cases_dev.json` to 80+. **[HUMAN]** creates and commits `cases_test.json`.
- Done when: the scenario in section 14 runs through the API with `EXTRACTION_MODE=rule`; with `cache_then_llm` it also runs and writes to the cache.

**M4: Frontend (Dec 4)**
- Live Demo, Timeline, Review queue, Benchmark pages; Graph only if time remains.
- Done when: the full scenario runs on the deployed URL, including a reviewer resolution, with no console errors.
- **[HUMAN] checkpoint:** try the demo as a stranger would. List what confuses you.

**M5: Evidence and hardening (Dec 5)**
- Run `make bench-test` once on the sealed split. Run ablations and `make loadtest`.
- Write `docs/error_analysis.md`, `docs/architecture.md` (include the Mermaid diagram), `docs/api.md`, `docs/disclosure.md`, README.
- Rehearse the demo twice. **Feature freeze at the end of the day.**
- **[HUMAN] checkpoint:** read every number in the README and confirm it matches `results/*.json`.

**M6: Ship (Dec 6)**
- Final deploy, pre-warm, record the video from a local run (two takes), fill in the submission form by early afternoon, open every link in an incognito window and on a phone, submit, back up the repo, video and database dump.

---

## 16. README outline (agent writes, human verifies)
1. One-paragraph summary and a screenshot or GIF.
2. Quick start: `docker compose up`, and the live demo link with the sandbox key.
3. How it works: the decision order table and the two-time model.
4. Architecture diagram (Mermaid).
5. API examples (curl for remember, recall, ask).
6. Benchmark: method, split sealing (file hash), results table with `n`, baselines, ablations, load test, limitations and failure analysis link.
7. Honest notes: benchmark is self-written; reliability weights are configurable defaults, not measurements; extraction modes; known limits.
8. Disclosure: libraries, models, APIs, AI coding tools used.

Architecture diagram (starting point for `docs/architecture.md`):

```mermaid
flowchart LR
  A[Agent / UI] -->|X-API-Key| B[FastAPI]
  B --> C[Extractor: rules / cache / LLM]
  C --> D[Normalise + resolve entity]
  D --> E[Decision engine R0..R9]
  E --> F[(PostgreSQL: facts, sources, events, dependencies, review)]
  E --> G[Cascade]
  G --> F
  F --> H[Recall: valid-time and known-at]
  H --> B
  F --> I[React dashboard]
```

## 17. Submission checklist
- Participant name, Registration ID, track (AI), project title, problem statement (SNH-AI-03 MemoryMesh), solution overview, key features, tech stack, architecture or workflow, GitHub link (accessible to evaluators), live demo link, demo video, documentation, AI/model/dataset details.
- Check the submission platform on 1 Dec for the exact fields and deadline time.
- Use the video script in the plan doc: problem, learn, supersede plus cascade, stale document, two-time query, conflict resolution, benchmark with counts, API call and link.

## 18. Cut list and non-negotiables
Cut in this order if behind: MCP wrapper, SDK, graph view, embeddings, animations, second domain, extra ablations, review-queue polish, `/v1/ask` LLM mode.
Never cut: engine and its tests, sealed benchmark with baselines, deployed demo, demo video, submission checklist.

## 19. Things the agent must not do
- Do not add rate limiting, user accounts, billing or extra services.
- Do not use a vector database, graph database or heavy ML dependency.
- Do not change benchmark expected values or the rule order without asking.
- Do not report or hard-code benchmark numbers; always read them from result files.
- Do not leave secrets in the repository or logs.
- Do not claim live LLM behaviour when the response came from the cache or the rule fallback.
- Do not continue past a failing milestone gate.
