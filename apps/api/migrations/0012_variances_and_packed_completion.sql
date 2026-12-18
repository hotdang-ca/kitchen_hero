CREATE TABLE IF NOT EXISTS variances (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  catering_order_id UUID NOT NULL
    REFERENCES catering_orders(id) ON DELETE CASCADE,
  pack_item_id UUID NOT NULL
    REFERENCES pack_items(id) ON DELETE CASCADE,
  variance_type TEXT NOT NULL
    CHECK (variance_type IN ('shorted', 'substituted', 'waived')),
  reason TEXT NOT NULL CHECK (LENGTH(BTRIM(reason)) > 0),
  substitution_note TEXT,
  staff_member_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  station_id UUID REFERENCES stations(id) ON DELETE SET NULL,
  status TEXT NOT NULL DEFAULT 'open'
    CHECK (status IN ('open', 'acknowledged', 'resolved')),
  resolved_by_staff_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  resolved_at TIMESTAMPTZ,
  resolution_note TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_variances_order_created
  ON variances (catering_order_id, created_at ASC, id ASC);

CREATE INDEX IF NOT EXISTS idx_variances_pack_item_status
  ON variances (pack_item_id, status);

ALTER TABLE catering_orders
  ADD COLUMN IF NOT EXISTS packed_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS packed_by_staff_id UUID
    REFERENCES staff_members(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS packed_station_id UUID
    REFERENCES stations(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS packed_container_count INTEGER
    CHECK (packed_container_count IS NULL OR packed_container_count >= 1),
  ADD COLUMN IF NOT EXISTS packed_hot_containers INTEGER
    CHECK (packed_hot_containers IS NULL OR packed_hot_containers >= 0),
  ADD COLUMN IF NOT EXISTS packed_cold_containers INTEGER
    CHECK (packed_cold_containers IS NULL OR packed_cold_containers >= 0),
  ADD COLUMN IF NOT EXISTS packed_dry_containers INTEGER
    CHECK (packed_dry_containers IS NULL OR packed_dry_containers >= 0);
