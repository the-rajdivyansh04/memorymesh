-- Demo tenant, attribute vocabulary, sources, and the hashed public sandbox key.
-- key_hash is the SHA-256 hex digest of the demo key's UTF-8 bytes.
-- The raw key lives in .env.example and the README, not here. Re-running this file is safe.

INSERT INTO tenants (id, name)
SELECT '11111111-1111-4111-8111-111111111111', 'demo'
WHERE NOT EXISTS (SELECT 1 FROM tenants WHERE name = 'demo');

INSERT INTO api_keys (tenant_id, key_hash, label)
SELECT t.id,
       '59a8bd27ca55b3e7a79c907969e683d562153115cd871f5a98648ace8ede8a9b',
       'sandbox'
FROM tenants t
WHERE t.name = 'demo'
  AND NOT EXISTS (
    SELECT 1 FROM api_keys
    WHERE key_hash = '59a8bd27ca55b3e7a79c907969e683d562153115cd871f5a98648ace8ede8a9b'
  );

INSERT INTO attribute_defs (tenant_id, attribute, cardinality)
SELECT t.id, v.attribute, v.cardinality
FROM tenants t
CROSS JOIN (VALUES
  ('python_version', 'one'),
  ('primary_db', 'one'),
  ('database', 'one'),
  ('os_version', 'one'),
  ('region', 'one'),
  ('role', 'one'),
  ('team', 'one'),
  ('support_hours', 'one'),
  ('languages_used', 'many'),
  ('runs_library', 'many')
) AS v(attribute, cardinality)
WHERE t.name = 'demo'
ON CONFLICT (tenant_id, attribute) DO NOTHING;

-- Reliability matches engine/config.py defaults for each kind.
INSERT INTO sources (tenant_id, name, kind, reliability)
SELECT t.id, v.name, v.kind::source_kind, v.reliability
FROM tenants t
CROSS JOIN (VALUES
  ('ops_wiki', 'official_doc', 0.90),
  ('change_log', 'official_doc', 0.90),
  ('old_runbook', 'unverified_external', 0.30),
  ('inventory_db', 'verified_db', 0.95),
  ('arch_doc', 'official_doc', 0.90)
) AS v(name, kind, reliability)
WHERE t.name = 'demo'
ON CONFLICT (tenant_id, name) DO NOTHING;
