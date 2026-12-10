-- =============================================================================
-- JC-BEST Directorate Portal: Mercy Unlocks Table, Performance Indexes & RPC
-- Safe & 100% idempotent (CREATE TABLE/INDEX IF NOT EXISTS, CREATE OR REPLACE)
-- =============================================================================

-- 0a. Ensure snapshot columns exist on appraisal_assessments & appraisal_drafts
ALTER TABLE public.appraisal_assessments
  ADD COLUMN IF NOT EXISTS teacher_name_snapshot TEXT NOT NULL DEFAULT '';
ALTER TABLE public.appraisal_assessments
  ADD COLUMN IF NOT EXISTS teacher_code_snapshot TEXT NOT NULL DEFAULT '';
ALTER TABLE public.appraisal_drafts
  ADD COLUMN IF NOT EXISTS teacher_name_snapshot TEXT NOT NULL DEFAULT '';
ALTER TABLE public.appraisal_drafts
  ADD COLUMN IF NOT EXISTS teacher_code_snapshot TEXT NOT NULL DEFAULT '';

-- 0b. Ensure `public.assessment_mercy_unlocks` exists before indexing/analyzing
CREATE TABLE IF NOT EXISTS public.assessment_mercy_unlocks (
  id UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  term_id TEXT NOT NULL DEFAULT '',
  week_number INT NOT NULL CHECK (week_number BETWEEN 1 AND 14),
  assessment_date DATE NOT NULL,
  schedule_type TEXT NOT NULL CHECK (schedule_type IN ('weekday', 'saturday', 'night')),
  officer_id TEXT NOT NULL,
  teacher_code TEXT NOT NULL,
  unlocked_by_admin_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  unlocked_at TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  expires_at TIMESTAMPTZ NOT NULL DEFAULT (NOW() + INTERVAL '48 hours'),
  reason TEXT,
  CONSTRAINT uq_mercy_unlock_target
    UNIQUE (term_id, assessment_date, schedule_type, officer_id, teacher_code)
);

ALTER TABLE public.assessment_mercy_unlocks ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS "mercy_unlocks_select" ON public.assessment_mercy_unlocks;
CREATE POLICY "mercy_unlocks_select"
  ON public.assessment_mercy_unlocks
  FOR SELECT
  TO authenticated
  USING (
    public.appraisal_is_admin()
    OR officer_id = auth.uid()::text
  );

DROP POLICY IF EXISTS "mercy_unlocks_admin_insert" ON public.assessment_mercy_unlocks;
CREATE POLICY "mercy_unlocks_admin_insert"
  ON public.assessment_mercy_unlocks
  FOR INSERT
  TO authenticated
  WITH CHECK (public.appraisal_is_admin());

DROP POLICY IF EXISTS "mercy_unlocks_admin_update" ON public.assessment_mercy_unlocks;
CREATE POLICY "mercy_unlocks_admin_update"
  ON public.assessment_mercy_unlocks
  FOR UPDATE
  TO authenticated
  USING (public.appraisal_is_admin())
  WITH CHECK (public.appraisal_is_admin());

DROP POLICY IF EXISTS "mercy_unlocks_admin_delete" ON public.assessment_mercy_unlocks;
CREATE POLICY "mercy_unlocks_admin_delete"
  ON public.assessment_mercy_unlocks
  FOR DELETE
  TO authenticated
  USING (public.appraisal_is_admin());

-- 1. Appraisal / Assessment Records (`public.appraisal_assessments`)
CREATE INDEX IF NOT EXISTS idx_assessments_term_week_date
  ON public.appraisal_assessments (term_title, week_number, assessment_date DESC);

CREATE INDEX IF NOT EXISTS idx_assessments_officer_term_date
  ON public.appraisal_assessments (officer_user_id, term_title, assessment_date DESC);

CREATE INDEX IF NOT EXISTS idx_assessments_teacher_term
  ON public.appraisal_assessments (staff_code, term_title, week_number);

-- 2. Allocations (`public.appraisal_allocations`)
CREATE INDEX IF NOT EXISTS idx_allocations_term_week_type
  ON public.appraisal_allocations (term_title, week_number, category);

CREATE INDEX IF NOT EXISTS idx_allocations_officer_date
  ON public.appraisal_allocations (officer_user_id, scheduled_date);

-- 3. Offline / Manual Drafts (`public.appraisal_drafts`)
CREATE INDEX IF NOT EXISTS idx_drafts_officer_term_week
  ON public.appraisal_drafts (officer_user_id, term_title, week_number, updated_at DESC);

-- 4. Admin Mercy Unlocks (`public.assessment_mercy_unlocks`)
CREATE INDEX IF NOT EXISTS idx_mercy_unlocks_lookup
  ON public.assessment_mercy_unlocks (term_id, officer_id, assessment_date, expires_at);

-- 5. Compact Server-Side History Summary Counts RPC (excludes drafts from Avg Time)
CREATE OR REPLACE FUNCTION public.get_history_summary_counts(
  p_term_title TEXT,
  p_officer_id UUID DEFAULT NULL,
  p_week_number INT DEFAULT NULL,
  p_assessment_date DATE DEFAULT NULL
)
RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public
AS $$
  WITH sub_stats AS (
    SELECT
      COUNT(*)::INT AS submitted_count,
      COALESCE(
        ROUND(AVG(NULLIF(duration_seconds, 0)))::INT,
        0
      ) AS avg_duration_seconds
    FROM public.appraisal_assessments
    WHERE term_title = p_term_title
      AND (p_officer_id IS NULL OR officer_user_id = p_officer_id)
      AND (p_week_number IS NULL OR week_number = p_week_number)
      AND (p_assessment_date IS NULL OR assessment_date = p_assessment_date)
  ),
  draft_stats AS (
    SELECT
      COUNT(*) FILTER (WHERE draft_type = 'queued_offline')::INT AS queued_count,
      COUNT(*) FILTER (WHERE draft_type = 'manual')::INT AS drafts_count
    FROM public.appraisal_drafts
    WHERE term_title = p_term_title
      AND (p_officer_id IS NULL OR officer_user_id = p_officer_id)
      AND (p_week_number IS NULL OR week_number = p_week_number)
      AND (p_assessment_date IS NULL OR assessment_date = p_assessment_date)
  )
  SELECT jsonb_build_object(
    'submitted_count', sub_stats.submitted_count,
    'queued_count', draft_stats.queued_count,
    'drafts_count', draft_stats.drafts_count,
    'avg_duration_seconds', sub_stats.avg_duration_seconds
  )
  FROM sub_stats, draft_stats;
$$;

-- 6. Refresh Postgres planner statistics
ANALYZE public.appraisal_assessments;
ANALYZE public.appraisal_allocations;
ANALYZE public.appraisal_drafts;
ANALYZE public.assessment_mercy_unlocks;
