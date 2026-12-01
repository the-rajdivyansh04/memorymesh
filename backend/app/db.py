import psycopg

from app.config import settings


def database_ok() -> bool:
    """Return whether Postgres accepts a trivial query. Do not log the URL."""
    try:
        with psycopg.connect(settings.database_url, connect_timeout=3) as conn:
            with conn.cursor() as cur:
                cur.execute("SELECT 1")
                cur.fetchone()
        return True
    except Exception:
        return False
