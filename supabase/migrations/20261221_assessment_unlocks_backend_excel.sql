-- =============================================================================
-- Migration: 20261221_assessment_unlocks_backend_excel.sql
-- Purpose:
--   Adapt existing `public.assessment_mercy_unlocks` table (non-destructive)
--   to support single-use backend Excel sheet unlock tracking & export tokens.
--
-- Columns added:
--   - is_used      BOOLEAN NOT NULL DEFAULT FALSE
--   - used_at      TIMESTAMPTZ
--   - export_token TEXT (UUID stamped into hidden `_meta` sheet on export)
-- =============================================================================

ALTER TABLE public.assessment_mercy_unlocks
  ADD COLUMN IF NOT EXISTS is_used BOOLEAN NOT NULL DEFAULT FALSE,
  ADD COLUMN IF NOT EXISTS used_at TIMESTAMPTZ,
  ADD COLUMN IF NOT EXISTS export_token TEXT;

-- Fast lookup for backend export/import Edge Functions checking active,
-- unused mercy unlocks for a given officer + week.
CREATE INDEX IF NOT EXISTS idx_mercy_unlocks_active_unused
  ON public.assessment_mercy_unlocks (officer_id, week_number, is_used, expires_at DESC)
  WHERE is_used = FALSE;

CREATE INDEX IF NOT EXISTS idx_mercy_unlocks_export_token
  ON public.assessment_mercy_unlocks (export_token)
  WHERE export_token IS NOT NULL;

-- Ensure RLS stays enabled with Admin full access and Officer read-own access
ALTER TABLE public.assessment_mercy_unlocks ENABLE ROW LEVEL SECURITY;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_policies
    WHERE schemaname = 'public'
      AND tablename = 'assessment_mercy_unlocks'
      AND policyname = 'Officers read own mercy unlocks'
  ) THEN
    CREATE POLICY "Officers read own mercy unlocks"
      ON public.assessment_mercy_unlocks
      FOR SELECT
      USING (auth.uid()::text = officer_id);
  END IF;
END $$;
