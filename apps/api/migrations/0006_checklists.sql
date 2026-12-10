CREATE TABLE IF NOT EXISTS checklist_templates (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  title TEXT NOT NULL CHECK (char_length(btrim(title)) > 0),
  description TEXT,
  default_station_id UUID REFERENCES stations(id) ON DELETE SET NULL,
  schedule_type TEXT NOT NULL
    CHECK (schedule_type IN ('ad_hoc', 'daily', 'weekdays', 'weekly')),
  open_time TIME,
  due_time TIME,
  weekly_days SMALLINT[],
  version INTEGER NOT NULL DEFAULT 1 CHECK (version >= 1),
  is_active BOOLEAN NOT NULL DEFAULT TRUE,
  created_by_staff_member_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  updated_by_staff_member_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (
    (
      schedule_type = 'ad_hoc'
      AND open_time IS NULL
      AND due_time IS NULL
      AND weekly_days IS NULL
    )
    OR (
      schedule_type IN ('daily', 'weekdays')
      AND open_time IS NOT NULL
      AND due_time IS NOT NULL
      AND open_time < due_time
      AND weekly_days IS NULL
    )
    OR (
      schedule_type = 'weekly'
      AND open_time IS NOT NULL
      AND due_time IS NOT NULL
      AND open_time < due_time
      AND weekly_days IS NOT NULL
      AND array_length(weekly_days, 1) >= 1
      AND array_position(weekly_days, NULL) IS NULL
      AND weekly_days <@ ARRAY[1, 2, 3, 4, 5, 6, 7]::SMALLINT[]
    )
  )
);

CREATE INDEX IF NOT EXISTS checklist_templates_active_schedule_idx
  ON checklist_templates (is_active, schedule_type);

CREATE INDEX IF NOT EXISTS checklist_templates_default_station_idx
  ON checklist_templates (default_station_id)
  WHERE default_station_id IS NOT NULL;

CREATE TABLE IF NOT EXISTS checklist_template_roles (
  template_id UUID NOT NULL REFERENCES checklist_templates(id) ON DELETE CASCADE,
  role_name TEXT NOT NULL REFERENCES roles(name) ON DELETE RESTRICT,
  PRIMARY KEY (template_id, role_name)
);

CREATE INDEX IF NOT EXISTS checklist_template_roles_role_name_idx
  ON checklist_template_roles (role_name);

CREATE TABLE IF NOT EXISTS checklist_template_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  template_id UUID NOT NULL REFERENCES checklist_templates(id) ON DELETE CASCADE,
  sort_order INTEGER NOT NULL CHECK (sort_order >= 0),
  label TEXT NOT NULL CHECK (char_length(btrim(label)) > 0),
  item_type TEXT NOT NULL CHECK (item_type IN ('checkbox', 'measurement')),
  measurement_unit TEXT,
  min_value DOUBLE PRECISION,
  max_value DOUBLE PRECISION,
  photo_requirement TEXT NOT NULL DEFAULT 'none'
    CHECK (photo_requirement IN ('none', 'optional', 'required')),
  is_required BOOLEAN NOT NULL DEFAULT TRUE,
  UNIQUE (template_id, sort_order),
  CHECK (
    (
      item_type = 'checkbox'
      AND measurement_unit IS NULL
      AND min_value IS NULL
      AND max_value IS NULL
    )
    OR (
      item_type = 'measurement'
      AND measurement_unit IS NOT NULL
      AND char_length(btrim(measurement_unit)) > 0
      AND (min_value IS NULL OR max_value IS NULL OR min_value <= max_value)
    )
  )
);

CREATE INDEX IF NOT EXISTS checklist_template_items_template_order_idx
  ON checklist_template_items (template_id, sort_order);

CREATE TABLE IF NOT EXISTS checklist_runs (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  template_id UUID NOT NULL REFERENCES checklist_templates(id) ON DELETE RESTRICT,
  template_version INTEGER NOT NULL CHECK (template_version >= 1),
  title TEXT NOT NULL CHECK (char_length(btrim(title)) > 0),
  description TEXT,
  default_station_id UUID REFERENCES stations(id) ON DELETE SET NULL,
  assigned_roles TEXT[] NOT NULL CHECK (array_length(assigned_roles, 1) >= 1),
  run_type TEXT NOT NULL CHECK (run_type IN ('scheduled', 'ad_hoc')),
  scheduled_date DATE NOT NULL,
  status TEXT NOT NULL DEFAULT 'open'
    CHECK (status IN ('open', 'overdue', 'completed', 'completed_late')),
  opened_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  due_at TIMESTAMPTZ,
  completed_at TIMESTAMPTZ,
  started_by_staff_member_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  started_at_station_id UUID REFERENCES stations(id) ON DELETE SET NULL,
  created_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  CHECK (run_type <> 'scheduled' OR due_at IS NOT NULL),
  CHECK (
    (status IN ('completed', 'completed_late') AND completed_at IS NOT NULL)
    OR (status IN ('open', 'overdue') AND completed_at IS NULL)
  )
);

CREATE UNIQUE INDEX IF NOT EXISTS checklist_runs_scheduled_template_date_unique_idx
  ON checklist_runs (template_id, scheduled_date)
  WHERE run_type = 'scheduled';

CREATE INDEX IF NOT EXISTS checklist_runs_scheduled_date_status_idx
  ON checklist_runs (scheduled_date, status);

