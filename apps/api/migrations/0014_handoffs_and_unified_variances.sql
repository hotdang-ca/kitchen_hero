CREATE TABLE IF NOT EXISTS handoffs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  catering_order_id UUID NOT NULL
    REFERENCES catering_orders(id) ON DELETE CASCADE,
  trip_id UUID,
  handoff_type TEXT NOT NULL
    CHECK (handoff_type IN ('driver_load', 'client_pickup')),
  expected_container_count INTEGER NOT NULL
    CHECK (expected_container_count >= 1),
  actual_container_count INTEGER NOT NULL
    CHECK (actual_container_count >= 1),
  recipient_name TEXT,
  note TEXT,
  staff_member_id UUID NOT NULL REFERENCES staff_members(id),
  station_id UUID REFERENCES stations(id) ON DELETE SET NULL,
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_handoffs_order_occurred
  ON handoffs (catering_order_id, occurred_at ASC, id ASC);

CREATE INDEX IF NOT EXISTS idx_handoffs_trip
  ON handoffs (trip_id)
  WHERE trip_id IS NOT NULL;

ALTER TABLE variances
  ALTER COLUMN pack_item_id DROP NOT NULL;

ALTER TABLE variances
  ADD COLUMN IF NOT EXISTS handoff_id UUID
    REFERENCES handoffs(id) ON DELETE CASCADE;

ALTER TABLE variances
  ADD CONSTRAINT chk_variances_scope_xor
  CHECK ((pack_item_id IS NOT NULL) <> (handoff_id IS NOT NULL));

CREATE INDEX IF NOT EXISTS idx_variances_handoff_status
  ON variances (handoff_id, status)
  WHERE handoff_id IS NOT NULL;
