CREATE TABLE IF NOT EXISTS station_pin_attempts (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  station_id UUID NOT NULL REFERENCES stations(id) ON DELETE CASCADE,
  staff_member_id UUID,
  attempted_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS station_pin_attempts_station_attempted_at_idx
  ON station_pin_attempts (station_id, attempted_at DESC);
