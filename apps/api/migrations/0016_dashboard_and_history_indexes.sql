-- Targeted indexes supporting fast Operations Dashboard aggregation
-- (today/tomorrow windows, carryover overdue checklists, active fleet trips,
-- and unresolved attention-queue queries) and upcoming History scans.

CREATE INDEX IF NOT EXISTS idx_checklist_runs_overdue_carryover
  ON checklist_runs (scheduled_date ASC, due_at ASC NULLS LAST, id ASC)
  WHERE status = 'overdue';

CREATE INDEX IF NOT EXISTS idx_catering_orders_handoff_status
  ON catering_orders (handoff_at ASC, status);

CREATE INDEX IF NOT EXISTS idx_trips_started_stage
  ON trips (started_at DESC, stage)
  WHERE started_at IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_variances_status_created
  ON variances (status, created_at ASC, id ASC);

CREATE INDEX IF NOT EXISTS idx_condition_reports_status_created
  ON condition_reports (status, created_at ASC, id ASC);
