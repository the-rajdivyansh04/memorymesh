-- =====================================================================
-- MemoryMesh schema (PostgreSQL 14+)
-- Two time dimensions:
--   VALID time        valid_from / valid_to      = when the fact was true in the world
--   TRANSACTION time  recorded_from / recorded_to = when the system believed it
-- Rows are never edited in place. A change closes the old row (recorded_to)
-- and inserts a new version with the same lineage_id. This is what lets you
-- answer "what was true on Jan 10?" differently from "what did we believe on Jan 10?".
-- =====================================================================

CREATE EXTENSION IF NOT EXISTS btree_gist;
CREATE EXTENSION IF NOT EXISTS pgcrypto;   -- gen_random_uuid()

CREATE TYPE memory_status AS ENUM (
  'active',       -- currently valid, trusted
  'historical',   -- was valid, window now closed (superseded in the world)
  'disputed',     -- conflicts with another fact; needs review
  'suspect',      -- depends on a fact that changed; needs re-verification
  'quarantined',  -- low-reliability claim stored but not allowed to change active facts
  'rejected'      -- retracted or never true (valid time is NOT closed, it simply was wrong)
);

CREATE TYPE temporal_certainty AS ENUM ('exact', 'approx', 'unknown');
CREATE TYPE source_kind AS ENUM ('verified_db', 'official_doc', 'user_statement', 'unverified_external', 'llm_inferred');

