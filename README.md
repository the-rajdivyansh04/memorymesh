# MemoryMesh

Temporal memory and conflict resolution for AI agents. An agent submits a fact; deterministic rules decide whether it is a duplicate, a refinement, a replacement, a contradiction, or a rejection. Recall answers both "what was true then" and "what did we believe then".

This repository is for SpectoV National Hackathon 2026, AI track, problem SNH-AI-03. The benchmark in `benchmark/cases_dev.json` was written by the author. No benchmark numbers are published yet because `make bench-dev` has not produced a results file.

## Run locally

Requirements: Docker with Compose, Python 3.11, GNU make, Node.js 22.

```bash
docker compose up -d db
cp .env.example .env
make migrate
make seed
make dev
```

- API: http://localhost:8000/health
- Web: http://localhost:5173
- Docs: http://localhost:8000/docs
- Public sandbox key: `mm_demo_public_sandbox_key` (tenant `demo`)

Live demo URL: not deployed yet.

## Layout

The decision order and two-time model are specified in `BUILD_SPEC.md`. The engine is not implemented in the current milestone.
