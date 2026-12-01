from app.db import database_ok
from app.main import app
from fastapi.testclient import TestClient


def test_health_reports_database_and_extraction_mode(monkeypatch) -> None:
    monkeypatch.setattr("app.main.database_ok", lambda: True)
    monkeypatch.setattr("app.main.settings.extraction_mode", "rule")
    response = TestClient(app).get("/health")
    assert response.status_code == 200
    assert response.json() == {
        "status": "ok",
        "db": "ok",
        "extraction_mode": "rule",
    }


def test_health_degrades_when_database_is_down(monkeypatch) -> None:
    monkeypatch.setattr("app.main.database_ok", lambda: False)
    response = TestClient(app).get("/health")
    assert response.status_code == 503
    body = response.json()
    assert body["status"] == "degraded"
    assert body["db"] == "down"
    assert body["extraction_mode"]


def test_database_ok_matches_a_live_connection() -> None:
    """Fails closed when Postgres is not running. This is the M0 deploy check locally."""
    assert database_ok() is True