-- ---------- tenants / auth ----------
CREATE TABLE tenants (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name        text NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE api_keys (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id   uuid NOT NULL REFERENCES tenants(id),
  key_hash    text NOT NULL UNIQUE,          -- store a hash, never the raw key
  label       text,
  revoked_at  timestamptz,
  created_at  timestamptz NOT NULL DEFAULT now()
);

-- ---------- sources and reliability ----------
CREATE TABLE sources (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id     uuid NOT NULL REFERENCES tenants(id),
  name          text NOT NULL,
  kind          source_kind NOT NULL,
  -- defaults: verified_db .95, official_doc .90, user_statement .60,
  --           llm_inferred .40, unverified_external .30
  reliability   real NOT NULL CHECK (reliability BETWEEN 0 AND 1),
  UNIQUE (tenant_id, name)
);

-- ---------- entities and attribute rules ----------
CREATE TABLE entities (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id  uuid NOT NULL REFERENCES tenants(id),
  name       text NOT NULL,
  type       text,
  aliases    text[] NOT NULL DEFAULT '{}',
  UNIQUE (tenant_id, name)
);

-- cardinality decides coexist vs supersede:
--   'one'  = only one value can be true at a time (python_version, primary_db)
--   'many' = several can be true together (languages_used)
CREATE TABLE attribute_defs (
  tenant_id    uuid NOT NULL REFERENCES tenants(id),
  attribute    text NOT NULL,
  cardinality  text NOT NULL CHECK (cardinality IN ('one', 'many')),
  PRIMARY KEY (tenant_id, attribute)
);

-- ---------- the facts ----------
CREATE TABLE memories (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  lineage_id          uuid NOT NULL,                 -- stable id of the logical fact across versions
  tenant_id           uuid NOT NULL REFERENCES tenants(id),
  entity_id           uuid NOT NULL REFERENCES entities(id),
  attribute           text NOT NULL,
  value_text          text NOT NULL,                 -- as stated
  value_norm          text NOT NULL,                 -- normalised, used for duplicate detection
  context             text NOT NULL DEFAULT 'default',   -- e.g. prod / dev / enterprise-plan
  exclusive           boolean NOT NULL,              -- copied from attribute_defs.cardinality = 'one'

  valid_from          timestamptz,                   -- NULL + certainty 'unknown' means "do not invent a date"
  valid_to            timestamptz,
  temporal_certainty  temporal_certainty NOT NULL DEFAULT 'exact',
  valid_during        tstzrange GENERATED ALWAYS AS (tstzrange(valid_from, valid_to, '[)')) STORED,

  recorded_from       timestamptz NOT NULL DEFAULT now(),
  recorded_to         timestamptz,                   -- NULL = currently believed version

  status              memory_status NOT NULL DEFAULT 'active',
  confidence          real NOT NULL CHECK (confidence BETWEEN 0 AND 1),
  extraction_confidence real NOT NULL DEFAULT 1.0 CHECK (extraction_confidence BETWEEN 0 AND 1),
  new_attribute       boolean NOT NULL DEFAULT false,
  supersedes_lineage  uuid,                          -- which fact this one replaced
  raw_text            text,                          -- original sentence, for explanations
  CHECK (valid_to IS NULL OR valid_from IS NULL OR valid_to > valid_from)
);

-- Core invariant: for single-valued attributes, no two currently-believed trusted
-- facts may overlap in valid time within the same entity + attribute + context.
ALTER TABLE memories ADD CONSTRAINT no_overlapping_exclusive_facts
  EXCLUDE USING gist (
    tenant_id  WITH =,
    entity_id  WITH =,
    attribute  WITH =,
    context    WITH =,
    valid_during WITH &&
  ) WHERE (
    exclusive
    AND recorded_to IS NULL
    AND status IN ('active', 'historical')
    AND temporal_certainty <> 'unknown'
  );

CREATE INDEX memories_lookup  ON memories (tenant_id, entity_id, attribute) WHERE recorded_to IS NULL;
CREATE INDEX memories_lineage ON memories (lineage_id);

-- ---------- provenance (many sources can back one fact) ----------
CREATE TABLE memory_sources (
  lineage_id  uuid NOT NULL,
  source_id   uuid NOT NULL REFERENCES sources(id),
  stated_at   timestamptz NOT NULL DEFAULT now(),
  origin_id   text NOT NULL,        -- original source this claim traces back to (defaults to the source name); confirmations only count if origin differs
  snippet     text,
  PRIMARY KEY (lineage_id, source_id, stated_at)
);

-- ---------- dependency relationships ----------
-- "dependent_lineage only holds while required_lineage holds"
CREATE TABLE dependencies (
  dependent_lineage  uuid NOT NULL,
  required_lineage   uuid NOT NULL,
  kind               text NOT NULL DEFAULT 'requires' CHECK (kind IN ('requires', 'derived_from')),
  condition          text,

  PRIMARY KEY (dependent_lineage, required_lineage)
);
CREATE INDEX dependencies_required ON dependencies (required_lineage);

-- ---------- conflicts and review ----------
CREATE TABLE conflicts (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id        uuid NOT NULL REFERENCES tenants(id),
  incoming_lineage uuid NOT NULL,
  existing_lineage uuid NOT NULL,
  resolution       text NOT NULL CHECK (resolution IN
                     ('INSERT','DUPLICATE','MODIFY','COEXIST','QUARANTINE','SUPERSEDE','INSERT_HISTORICAL','DISPUTE','NEEDS_REVIEW','RETRACT','LOW_EXTRACTION')),
  rule_id          text NOT NULL,       -- which policy rule fired (R0, R1, R1b, R2..R9), shown in the UI
  explanation      text NOT NULL,
  needs_review     boolean NOT NULL DEFAULT false,
  resolved_by      text,
  resolved_at      timestamptz,
  created_at       timestamptz NOT NULL DEFAULT now()
);

-- ---------- review queue (conflicts, suspect facts, low-confidence extractions) ----------
CREATE TABLE review_items (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tenant_id    uuid NOT NULL REFERENCES tenants(id),
  lineage_id   uuid NOT NULL,
  kind         text NOT NULL CHECK (kind IN ('conflict', 'suspect', 'low_extraction')),
  conflict_id  uuid REFERENCES conflicts(id),
  status       text NOT NULL DEFAULT 'open' CHECK (status IN ('open', 'resolved')),
  resolution   text,
  resolved_by  text,
  resolved_at  timestamptz,
  created_at   timestamptz NOT NULL DEFAULT now()
);

-- ---------- LLM response cache ----------
CREATE TABLE llm_cache (
  input_hash  text PRIMARY KEY,
  response    jsonb NOT NULL,
  created_at  timestamptz NOT NULL DEFAULT now()
);

-- ---------- append-only audit log ----------
CREATE TABLE memory_events (
  id          bigserial PRIMARY KEY,
  tenant_id   uuid NOT NULL REFERENCES tenants(id),
  lineage_id  uuid NOT NULL,
  action      text NOT NULL,            -- insert / supersede / flag_suspect / reject / restore / confidence_change
  rule_id     text,
  detail      jsonb NOT NULL DEFAULT '{}',
  at          timestamptz NOT NULL DEFAULT now()
);

-- =====================================================================
-- CONFLICT POLICY (decision order, first match wins)
--   R1 DUPLICATE          same entity+attribute+context and same value_norm
--                         -> add provenance, small confidence bump (scaled by source reliability). No new row.
--   R0 INSERT             no existing facts for entity+attribute -> insert active.
--   R1b MODIFY            incoming is a refinement of the existing value (3.12 -> 3.12.1) -> new version, valid time unchanged.
--   R2 COEXIST (many)     attribute cardinality = 'many' and value differs -> keep both.
--   R3 COEXIST (context)  cardinality = 'one', value differs, context differs -> keep both.
--   R4 QUARANTINE         incoming reliability < existing reliability - 0.25 -> store as 'quarantined';
--                         never changes active facts.
--   R5 SUPERSEDE          same context, value differs, and (incoming valid_from is later than existing
--                         valid_from OR incoming has an explicit change cue like "migrated to") and
--                         reliability gap is within 0.25 -> close old window, insert new, then CASCADE.
--   R6 INSERT_HISTORICAL  incoming window lies entirely before the earliest known window -> insert as
--                         'historical'; active facts untouched.
--   R7 DISPUTE            same window, comparable reliability, values differ -> both 'disputed',
--                         review queue.
--   R8 NEEDS_REVIEW       no date AND no change cue AND value differs -> keep existing active, store the
--                         incoming as 'disputed'. Never invent valid_from.
--   R9 RETRACT            explicit correction of a prior statement -> status 'rejected' (valid time NOT
--                         closed), restore the fact it had superseded, cascade.
--   CASCADE               when a fact leaves 'active' (superseded/rejected), every dependent lineage ->
--                         'suspect', confidence *= 0.5, event logged, review item created. Recursive, depth-limited.
-- =====================================================================

-- Example queries --------------------------------------------------------
-- What WAS true on :valid_at, as we know it NOW:
--   SELECT * FROM memories
--   WHERE entity_id = :e AND attribute = :a AND recorded_to IS NULL
--     AND status IN ('active','historical') AND valid_during @> :valid_at::timestamptz;
--
-- What did we BELIEVE on :known_at about :valid_at:
--   SELECT * FROM memories
--   WHERE entity_id = :e AND attribute = :a
--     AND recorded_from <= :known_at AND (recorded_to IS NULL OR recorded_to > :known_at)
--     AND status IN ('active','historical') AND valid_during @> :valid_at::timestamptz;
