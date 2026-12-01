"""Schema invariants from BUILD_SPEC section 6. Constraints are not weakened."""

from datetime import UTC, datetime
from pathlib import Path
from uuid import uuid4

import psycopg
import pytest
from app.config import settings
from psycopg import sql
from psycopg.pq import ExecStatus

REPO_SCHEMA = Path(__file__).resolve().parents[3] / "db" / "schema.sql"


def _admin_url(url: str) -> tuple[str, str]:
    base, dbname = url.rsplit("/", 1)
    return f"{base}/postgres", dbname.split("?", 1)[0]


def _exec_script(connection: psycopg.Connection, script: str) -> None:
    result = connection.pgconn.exec_(script.encode("utf-8"))
    if result is None or result.status not in (ExecStatus.COMMAND_OK, ExecStatus.TUPLES_OK):
        detail = connection.pgconn.error_message.decode("utf-8", "replace")
        raise RuntimeError(detail.strip() or "schema script failed")


@pytest.fixture(scope="module")
def conn():
    url = settings.database_url
    if url.rsplit("?", 1)[0].rstrip("/").endswith("/memorymesh"):
        url = url[: url.rfind("/")] + "/memorymesh_test"
    admin_url, dbname = _admin_url(url)
    with psycopg.connect(admin_url, autocommit=True) as admin:
        with admin.cursor() as cur:
            cur.execute("SELECT 1 FROM pg_database WHERE datname = %s", (dbname,))
            if cur.fetchone() is None:
                cur.execute(sql.SQL("CREATE DATABASE {}").format(sql.Identifier(dbname)))
    connection = psycopg.connect(url)
    with connection.cursor() as cur:
        cur.execute("DROP SCHEMA public CASCADE")
        cur.execute("CREATE SCHEMA public")
    connection.commit()
    _exec_script(connection, REPO_SCHEMA.read_text(encoding="utf-8"))
    yield connection
    connection.close()


@pytest.fixture
def db(conn):
    conn.execute("BEGIN")
    tenant_id = uuid4()
    entity_id = uuid4()
    try:
        with conn.cursor() as cur:
            cur.execute(
                "INSERT INTO tenants (id, name) VALUES (%s, %s)",
                (tenant_id, "schema-test"),
            )
            cur.execute(
                "INSERT INTO entities (id, tenant_id, name) VALUES (%s, %s, %s)",
                (entity_id, tenant_id, "Server A"),
            )
        yield conn, tenant_id, entity_id
    finally:
        conn.execute("ROLLBACK")


def _insert_fact(cur, tenant_id, entity_id, **overrides) -> None:
    row = {
        "id": uuid4(),
        "lineage_id": uuid4(),
        "tenant_id": tenant_id,
        "entity_id": entity_id,
        "attribute": "python_version",
        "value_text": "3.10",
        "value_norm": "3.10",
        "context": "prod",
        "exclusive": True,
        "valid_from": datetime(2024, 1, 1, tzinfo=UTC),
        "valid_to": None,
        "temporal_certainty": "exact",
        "recorded_to": None,
        "status": "active",
        "confidence": 0.9,
        "extraction_confidence": 1.0,
    }
    row.update(overrides)
    columns = list(row)
    cur.execute(
        sql.SQL("INSERT INTO memories ({}) VALUES ({})").format(
            sql.SQL(", ").join(sql.Identifier(column) for column in columns),
            sql.SQL(", ").join(sql.Placeholder() for _ in columns),
        ),
        [row[column] for column in columns],
    )


def test_overlapping_active_facts_are_rejected(db) -> None:
    conn, tenant_id, entity_id = db
    with conn.cursor() as cur:
        _insert_fact(cur, tenant_id, entity_id)
        with pytest.raises(psycopg.errors.ExclusionViolation):
            with conn.transaction():
                _insert_fact(cur, tenant_id, entity_id, value_text="3.12", value_norm="3.12")


def test_disputed_fact_can_overlap_an_active_fact(db) -> None:
    conn, tenant_id, entity_id = db
    with conn.cursor() as cur:
        _insert_fact(cur, tenant_id, entity_id)
        _insert_fact(
            cur,
            tenant_id,
            entity_id,
            value_text="3.12",
            value_norm="3.12",
            status="disputed",
        )


def test_closed_version_plus_new_version_do_not_conflict(db) -> None:
    conn, tenant_id, entity_id = db
    lineage_id = uuid4()
    with conn.cursor() as cur:
        _insert_fact(cur, tenant_id, entity_id, lineage_id=lineage_id)
        cur.execute(
            "UPDATE memories SET recorded_to = %s WHERE lineage_id = %s",
            (datetime.now(UTC), lineage_id),
        )
        _insert_fact(
            cur,
            tenant_id,
            entity_id,
            lineage_id=lineage_id,
            value_text="3.12",
            value_norm="3.12",
        )
