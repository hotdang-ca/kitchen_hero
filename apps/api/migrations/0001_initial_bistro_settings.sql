CREATE TABLE IF NOT EXISTS bistro_settings (
  id SMALLINT PRIMARY KEY CHECK (id = 1),
  bistro_name TEXT NOT NULL,
  bistro_timezone TEXT NOT NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);
