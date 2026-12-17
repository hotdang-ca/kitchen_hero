ALTER TABLE bistro_settings
  ADD COLUMN IF NOT EXISTS default_cold_lead_minutes INTEGER NOT NULL DEFAULT 60
    CHECK (default_cold_lead_minutes > 0),
  ADD COLUMN IF NOT EXISTS default_hot_lead_minutes INTEGER NOT NULL DEFAULT 30
    CHECK (default_hot_lead_minutes > 0);
