CREATE TABLE IF NOT EXISTS stations (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL,
  default_view TEXT NOT NULL CHECK (default_view IN ('kitchen', 'packaging')),
  idle_timeout_seconds INTEGER NOT NULL DEFAULT 60
    CHECK (idle_timeout_seconds > 0),
  pairing_code_hash TEXT,
  pairing_code_expires_at TIMESTAMPTZ,
  device_token_hash TEXT,
  paired_at TIMESTAMPTZ,
  revoked_at TIMESTAMPTZ,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE UNIQUE INDEX IF NOT EXISTS stations_pairing_code_hash_unique_idx
  ON stations (pairing_code_hash)
  WHERE pairing_code_hash IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS stations_device_token_hash_unique_idx
  ON stations (device_token_hash)
  WHERE device_token_hash IS NOT NULL;