CREATE INDEX IF NOT EXISTS checklist_runs_open_due_at_idx
  ON checklist_runs (due_at)
  WHERE status = 'open' AND due_at IS NOT NULL;

CREATE INDEX IF NOT EXISTS checklist_runs_default_station_idx
  ON checklist_runs (default_station_id)
  WHERE default_station_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS checklist_runs_template_id_idx
  ON checklist_runs (template_id);

CREATE TABLE IF NOT EXISTS checklist_run_items (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  run_id UUID NOT NULL REFERENCES checklist_runs(id) ON DELETE CASCADE,
  template_item_id UUID,
  sort_order INTEGER NOT NULL CHECK (sort_order >= 0),
  label TEXT NOT NULL CHECK (char_length(btrim(label)) > 0),
  item_type TEXT NOT NULL CHECK (item_type IN ('checkbox', 'measurement')),
  measurement_unit TEXT,
  min_value DOUBLE PRECISION,
  max_value DOUBLE PRECISION,
  photo_requirement TEXT NOT NULL DEFAULT 'none'
    CHECK (photo_requirement IN ('none', 'optional', 'required')),
  is_required BOOLEAN NOT NULL DEFAULT TRUE,
  state TEXT NOT NULL DEFAULT 'pending'
    CHECK (state IN ('pending', 'checked', 'measured', 'not_applicable')),
  measurement_value DOUBLE PRECISION,
  is_out_of_range BOOLEAN NOT NULL DEFAULT FALSE,
  note TEXT,
  na_reason TEXT,
  updated_by_staff_member_id UUID REFERENCES staff_members(id) ON DELETE SET NULL,
  updated_at_station_id UUID REFERENCES stations(id) ON DELETE SET NULL,
  updated_at TIMESTAMPTZ,
  UNIQUE (run_id, sort_order),
  CHECK (
    (
      item_type = 'checkbox'
      AND measurement_unit IS NULL
      AND min_value IS NULL
      AND max_value IS NULL
    )
    OR (
      item_type = 'measurement'
      AND measurement_unit IS NOT NULL
      AND char_length(btrim(measurement_unit)) > 0
      AND (min_value IS NULL OR max_value IS NULL OR min_value <= max_value)
    )
  ),
  CHECK (
    (
      state = 'pending'
      AND measurement_value IS NULL
      AND is_out_of_range = FALSE
      AND na_reason IS NULL
    )
    OR (
      state = 'checked'
      AND item_type = 'checkbox'
      AND measurement_value IS NULL
      AND is_out_of_range = FALSE
      AND na_reason IS NULL
    )
    OR (
      state = 'measured'
      AND item_type = 'measurement'
      AND measurement_value IS NOT NULL
      AND na_reason IS NULL
    )
    OR (
      state = 'not_applicable'
      AND measurement_value IS NULL
      AND is_out_of_range = FALSE
      AND na_reason IS NOT NULL
      AND char_length(btrim(na_reason)) > 0
    )
  )
);

CREATE INDEX IF NOT EXISTS checklist_run_items_run_order_idx
  ON checklist_run_items (run_id, sort_order);

CREATE TABLE IF NOT EXISTS checklist_run_item_photos (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  run_item_id UUID NOT NULL REFERENCES checklist_run_items(id) ON DELETE CASCADE,
  media_object_id UUID NOT NULL REFERENCES media_objects(id) ON DELETE RESTRICT,
  attached_by_staff_member_id UUID NOT NULL REFERENCES staff_members(id) ON DELETE RESTRICT,
  attached_at_station_id UUID REFERENCES stations(id) ON DELETE SET NULL,
  attached_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  UNIQUE (run_item_id, media_object_id)
);

CREATE INDEX IF NOT EXISTS checklist_run_item_photos_run_item_idx
  ON checklist_run_item_photos (run_item_id, attached_at ASC, id ASC);

CREATE TABLE IF NOT EXISTS checklist_item_events (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  run_id UUID NOT NULL REFERENCES checklist_runs(id) ON DELETE CASCADE,
  run_item_id UUID NOT NULL REFERENCES checklist_run_items(id) ON DELETE CASCADE,
  event_type TEXT NOT NULL
    CHECK (event_type IN ('state_changed', 'photo_added', 'photo_removed')),
  previous_state TEXT
    CHECK (
      previous_state IS NULL
      OR previous_state IN ('pending', 'checked', 'measured', 'not_applicable')
    ),
  new_state TEXT
    CHECK (
      new_state IS NULL
      OR new_state IN ('pending', 'checked', 'measured', 'not_applicable')
    ),
  previous_measurement_value DOUBLE PRECISION,
  new_measurement_value DOUBLE PRECISION,
  media_object_id UUID REFERENCES media_objects(id) ON DELETE SET NULL,
  reason TEXT,
  note TEXT,
  staff_member_id UUID NOT NULL REFERENCES staff_members(id) ON DELETE RESTRICT,
  station_id UUID REFERENCES stations(id) ON DELETE SET NULL,
  occurred_at TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS checklist_item_events_run_id_idx
  ON checklist_item_events (run_id, occurred_at ASC, id ASC);

CREATE INDEX IF NOT EXISTS checklist_item_events_run_item_id_idx
  ON checklist_item_events (run_item_id, occurred_at ASC, id ASC);
