-- Persist applied monthly forecast plans ("Ghost Plans") so live endpoints and
-- the Android Forecast Widget can dynamically reflow remaining shifts against reality.
CREATE TABLE IF NOT EXISTS monthly_plans (
  user_id TEXT NOT NULL,
  month_key TEXT NOT NULL,                -- 'YYYY-MM' in Europe/Warsaw
  strategy TEXT NOT NULL DEFAULT 'habit'  -- 'habit' | 'frontload' | 'compact'
    CHECK (strategy IN ('habit', 'frontload', 'compact')),
  rounding_minutes INTEGER NOT NULL DEFAULT 60
    CHECK (rounding_minutes IN (30, 60)),
  excluded_dates_json TEXT NOT NULL DEFAULT '[]',   -- JSON string[] of 'YYYY-MM-DD'
  pinned_shifts_json TEXT NOT NULL DEFAULT '{}',    -- JSON Record<'YYYY-MM-DD', number (minutes)>
  baseline_plan_json TEXT NOT NULL DEFAULT '[]',    -- Snapshot of PlannedShiftItem[] when user hit Apply
  submitted_at_utc TEXT,                            -- Optional timestamp when .docx was generated
  updated_at_utc TEXT NOT NULL,
  PRIMARY KEY (user_id, month_key)
);

CREATE INDEX IF NOT EXISTS idx_monthly_plans_user_updated
  ON monthly_plans (user_id, updated_at_utc DESC);
