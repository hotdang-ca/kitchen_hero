ALTER TABLE catering_orders
  ADD COLUMN IF NOT EXISTS cold_ready_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS cold_ready_by_staff_id UUID
    REFERENCES staff_members(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS cold_ready_by_station_id UUID
    REFERENCES stations(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS cold_eta_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS cold_delay_reason TEXT,
  ADD COLUMN IF NOT EXISTS hot_ready_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS hot_ready_by_staff_id UUID
    REFERENCES staff_members(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS hot_ready_by_station_id UUID
    REFERENCES stations(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS hot_eta_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS hot_delay_reason TEXT;
