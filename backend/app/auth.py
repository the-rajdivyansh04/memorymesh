import hashlib


def hash_api_key(raw_key: str) -> str:
    """SHA-256 hex digest. This is the only form stored in api_keys.key_hash."""
    return hashlib.sha256(raw_key.encode("utf-8")).hexdigest()
