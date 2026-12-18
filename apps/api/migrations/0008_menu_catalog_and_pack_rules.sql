CREATE TABLE IF NOT EXISTS menu_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  name TEXT NOT NULL CHECK (LENGTH(BTRIM(name)) > 0),
  sku_or_invoice_code TEXT,
  category TEXT,
  default_cold_lead_minutes INTEGER
    CHECK (default_cold_lead_minutes IS NULL OR default_cold_lead_minutes > 0),
  default_hot_lead_minutes INTEGER
    CHECK (default_hot_lead_minutes IS NULL OR default_hot_lead_minutes > 0),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_by_staff_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  updated_by_staff_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_menu_items_active_name
  ON menu_items (is_active, LOWER(name));

CREATE TABLE IF NOT EXISTS pack_rules (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  menu_item_id UUID NOT NULL REFERENCES menu_items(id) ON DELETE CASCADE,
  sort_order INTEGER NOT NULL CHECK (sort_order >= 0),
  component_name TEXT NOT NULL CHECK (LENGTH(BTRIM(component_name)) > 0),
  zone TEXT NOT NULL CHECK (zone IN ('dry', 'cold', 'hot')),
  prep_horizon TEXT NOT NULL CHECK (prep_horizon IN ('advance', 'day_of')),
  quantity_mode TEXT NOT NULL
    CHECK (quantity_mode IN ('fixed', 'per_unit', 'ratio', 'weight_per_unit')),
  quantity DOUBLE PRECISION CHECK (quantity IS NULL OR quantity > 0),
  ratio_divisor INTEGER CHECK (ratio_divisor IS NULL OR ratio_divisor > 0),
  weight_per_unit DOUBLE PRECISION
    CHECK (weight_per_unit IS NULL OR weight_per_unit > 0),
  unit_label TEXT NOT NULL CHECK (LENGTH(BTRIM(unit_label)) > 0),
  label_template TEXT,
  pack_notes TEXT,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (menu_item_id, sort_order),
  CHECK (
    (
      quantity_mode IN ('fixed', 'per_unit')
      AND quantity IS NOT NULL
      AND ratio_divisor IS NULL
      AND weight_per_unit IS NULL
    )
    OR (
      quantity_mode = 'ratio'
      AND quantity IS NOT NULL
      AND ratio_divisor IS NOT NULL
      AND weight_per_unit IS NULL
    )
    OR (
      quantity_mode = 'weight_per_unit'
      AND weight_per_unit IS NOT NULL
      AND quantity IS NULL
      AND ratio_divisor IS NULL
    )
  )
);

CREATE INDEX IF NOT EXISTS idx_pack_rules_menu_item_order
  ON pack_rules (menu_item_id, sort_order);
