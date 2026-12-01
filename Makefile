.PHONY: up down migrate seed test bench-dev bench-test loadtest lint dev dev-api dev-web

ifeq ($(OS),Windows_NT)
  PYTHON := $(if $(wildcard .venv/Scripts/python.exe),.venv/Scripts/python.exe,python)
else
  PYTHON := $(if $(wildcard .venv/bin/python),.venv/bin/python,python)
endif

export DATABASE_URL ?= postgresql://memorymesh:memorymesh@localhost:5432/memorymesh

up:
	docker compose up -d --build

down:
	docker compose down

migrate:
	$(PYTHON) scripts/apply_sql.py db/schema.sql

seed:
	$(PYTHON) scripts/apply_sql.py db/seed.sql

test:
	$(PYTHON) -m pytest -c pytest.ini backend/tests

lint:
	$(PYTHON) -m ruff check backend/app backend/tests scripts/apply_sql.py

bench-dev:
	python -c "import sys; print('bench-dev is deferred until the decision engine exists (M1)'); sys.exit(1)"

bench-test:
	python -c "import sys; print('bench-test is sealed until M5'); sys.exit(1)"

loadtest:
	python -c "import sys; print('loadtest is deferred until M5'); sys.exit(1)"

dev: 
	docker compose up -d db
	$(MAKE) -j2 dev-api dev-web

dev-api:
	$(PYTHON) -m uvicorn app.main:app --reload --app-dir backend --port 8000

dev-web:
	cd web && npm run dev
