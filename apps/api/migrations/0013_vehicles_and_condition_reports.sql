CREATE TABLE IF NOT EXISTS vehicles (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL CHECK (LENGTH(BTRIM(name)) > 0),
  license_plate TEXT NOT NULL CHECK (LENGTH(BTRIM(license_plate)) > 0),
  current_odometer INTEGER NOT NULL DEFAULT 0 CHECK (current_odometer >= 0),
  status TEXT NOT NULL DEFAULT 'parked'
    CHECK (status IN ('parked', 'in_transit', 'out_of_service')),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_by_staff_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  updated_by_staff_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_vehicles_active_name
  ON vehicles (is_active, name ASC, id ASC);

CREATE TABLE IF NOT EXISTS condition_reports (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  asset_type TEXT NOT NULL CHECK (asset_type IN ('vehicle')),
  asset_id UUID NOT NULL,
  trip_id UUID,
  check_phase TEXT NOT NULL
    CHECK (check_phase IN ('pre_trip', 'post_trip', 'standalone')),
  reported_by_staff_id UUID NOT NULL REFERENCES staff_members(id),
  severity TEXT NOT NULL
    CHECK (severity IN ('minor', 'needs_attention', 'unsafe_do_not_use')),
  description TEXT NOT NULL CHECK (LENGTH(BTRIM(description)) > 0),
  photo_media_id UUID REFERENCES media_objects(id) ON DELETE SET NULL,
  status TEXT NOT NULL DEFAULT 'open'
    CHECK (status IN ('open', 'acknowledged', 'resolved')),
  acknowledged_by_staff_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  acknowledged_at TIMESTAMPTZ,
  resolved_by_staff_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  resolved_at TIMESTAMPTZ,
  resolution_note TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_condition_reports_asset_status
  ON condition_reports (asset_type, asset_id, status, severity);

CREATE INDEX IF NOT EXISTS idx_condition_reports_created
  ON condition_reports (created_at DESC, id DESC);

CREATE INDEX IF NOT EXISTS idx_condition_reports_trip
  ON condition_reports (trip_id)
  WHERE trip_id IS NOT NULL;
