CREATE SEQUENCE IF NOT EXISTS catering_order_number_seq START WITH 1001;

CREATE TABLE IF NOT EXISTS catering_orders (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  order_number TEXT NOT NULL UNIQUE
    DEFAULT ('CO-' || nextval('catering_order_number_seq')::TEXT)
    CHECK (LENGTH(BTRIM(order_number)) > 0),
  status TEXT NOT NULL DEFAULT 'scheduled'
    CHECK (
      status IN (
        'draft',
        'scheduled',
        'in_prep',
        'packed',
        'loaded',
        'delivered',
        'picked_up',
        'cancelled'
      )
    ),
  client_name TEXT NOT NULL CHECK (LENGTH(BTRIM(client_name)) > 0),
  client_contact_name TEXT,
  client_phone TEXT,
  fulfillment_type TEXT NOT NULL CHECK (fulfillment_type IN ('delivery', 'pickup')),
  delivery_address TEXT,
  handoff_at TIMESTAMPTZ NOT NULL,
  cold_ready_target_at TIMESTAMPTZ NOT NULL,
  hot_ready_target_at TIMESTAMPTZ NOT NULL,
  external_invoice_ref TEXT,
  invoice_pdf_media_id UUID REFERENCES media_objects(id) ON DELETE SET NULL,
  dietary_tags TEXT[] NOT NULL DEFAULT '{}',
  special_instructions TEXT,
  cancelled_at TIMESTAMPTZ,
  cancelled_by_staff_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  cancellation_reason TEXT,
  created_by_staff_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  updated_by_staff_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (
    fulfillment_type <> 'delivery'
    OR (delivery_address IS NOT NULL AND LENGTH(BTRIM(delivery_address)) > 0)
  ),
  CHECK (
    status <> 'cancelled'
    OR (
      cancelled_at IS NOT NULL
      AND cancellation_reason IS NOT NULL
      AND LENGTH(BTRIM(cancellation_reason)) > 0
    )
  )
);

ALTER SEQUENCE catering_order_number_seq OWNED BY catering_orders.order_number;

CREATE INDEX IF NOT EXISTS idx_catering_orders_status_handoff
  ON catering_orders (status, handoff_at ASC, id ASC);

CREATE INDEX IF NOT EXISTS idx_catering_orders_handoff
  ON catering_orders (handoff_at ASC, id ASC);

CREATE TABLE IF NOT EXISTS catering_order_lines (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  catering_order_id UUID NOT NULL
    REFERENCES catering_orders(id) ON DELETE CASCADE,
  sort_order INTEGER NOT NULL CHECK (sort_order >= 0),
  menu_item_id UUID NOT NULL REFERENCES menu_items(id) ON DELETE RESTRICT,
  menu_item_name_snapshot TEXT NOT NULL
    CHECK (LENGTH(BTRIM(menu_item_name_snapshot)) > 0),
  quantity INTEGER NOT NULL CHECK (quantity > 0),
  dietary_tags TEXT[] NOT NULL DEFAULT '{}',
  special_instructions TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (catering_order_id, sort_order)
);

CREATE INDEX IF NOT EXISTS idx_catering_order_lines_order_sort
  ON catering_order_lines (catering_order_id, sort_order ASC, id ASC);

CREATE TABLE IF NOT EXISTS pack_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  catering_order_id UUID NOT NULL
    REFERENCES catering_orders(id) ON DELETE CASCADE,
  sort_order INTEGER NOT NULL CHECK (sort_order >= 0),
  source_key TEXT,
  component_name TEXT NOT NULL CHECK (LENGTH(BTRIM(component_name)) > 0),
  zone TEXT NOT NULL CHECK (zone IN ('dry', 'cold', 'hot')),
  prep_horizon TEXT NOT NULL CHECK (prep_horizon IN ('advance', 'day_of')),
  quantity DOUBLE PRECISION NOT NULL CHECK (quantity > 0),
  unit_label TEXT NOT NULL CHECK (LENGTH(BTRIM(unit_label)) > 0),
  label_template TEXT,
  pack_notes TEXT,
  dietary_tags TEXT[] NOT NULL DEFAULT '{}',
  line_special_instructions TEXT,
  status TEXT NOT NULL DEFAULT 'pending'
    CHECK (
      status IN (
        'pending',
        'packed',
        'shorted',
        'substituted',
        'waived',
        'needs_update',
        'removed'
      )
    ),
  is_ad_hoc BOOLEAN NOT NULL DEFAULT FALSE,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_pack_items_order_sort
  ON pack_items (catering_order_id, sort_order ASC, id ASC);

CREATE TABLE IF NOT EXISTS catering_order_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  catering_order_id UUID NOT NULL
    REFERENCES catering_orders(id) ON DELETE CASCADE,
  event_type TEXT NOT NULL CHECK (LENGTH(BTRIM(event_type)) > 0),
  actor_staff_member_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  station_id UUID REFERENCES stations(id) ON DELETE SET NULL,
  summary TEXT,
  metadata JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_catering_order_events_order_created
  ON catering_order_events (catering_order_id, created_at ASC, id ASC);
