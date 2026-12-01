"""Apply one SQL script with libpq so CREATE TYPE and functions can share a file."""

import sys
from pathlib import Path

import psycopg
from psycopg.pq import ExecStatus

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "backend"))

from app.config import settings  # noqa: E402


def main() -> None:
    if len(sys.argv) != 2:
        raise SystemExit("usage: python scripts/apply_sql.py <file.sql>")
    script = Path(sys.argv[1]).read_text(encoding="utf-8")
    with psycopg.connect(settings.database_url) as conn:
        result = conn.pgconn.exec_(script.encode("utf-8"))
        if result is None or result.status not in (ExecStatus.COMMAND_OK, ExecStatus.TUPLES_OK):
            detail = conn.pgconn.error_message.decode("utf-8", "replace").strip()
            raise SystemExit(detail or "SQL script failed")
    print(f"applied {sys.argv[1]}")


if __name__ == "__main__":
    main()
