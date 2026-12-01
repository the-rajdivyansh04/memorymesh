# STATUS

Updated: 2026-12-01. Milestone: M0 (local & CI ready; public deploy awaiting hosting target).

## Passes

- Repo layout, Makefile, docker-compose, `.env.example`, and `.github/workflows/ci.yml` are in place and initialized in git (`main`).
- `db/schema.sql` (unmodified) and `db/seed.sql` applied cleanly to local PostgreSQL 16.16 (`btree_gist` + `pgcrypto`).
- `ruff check backend/app backend/tests scripts/apply_sql.py`: all checks passed.
- `pytest -c pytest.ini backend/tests`: 7/7 passed (`test_auth.py`: 1, `test_health.py`: 3 including live DB check, `test_schema.py`: 3 schema invariants).
- `web/` Vite + TypeScript build (`npm run build`): passed.

## Fails / Pending in M0

- Public deployment (`/health` API + Vercel frontend) is not yet live; waiting on hosting target/account confirmation (Render/Railway/Fly.io + Vercel).

## Deferred

- Decision engine, benchmark runner, baselines, extraction, and section 14 demo (M1–M3). `bench-dev`, `bench-test`, and `loadtest` stay stubs until M1/M5.
- Full dashboard UI (M4).
