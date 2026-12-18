ALTER TABLE pack_items
  ADD COLUMN IF NOT EXISTS previous_quantity DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS delta_quantity DOUBLE PRECISION,
  ADD COLUMN IF NOT EXISTS previous_summary TEXT,
  ADD COLUMN IF NOT EXISTS is_mid_flight_addition BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS removed_acknowledged BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS removed_acknowledged_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS removed_acknowledged_by_staff_id UUID
    REFERENCES staff_members(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS removed_acknowledged_by_station_id UUID
    REFERENCES stations(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by_staff_id UUID
    REFERENCES staff_members(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS updated_by_station_id UUID
    REFERENCES stations(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS created_by_staff_id UUID
    REFERENCES staff_members(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS created_by_station_id UUID
    REFERENCES stations(id) ON DELETE SET NULL;
