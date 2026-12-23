CREATE TABLE IF NOT EXISTS trips (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  vehicle_id UUID NOT NULL REFERENCES vehicles(id),
  driver_staff_id UUID NOT NULL REFERENCES staff_members(id),
  purpose TEXT NOT NULL
    CHECK (
      purpose IN (
        'catering_delivery',
        'supply_run',
        'vehicle_maintenance',
        'other_authorized'
      )
    ),
  purpose_note TEXT,
  stage TEXT NOT NULL DEFAULT 'assigned'
    CHECK (
      stage IN (
        'assigned',
        'en_route',
        'on_non_delivery_trip',
        'returning',
        'parked',
        'force_closed',
        'cancelled'
      )
    ),
  start_odometer INTEGER CHECK (start_odometer IS NULL OR start_odometer >= 0),
  end_odometer INTEGER CHECK (end_odometer IS NULL OR end_odometer >= 0),
  last_recorded_odometer INTEGER
    CHECK (last_recorded_odometer IS NULL OR last_recorded_odometer >= 0),
  start_condition_passed BOOLEAN,
  end_condition_passed BOOLEAN,
  started_at TIMESTAMPTZ,
  returned_at TIMESTAMPTZ,
  parked_at TIMESTAMPTZ,
  force_closed_at TIMESTAMPTZ,
  force_closed_by_staff_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  force_close_note TEXT,
  created_by_staff_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CONSTRAINT chk_trips_non_delivery_purpose_note CHECK (
    purpose = 'catering_delivery'
    OR (purpose_note IS NOT NULL AND LENGTH(BTRIM(purpose_note)) > 0)
  )
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_trips_one_active_per_vehicle
  ON trips (vehicle_id)
  WHERE stage IN ('en_route', 'on_non_delivery_trip', 'returning');

CREATE UNIQUE INDEX IF NOT EXISTS idx_trips_one_active_per_driver
  ON trips (driver_staff_id)
  WHERE stage IN ('en_route', 'on_non_delivery_trip', 'returning');

CREATE INDEX IF NOT EXISTS idx_trips_stage_created
  ON trips (stage, created_at DESC, id DESC);

CREATE INDEX IF NOT EXISTS idx_trips_driver_stage
  ON trips (driver_staff_id, stage, created_at DESC);

CREATE TABLE IF NOT EXISTS trip_stops (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  trip_id UUID NOT NULL REFERENCES trips(id) ON DELETE CASCADE,
  sequence INTEGER NOT NULL CHECK (sequence >= 1),
  destination_label TEXT NOT NULL CHECK (LENGTH(BTRIM(destination_label)) > 0),
  address TEXT NOT NULL CHECK (LENGTH(BTRIM(address)) > 0),
  stage TEXT NOT NULL DEFAULT 'pending'
    CHECK (
      stage IN ('pending', 'en_route', 'arrived', 'completed', 'skipped')
    ),
  arrival_odometer INTEGER
    CHECK (arrival_odometer IS NULL OR arrival_odometer >= 0),
  arrived_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  gps_lat DOUBLE PRECISION,
  gps_lng DOUBLE PRECISION,
  delivery_note TEXT,
  delivery_photo_media_id UUID REFERENCES media_objects(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (trip_id, sequence)
);

CREATE INDEX IF NOT EXISTS idx_trip_stops_trip_sequence
  ON trip_stops (trip_id, sequence ASC);

CREATE TABLE IF NOT EXISTS trip_stop_orders (
  trip_stop_id UUID NOT NULL REFERENCES trip_stops(id) ON DELETE CASCADE,
  catering_order_id UUID NOT NULL REFERENCES catering_orders(id) ON DELETE CASCADE,
  is_active_attachment BOOLEAN NOT NULL DEFAULT TRUE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  PRIMARY KEY (trip_stop_id, catering_order_id)
);

CREATE UNIQUE INDEX IF NOT EXISTS idx_trip_stop_orders_one_active_per_order
  ON trip_stop_orders (catering_order_id)
  WHERE is_active_attachment = TRUE;

CREATE INDEX IF NOT EXISTS idx_trip_stop_orders_stop
  ON trip_stop_orders (trip_stop_id);

ALTER TABLE condition_reports
  ADD CONSTRAINT fk_condition_reports_trip
  FOREIGN KEY (trip_id) REFERENCES trips(id) ON DELETE SET NULL;

ALTER TABLE handoffs
  ADD CONSTRAINT fk_handoffs_trip
  FOREIGN KEY (trip_id) REFERENCES trips(id) ON DELETE SET NULL;
