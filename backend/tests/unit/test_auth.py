from pathlib import Path

from app.auth import hash_api_key

SANDBOX_KEY = "mm_demo_public_sandbox_key"
REPO_ROOT = Path(__file__).resolve().parents[3]


def test_sandbox_key_hash_is_what_seed_sql_stores() -> None:
    seed = (REPO_ROOT / "db" / "seed.sql").read_text(encoding="utf-8")
    digest = hash_api_key(SANDBOX_KEY)
    assert digest in seed
    assert SANDBOX_KEY not in seed
