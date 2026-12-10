-- ============================================================================
-- JC-BEST SCHOOLS INTERNATIONAL - TEACHER APPRAISAL AUTOMATION
-- SAFE SHARED-DATABASE SCHEMA (Coexists cleanly with Compliance Management v3.0)
--
-- IMPORTANT:
-- - Uses dedicated `appraisal_*` tables (`public.appraisal_user_roles`, etc.)
--   so it NEVER conflicts with `public.user_roles` or Compliance app tables.
-- - Links directly to existing shared tables: `public.staff`, `public.classes`,
--   `public.subjects`, `public.reporting_periods`, `public.system_settings`.
-- - Idempotent: never drops or destroys existing tables or data.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS "uuid-ossp";
CREATE EXTENSION IF NOT EXISTS "pgcrypto";

-- 1. APPRAISAL USER ROLES (Completely separate from Compliance `public.user_roles`)
CREATE TABLE IF NOT EXISTS public.appraisal_user_roles (
  id                 UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id            UUID UNIQUE NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  email              TEXT NOT NULL,
  full_name          TEXT NOT NULL,
  app_role           TEXT NOT NULL DEFAULT 'appraisal_officer'
                     CHECK (app_role IN ('appraisal_super_admin', 'appraisal_admin', 'appraisal_officer')),
  duty_mode          TEXT NOT NULL DEFAULT 'class_assessment'
                     CHECK (duty_mode IN ('control_room', 'class_assessment')),
  status             TEXT NOT NULL DEFAULT 'active'
                     CHECK (status IN ('active', 'suspended')),
  phone              TEXT NOT NULL DEFAULT '',
  biometrics_enabled BOOLEAN NOT NULL DEFAULT FALSE,
  secret_question    TEXT NOT NULL DEFAULT '',
  secret_answer      TEXT NOT NULL DEFAULT '',
  is_owner           BOOLEAN NOT NULL DEFAULT FALSE,
  created_at         TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.appraisal_user_roles ADD COLUMN IF NOT EXISTS secret_question TEXT NOT NULL DEFAULT '';
ALTER TABLE public.appraisal_user_roles ADD COLUMN IF NOT EXISTS secret_answer TEXT NOT NULL DEFAULT '';

CREATE INDEX IF NOT EXISTS idx_appraisal_user_roles_user_id ON public.appraisal_user_roles(user_id);
CREATE INDEX IF NOT EXISTS idx_appraisal_user_roles_role_status ON public.appraisal_user_roles(app_role, status);

-- 2. APPRAISAL TERM CONFIG (Singleton row id = 1)
CREATE TABLE IF NOT EXISTS public.appraisal_term_config (
  id              INT PRIMARY KEY DEFAULT 1 CHECK (id = 1),
  school_name     TEXT NOT NULL DEFAULT 'JC-BEST SCHOOLS, INTERNATIONAL',
  term_title      TEXT NOT NULL DEFAULT 'FIRST TERM 2026/2027',
  term_start_date DATE NOT NULL DEFAULT '2026-09-14',
  current_week    INT NOT NULL DEFAULT 1 CHECK (current_week BETWEEN 1 AND 14),
  current_cycle   INT NOT NULL DEFAULT 1 CHECK (current_cycle BETWEEN 1 AND 4),
  nur_pri_divisor NUMERIC NOT NULL DEFAULT 113,
  sec_divisor     NUMERIC NOT NULL DEFAULT 115,
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

INSERT INTO public.appraisal_term_config (id) VALUES (1) ON CONFLICT (id) DO NOTHING;

-- 3. APPRAISAL ALLOCATIONS (Weeks 1–11 Balanced Staff-Code Assignments)
CREATE TABLE IF NOT EXISTS public.appraisal_allocations (
  id              UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  term_title      TEXT NOT NULL,
  week_number     INT NOT NULL CHECK (week_number BETWEEN 1 AND 11),
  day_of_week     TEXT NOT NULL,
  scheduled_date  DATE NOT NULL,
  category        TEXT NOT NULL CHECK (category IN ('nurseryPrimary', 'secondary', 'nightSchool', 'saturdaySchool')),
  position_label  TEXT NOT NULL,
  duty_mode       TEXT NOT NULL CHECK (duty_mode IN ('control_room', 'class_assessment')),
  officer_user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  officer_name    TEXT NOT NULL,
  department      TEXT NOT NULL,
  staff_codes     TEXT[] NOT NULL DEFAULT '{}',
  updated_by      UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at      TIMESTAMPTZ NOT NULL DEFAULT NOW(),
  updated_at      TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

-- Upgrade existing deployments from 1..9 week constraint to 1..11
ALTER TABLE public.appraisal_allocations
  DROP CONSTRAINT IF EXISTS appraisal_allocations_week_number_check;
ALTER TABLE public.appraisal_allocations
  ADD CONSTRAINT appraisal_allocations_week_number_check CHECK (week_number BETWEEN 1 AND 11);

-- Teacher Leadership Columns on shared `public.staff` (HOD & Principals are auto Head Staff)
ALTER TABLE public.staff ADD COLUMN IF NOT EXISTS leadership_role TEXT NOT NULL DEFAULT '';
ALTER TABLE public.staff ADD COLUMN IF NOT EXISTS is_hod BOOLEAN NOT NULL DEFAULT FALSE;
ALTER TABLE public.staff ADD COLUMN IF NOT EXISTS is_head_staff BOOLEAN NOT NULL DEFAULT FALSE;

CREATE INDEX IF NOT EXISTS idx_appraisal_alloc_week_day ON public.appraisal_allocations(week_number, day_of_week);
CREATE INDEX IF NOT EXISTS idx_appraisal_alloc_officer ON public.appraisal_allocations(officer_user_id, week_number);

-- 4. APPRAISAL ASSESSMENTS (Live Assessments linked to staff, classes & subjects)
CREATE TABLE IF NOT EXISTS public.appraisal_assessments (
  id                   TEXT PRIMARY KEY,
  allocation_id        UUID REFERENCES public.appraisal_allocations(id) ON DELETE SET NULL,
  staff_id             UUID REFERENCES public.staff(id) ON DELETE SET NULL,
  canonical_teacher_key TEXT NOT NULL,
  staff_code           TEXT NOT NULL DEFAULT '',
  entered_teacher_name TEXT NOT NULL DEFAULT '',
  matched_teacher_name TEXT NOT NULL DEFAULT '',
  match_confidence     NUMERIC NOT NULL DEFAULT 1.0,
  department           TEXT NOT NULL DEFAULT '',
  class_id             UUID REFERENCES public.classes(id) ON DELETE SET NULL,
  class_name           TEXT NOT NULL DEFAULT '',
  subject_id           UUID REFERENCES public.subjects(id) ON DELETE SET NULL,
  subject_name         TEXT NOT NULL DEFAULT '',
  officer_user_id      UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  officer_name         TEXT NOT NULL,
  category             TEXT NOT NULL CHECK (category IN ('nurseryPrimary', 'secondary', 'nightSchool', 'saturdaySchool')),
  week_number          INT NOT NULL CHECK (week_number BETWEEN 1 AND 14),
  cycle_number         INT NOT NULL DEFAULT 1 CHECK (cycle_number BETWEEN 1 AND 4),
  day_of_week          TEXT NOT NULL,
  assessment_date      DATE NOT NULL,
  is_absent            BOOLEAN NOT NULL DEFAULT FALSE,
  sub_scores           JSONB NOT NULL,
  raw_parameter_totals JSONB NOT NULL,
  total_raw_score      NUMERIC NOT NULL DEFAULT 0,
  notes                TEXT NOT NULL DEFAULT '',
  term_title           TEXT NOT NULL DEFAULT 'FIRST TERM 2026/2027',
  started_at           TIMESTAMPTZ,
  completed_at         TIMESTAMPTZ,
  duration_seconds     INT NOT NULL DEFAULT 0,
  submitted_at         TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.appraisal_assessments ADD COLUMN IF NOT EXISTS term_title TEXT NOT NULL DEFAULT 'FIRST TERM 2026/2027';
ALTER TABLE public.appraisal_assessments ADD COLUMN IF NOT EXISTS started_at TIMESTAMPTZ;
ALTER TABLE public.appraisal_assessments ADD COLUMN IF NOT EXISTS completed_at TIMESTAMPTZ;
ALTER TABLE public.appraisal_assessments ADD COLUMN IF NOT EXISTS duration_seconds INT NOT NULL DEFAULT 0;

CREATE INDEX IF NOT EXISTS idx_appraisal_assess_canon ON public.appraisal_assessments(canonical_teacher_key, category);
CREATE INDEX IF NOT EXISTS idx_appraisal_assess_officer ON public.appraisal_assessments(officer_user_id, assessment_date);
CREATE INDEX IF NOT EXISTS idx_appraisal_assess_date ON public.appraisal_assessments(assessment_date DESC);

-- 5. APPRAISAL DRAFTS (Synced offline-first officer drafts)
CREATE TABLE IF NOT EXISTS public.appraisal_drafts (
  id                   TEXT PRIMARY KEY,
  allocation_id        UUID REFERENCES public.appraisal_allocations(id) ON DELETE SET NULL,
  staff_id             UUID REFERENCES public.staff(id) ON DELETE SET NULL,
  canonical_teacher_key TEXT NOT NULL DEFAULT '',
  staff_code           TEXT NOT NULL DEFAULT '',
  entered_teacher_name TEXT NOT NULL DEFAULT '',
  matched_teacher_name TEXT NOT NULL DEFAULT '',
  match_confidence     NUMERIC NOT NULL DEFAULT 1.0,
  department           TEXT NOT NULL DEFAULT '',
  class_id             UUID REFERENCES public.classes(id) ON DELETE SET NULL,
  class_name           TEXT NOT NULL DEFAULT '',
  subject_id           UUID REFERENCES public.subjects(id) ON DELETE SET NULL,
  subject_name         TEXT NOT NULL DEFAULT '',
  officer_user_id      UUID NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  officer_name         TEXT NOT NULL,
  category             TEXT NOT NULL CHECK (category IN ('nurseryPrimary', 'secondary', 'nightSchool', 'saturdaySchool')),
  week_number          INT NOT NULL CHECK (week_number BETWEEN 1 AND 14),
  cycle_number         INT NOT NULL DEFAULT 1,
  day_of_week          TEXT NOT NULL,
  assessment_date      DATE NOT NULL,
  is_absent            BOOLEAN NOT NULL DEFAULT FALSE,
  sub_scores           JSONB NOT NULL,
  notes                TEXT NOT NULL DEFAULT '',
  term_title           TEXT NOT NULL DEFAULT 'FIRST TERM 2026/2027',
  draft_type           TEXT NOT NULL DEFAULT 'manual' CHECK (draft_type IN ('manual', 'queued_offline')),
  started_at           TIMESTAMPTZ,
  completed_at         TIMESTAMPTZ,
  duration_seconds     INT NOT NULL DEFAULT 0,
  updated_at           TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

ALTER TABLE public.appraisal_drafts ADD COLUMN IF NOT EXISTS term_title TEXT NOT NULL DEFAULT 'FIRST TERM 2026/2027';
ALTER TABLE public.appraisal_drafts ADD COLUMN IF NOT EXISTS draft_type TEXT NOT NULL DEFAULT 'manual';
ALTER TABLE public.appraisal_drafts ADD COLUMN IF NOT EXISTS started_at TIMESTAMPTZ;
ALTER TABLE public.appraisal_drafts ADD COLUMN IF NOT EXISTS completed_at TIMESTAMPTZ;
ALTER TABLE public.appraisal_drafts ADD COLUMN IF NOT EXISTS duration_seconds INT NOT NULL DEFAULT 0;

-- 6. APPRAISAL AUDIT LOGS
CREATE TABLE IF NOT EXISTS public.appraisal_audit_logs (
  id            UUID PRIMARY KEY DEFAULT gen_random_uuid(),
  actor_user_id UUID REFERENCES auth.users(id) ON DELETE SET NULL,
  actor_name    TEXT NOT NULL,
  action        TEXT NOT NULL,
  entity_type   TEXT NOT NULL,
  entity_id     TEXT,
  details       JSONB NOT NULL DEFAULT '{}'::jsonb,
  created_at    TIMESTAMPTZ NOT NULL DEFAULT NOW()
);

CREATE INDEX IF NOT EXISTS idx_appraisal_audit_created ON public.appraisal_audit_logs(created_at DESC);

-- ============================================================================
-- TRIGGERS: TIMESTAMPS, OWNER PROTECTION & ASSESSMENT GUARDRAILS
-- ============================================================================

CREATE OR REPLACE FUNCTION public.appraisal_touch_updated_at()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := NOW();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_appraisal_roles_updated ON public.appraisal_user_roles;
CREATE TRIGGER trg_appraisal_roles_updated
  BEFORE UPDATE ON public.appraisal_user_roles
  FOR EACH ROW EXECUTE FUNCTION public.appraisal_touch_updated_at();

DROP TRIGGER IF EXISTS trg_appraisal_alloc_updated ON public.appraisal_allocations;
CREATE TRIGGER trg_appraisal_alloc_updated
  BEFORE UPDATE ON public.appraisal_allocations
  FOR EACH ROW EXECUTE FUNCTION public.appraisal_touch_updated_at();

DROP TRIGGER IF EXISTS trg_appraisal_config_updated ON public.appraisal_term_config;
CREATE TRIGGER trg_appraisal_config_updated
  BEFORE UPDATE ON public.appraisal_term_config
  FOR EACH ROW EXECUTE FUNCTION public.appraisal_touch_updated_at();

DROP TRIGGER IF EXISTS trg_appraisal_drafts_updated ON public.appraisal_drafts;
CREATE TRIGGER trg_appraisal_drafts_updated
  BEFORE UPDATE ON public.appraisal_drafts
  FOR EACH ROW EXECUTE FUNCTION public.appraisal_touch_updated_at();

-- Helper functions (SECURITY DEFINER)
CREATE OR REPLACE FUNCTION public.appraisal_is_active_user()
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.appraisal_user_roles r
    WHERE r.user_id = auth.uid()
      AND r.status = 'active'
  );
$$;

CREATE OR REPLACE FUNCTION public.appraisal_is_admin()
RETURNS BOOLEAN
LANGUAGE SQL
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.appraisal_user_roles r
    WHERE r.user_id = auth.uid()
      AND r.status = 'active'
      AND (r.app_role IN ('appraisal_super_admin', 'appraisal_admin') OR r.is_owner = TRUE)
  );
$$;

-- Owner & Self-Update Guardrails on `appraisal_user_roles`
CREATE OR REPLACE FUNCTION public.appraisal_guard_role_changes()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  caller_admin BOOLEAN;
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF OLD.is_owner = TRUE OR LOWER(TRIM(OLD.email)) = 'ifeanyiof360@gmail.com' THEN
      RAISE EXCEPTION 'Owner account is permanently protected from deletion.';
    END IF;
    RETURN OLD;
  END IF;

  IF OLD.is_owner = TRUE OR LOWER(TRIM(OLD.email)) = 'ifeanyiof360@gmail.com' THEN
    IF NEW.app_role <> 'appraisal_super_admin' OR NEW.status <> 'active' OR NEW.is_owner <> TRUE THEN
      RAISE EXCEPTION 'Owner account cannot be suspended or demoted.';
    END IF;
  END IF;

  caller_admin := public.appraisal_is_admin();
  IF auth.uid() IS NOT NULL AND NOT caller_admin THEN
    -- Regular users updating their own profile cannot edit full_name, role, duty_mode, status, or is_owner
    NEW.full_name := OLD.full_name;
    NEW.app_role := OLD.app_role;
    NEW.duty_mode := OLD.duty_mode;
    NEW.status := OLD.status;
    NEW.is_owner := OLD.is_owner;
    NEW.email := OLD.email;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_appraisal_guard_roles ON public.appraisal_user_roles;
CREATE TRIGGER trg_appraisal_guard_roles
  BEFORE UPDATE OR DELETE ON public.appraisal_user_roles
  FOR EACH ROW EXECUTE FUNCTION public.appraisal_guard_role_changes();

-- Block future-dated submissions and scores outside [0.0, 4.0]
CREATE OR REPLACE FUNCTION public.validate_appraisal_assessment_guardrails()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
DECLARE
  param_entry RECORD;
  elem JSONB;
  score_val NUMERIC;
BEGIN
  IF NEW.assessment_date > (NOW() AT TIME ZONE 'Africa/Lagos')::DATE THEN
    RAISE EXCEPTION 'Future-dated assessments are strictly blocked (date: %)', NEW.assessment_date;
  END IF;

  IF NOT NEW.is_absent THEN
    FOR param_entry IN SELECT * FROM jsonb_each(NEW.sub_scores) LOOP
      IF jsonb_typeof(param_entry.value) <> 'array' THEN
        RAISE EXCEPTION 'sub_scores entries must be JSON arrays';
      END IF;
      FOR elem IN SELECT * FROM jsonb_array_elements(param_entry.value) LOOP
        score_val := (elem #>> '{}')::NUMERIC;
        IF score_val < 0 OR score_val > 4 THEN
          RAISE EXCEPTION 'Sub-parameter score % is out of valid range [0.0, 4.0]', score_val;
        END IF;
      END LOOP;
    END LOOP;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_validate_appraisal_guardrails ON public.appraisal_assessments;
CREATE TRIGGER trg_validate_appraisal_guardrails
  BEFORE INSERT OR UPDATE ON public.appraisal_assessments
  FOR EACH ROW EXECUTE FUNCTION public.validate_appraisal_assessment_guardrails();

-- ============================================================================
-- ROW LEVEL SECURITY (RLS) POLICIES
-- ============================================================================

ALTER TABLE public.appraisal_user_roles ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.appraisal_term_config ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.appraisal_allocations ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.appraisal_assessments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.appraisal_drafts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.appraisal_audit_logs ENABLE ROW LEVEL SECURITY;

-- appraisal_user_roles
DROP POLICY IF EXISTS "appraisal_roles_select" ON public.appraisal_user_roles;
CREATE POLICY "appraisal_roles_select"
  ON public.appraisal_user_roles FOR SELECT
  USING (user_id = auth.uid() OR public.appraisal_is_admin());

DROP POLICY IF EXISTS "appraisal_roles_admin_insert" ON public.appraisal_user_roles;
CREATE POLICY "appraisal_roles_admin_insert"
  ON public.appraisal_user_roles FOR INSERT
  WITH CHECK (public.appraisal_is_admin());

DROP POLICY IF EXISTS "appraisal_roles_update" ON public.appraisal_user_roles;
CREATE POLICY "appraisal_roles_update"
  ON public.appraisal_user_roles FOR UPDATE
  USING ((user_id = auth.uid() AND status = 'active') OR public.appraisal_is_admin())
  WITH CHECK ((user_id = auth.uid() AND status = 'active') OR public.appraisal_is_admin());

DROP POLICY IF EXISTS "appraisal_roles_admin_delete" ON public.appraisal_user_roles;
CREATE POLICY "appraisal_roles_admin_delete"
  ON public.appraisal_user_roles FOR DELETE
  USING (public.appraisal_is_admin());

-- appraisal_term_config
DROP POLICY IF EXISTS "appraisal_config_read" ON public.appraisal_term_config;
CREATE POLICY "appraisal_config_read"
  ON public.appraisal_term_config FOR SELECT
  USING (public.appraisal_is_active_user());

DROP POLICY IF EXISTS "appraisal_config_admin_write" ON public.appraisal_term_config;
CREATE POLICY "appraisal_config_admin_write"
  ON public.appraisal_term_config FOR ALL
  USING (public.appraisal_is_admin())
  WITH CHECK (public.appraisal_is_admin());

-- appraisal_allocations
DROP POLICY IF EXISTS "appraisal_alloc_admin_all" ON public.appraisal_allocations;
CREATE POLICY "appraisal_alloc_admin_all"
  ON public.appraisal_allocations FOR ALL
  USING (public.appraisal_is_admin())
  WITH CHECK (public.appraisal_is_admin());

DROP POLICY IF EXISTS "appraisal_alloc_officer_select" ON public.appraisal_allocations;
CREATE POLICY "appraisal_alloc_officer_select"
  ON public.appraisal_allocations FOR SELECT
  USING (
    public.appraisal_is_active_user()
    AND (
      officer_user_id = auth.uid()
      OR UPPER(officer_name) = UPPER(
        COALESCE((SELECT full_name FROM public.appraisal_user_roles WHERE user_id = auth.uid()), '')
      )
    )
  );

-- appraisal_assessments
DROP POLICY IF EXISTS "appraisal_assess_admin_all" ON public.appraisal_assessments;
CREATE POLICY "appraisal_assess_admin_all"
  ON public.appraisal_assessments FOR ALL
  USING (public.appraisal_is_admin())
  WITH CHECK (public.appraisal_is_admin());

DROP POLICY IF EXISTS "appraisal_assess_officer_select" ON public.appraisal_assessments;
CREATE POLICY "appraisal_assess_officer_select"
  ON public.appraisal_assessments FOR SELECT
  USING (public.appraisal_is_active_user() AND officer_user_id = auth.uid());

DROP POLICY IF EXISTS "appraisal_assess_officer_insert" ON public.appraisal_assessments;
CREATE POLICY "appraisal_assess_officer_insert"
  ON public.appraisal_assessments FOR INSERT
  WITH CHECK (public.appraisal_is_active_user() AND officer_user_id = auth.uid());

DROP POLICY IF EXISTS "appraisal_assess_officer_update" ON public.appraisal_assessments;
CREATE POLICY "appraisal_assess_officer_update"
  ON public.appraisal_assessments FOR UPDATE
  USING (public.appraisal_is_active_user() AND officer_user_id = auth.uid())
  WITH CHECK (public.appraisal_is_active_user() AND officer_user_id = auth.uid());

-- appraisal_drafts
DROP POLICY IF EXISTS "appraisal_drafts_admin_select" ON public.appraisal_drafts;
CREATE POLICY "appraisal_drafts_admin_select"
  ON public.appraisal_drafts FOR SELECT
  USING (public.appraisal_is_admin());

DROP POLICY IF EXISTS "appraisal_drafts_officer_all" ON public.appraisal_drafts;
CREATE POLICY "appraisal_drafts_officer_all"
  ON public.appraisal_drafts FOR ALL
  USING (public.appraisal_is_active_user() AND officer_user_id = auth.uid())
  WITH CHECK (public.appraisal_is_active_user() AND officer_user_id = auth.uid());

-- appraisal_audit_logs
DROP POLICY IF EXISTS "appraisal_audit_admin_select" ON public.appraisal_audit_logs;
CREATE POLICY "appraisal_audit_admin_select"
  ON public.appraisal_audit_logs FOR SELECT
  USING (public.appraisal_is_admin());

DROP POLICY IF EXISTS "appraisal_audit_active_insert" ON public.appraisal_audit_logs;
CREATE POLICY "appraisal_audit_active_insert"
  ON public.appraisal_audit_logs FOR INSERT
  WITH CHECK (public.appraisal_is_active_user() AND actor_user_id = auth.uid());

-- Ensure authenticated Appraisal users can read shared school tables, and Admins can manage staff
GRANT SELECT ON public.staff TO authenticated;
GRANT INSERT, UPDATE, DELETE ON public.staff TO authenticated;
GRANT SELECT ON public.classes TO authenticated;
GRANT SELECT ON public.subjects TO authenticated;
GRANT SELECT ON public.academic_discipline_groups TO authenticated;
GRANT SELECT ON public.divisions TO authenticated;

DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public' AND c.relname = 'staff' AND c.relrowsecurity = TRUE
  ) THEN
    DROP POLICY IF EXISTS "appraisal_staff_select" ON public.staff;
    CREATE POLICY "appraisal_staff_select"
      ON public.staff FOR SELECT
      USING (public.appraisal_is_active_user());

    DROP POLICY IF EXISTS "appraisal_admin_staff_insert" ON public.staff;
    CREATE POLICY "appraisal_admin_staff_insert"
      ON public.staff FOR INSERT
      WITH CHECK (public.appraisal_is_admin());

    DROP POLICY IF EXISTS "appraisal_admin_staff_update" ON public.staff;
    CREATE POLICY "appraisal_admin_staff_update"
      ON public.staff FOR UPDATE
      USING (public.appraisal_is_admin())
      WITH CHECK (public.appraisal_is_admin());

    DROP POLICY IF EXISTS "appraisal_admin_staff_delete" ON public.staff;
    CREATE POLICY "appraisal_admin_staff_delete"
      ON public.staff FOR DELETE
      USING (public.appraisal_is_admin());
  END IF;
END $$;

-- ============================================================================
-- CONCLUDE TERM & CLEAR OLD TERM HISTORY (Deletes concluded history/drafts)
-- ============================================================================
CREATE OR REPLACE FUNCTION public.appraisal_conclude_term(
  p_new_term_title TEXT,
  p_new_term_start DATE
)
RETURNS VOID
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
BEGIN
  IF NOT public.appraisal_is_admin() THEN
    RAISE EXCEPTION 'Only active Appraisal Admins can conclude a term.';
  END IF;

  DELETE FROM public.appraisal_drafts;
  DELETE FROM public.appraisal_assessments;
  DELETE FROM public.appraisal_allocations;

  UPDATE public.appraisal_term_config
  SET term_title = TRIM(p_new_term_title),
      term_start_date = p_new_term_start,
      current_week = 1,
      current_cycle = 1
  WHERE id = 1;
END;
$$;

-- ============================================================================
-- REALTIME PUBLICATION
-- ============================================================================
DO $$
DECLARE
  tbl TEXT;
BEGIN
  FOREACH tbl IN ARRAY ARRAY[
    'appraisal_user_roles',
    'appraisal_term_config',
    'appraisal_allocations',
    'appraisal_assessments',
    'appraisal_drafts',
    'appraisal_audit_logs'
  ] LOOP
    IF NOT EXISTS (
      SELECT 1 FROM pg_publication_tables
      WHERE pubname = 'supabase_realtime'
        AND schemaname = 'public'
        AND tablename = tbl
    ) THEN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', tbl);
    END IF;
  END LOOP;
END $$;

-- ============================================================================
-- AUTO-PROVISION AUTH USERS INTO APPRAISAL (DEFAULT: appraisal_officer)
-- Any new user created in auth.users automatically becomes an appraisal_officer
-- regardless of roles in other apps, unless they are the owner.
-- ============================================================================
CREATE OR REPLACE FUNCTION public.appraisal_auto_provision_user()
RETURNS TRIGGER
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_name TEXT;
  v_is_owner BOOLEAN;
  v_role TEXT;
BEGIN
  v_is_owner := LOWER(TRIM(COALESCE(NEW.email, ''))) = 'ifeanyiof360@gmail.com';
  v_role := CASE WHEN v_is_owner THEN 'appraisal_super_admin' ELSE 'appraisal_officer' END;
  v_name := COALESCE(
    NULLIF(TRIM(NEW.raw_user_meta_data ->> 'full_name'), ''),
    NULLIF(TRIM(NEW.raw_user_meta_data ->> 'name'), ''),
    NULLIF(TRIM(SPLIT_PART(COALESCE(NEW.email, ''), '@', 1)), ''),
    'Directorate Officer'
  );

  INSERT INTO public.appraisal_user_roles (
    user_id, email, full_name, app_role, duty_mode, status, is_owner
  )
  VALUES (
    NEW.id,
    LOWER(TRIM(NEW.email)),
    v_name,
    v_role,
    CASE WHEN v_is_owner THEN 'control_room' ELSE 'class_assessment' END,
    'active',
    v_is_owner
  )
  ON CONFLICT (user_id) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_appraisal_auto_provision_user ON auth.users;
CREATE TRIGGER trg_appraisal_auto_provision_user
  AFTER INSERT ON auth.users
  FOR EACH ROW EXECUTE FUNCTION public.appraisal_auto_provision_user();

-- ============================================================================
-- TRANSFER EXISTING USERS TO APPRAISAL (ALL STANDARD appraisal_officer EXCEPT OWNER)
-- ============================================================================
INSERT INTO public.appraisal_user_roles (
  user_id, email, full_name, app_role, duty_mode, status, is_owner
)
SELECT
  v.user_id,
  v.email,
  v.full_name,
  CASE WHEN LOWER(TRIM(v.email)) = 'ifeanyiof360@gmail.com' THEN 'appraisal_super_admin' ELSE 'appraisal_officer' END,
  CASE WHEN LOWER(TRIM(v.email)) = 'ifeanyiof360@gmail.com' THEN 'control_room' ELSE 'class_assessment' END,
  'active',
  LOWER(TRIM(v.email)) = 'ifeanyiof360@gmail.com'
FROM (
  VALUES
    ('0d5ecbfe-0bae-4dff-9b5e-47bd480538ab'::uuid, 'jidruzo@gmail.com', 'Fanen'),
    ('d82655ef-dd76-45fa-b816-7f98c3f3d75c'::uuid, 'faithjohnson5599@gmail.com', 'Faith Johnson'),
    ('2cab30e8-c58d-45ca-ad59-5af41a45f540'::uuid, 'chisomenekwe1998@gmail.com', 'Chisom Enekwe'),
    ('c48583ff-ad03-421c-8eea-379f4d1be740'::uuid, 'chiamakaorizu04@gmail.com', 'Chiamaka Orizu'),
    ('ce8e54f6-0e14-4bc8-8d9b-5f0b31ccc2e6'::uuid, 'estherlight70@gmail.com', 'Nwaeze Esther'),
    ('38e06dc3-504f-4081-975d-afdd97c1bf79'::uuid, 'stanleyuwakwe69@gmail.com', 'Stanley Uwakwe'),
    ('3ac85c26-3781-428e-afa2-8c0134474e86'::uuid, 'uzoruzoma4@gmail.com', 'Uzor, Uzoma Evangeline'),
    ('291619f3-6301-483f-84b1-9d86e89cca8d'::uuid, 'ifeanyiof360@gmail.com', 'Granddaddy''s'),
    ('fc27b36d-0092-43b3-990e-73351d2afc05'::uuid, 'ifanyiof366@gmail.com', 'Ifeanyi Okeke'),
    ('7f2246c6-d667-4d07-895d-9ec065074526'::uuid, 'jasminecara587@gmail.com', 'Edidiong Dennis Etong'),
    ('1be6ff90-d3e2-4067-b11a-890eb52e1355'::uuid, 'priceless@gmail.com', 'Gift Atado'),
    ('06cd9044-849a-4318-96a6-3036cf98e773'::uuid, 'shamborgeofrey@gmail.com', 'Shambor Geofrey'),
    ('be880224-2a21-4d90-9eee-fa3a42b01685'::uuid, 'princeokanmee@gmail.com', 'Prince Okanmee')
) AS v(user_id, email, full_name)
INNER JOIN auth.users u ON u.id = v.user_id
ON CONFLICT (user_id) DO NOTHING;

-- Backfill ANY other existing auth.users not yet in appraisal_user_roles as appraisal_officer
INSERT INTO public.appraisal_user_roles (
  user_id, email, full_name, app_role, duty_mode, status, is_owner
)
SELECT
  u.id,
  LOWER(TRIM(u.email)),
  COALESCE(
    NULLIF(TRIM(u.raw_user_meta_data ->> 'full_name'), ''),
    NULLIF(TRIM(u.raw_user_meta_data ->> 'name'), ''),
    NULLIF(TRIM(SPLIT_PART(COALESCE(u.email, ''), '@', 1)), ''),
    'Directorate Officer'
  ),
  CASE WHEN LOWER(TRIM(u.email)) = 'ifeanyiof360@gmail.com' THEN 'appraisal_super_admin' ELSE 'appraisal_officer' END,
  CASE WHEN LOWER(TRIM(u.email)) = 'ifeanyiof360@gmail.com' THEN 'control_room' ELSE 'class_assessment' END,
  'active',
  LOWER(TRIM(u.email)) = 'ifeanyiof360@gmail.com'
FROM auth.users u
WHERE u.email IS NOT NULL
ON CONFLICT (user_id) DO NOTHING;

-- Ensure owner is always appraisal_super_admin
UPDATE public.appraisal_user_roles
SET app_role = 'appraisal_super_admin',
    duty_mode = 'control_room',
    status = 'active',
    is_owner = TRUE
WHERE LOWER(TRIM(email)) = 'ifeanyiof360@gmail.com';

-- Tag assessment submission method ('app' vs 'excel_upload') in History
ALTER TABLE public.appraisal_assessments
  ADD COLUMN IF NOT EXISTS submission_method TEXT DEFAULT 'app';

-- Officer residency ('On School' = TRUE eligible for Night, 'Off School' = FALSE Saturday priority)
ALTER TABLE public.appraisal_user_roles
  ADD COLUMN IF NOT EXISTS is_resident BOOLEAN NOT NULL DEFAULT FALSE;

-- Directorate Leadership flag (TRUE = excluded from Weekday, Saturday, Night allocations & Excel officer dropdowns)
ALTER TABLE public.appraisal_user_roles
  ADD COLUMN IF NOT EXISTS is_leadership BOOLEAN NOT NULL DEFAULT FALSE;

-- Centralized Allocation Engine Configuration JSONB (Total Weeks, Active Days, CBT Day(s), Saturday ALL Weeks, Capacities)
ALTER TABLE public.appraisal_term_config
  ADD COLUMN IF NOT EXISTS allocation_config JSONB NOT NULL DEFAULT '{}'::jsonb;

-- Teacher Night Code, Day of Night Class & explicit Assessable Teacher flag on shared `public.staff`
ALTER TABLE public.staff
  ADD COLUMN IF NOT EXISTS night_code TEXT NOT NULL DEFAULT '';
ALTER TABLE public.staff
  ADD COLUMN IF NOT EXISTS night_class_day TEXT NOT NULL DEFAULT '';
ALTER TABLE public.staff
  ADD COLUMN IF NOT EXISTS is_assessable_teacher BOOLEAN;

-- Manual pin flag for round-trip allocation preservation during rebalance
ALTER TABLE public.appraisal_allocations
  ADD COLUMN IF NOT EXISTS is_manually_pinned BOOLEAN NOT NULL DEFAULT FALSE;

-- ============================================================================
-- FEATURE 1: SNAPSHOT COLUMNS & ATOMIC ADMIN CONSENT DELETE/RETENTION RPCs
-- Ensures "Delete Teacher Only (Keep Records)" never triggers CASCADE DELETE.
-- ============================================================================
ALTER TABLE public.appraisal_assessments
  ADD COLUMN IF NOT EXISTS teacher_name_snapshot TEXT NOT NULL DEFAULT '';
ALTER TABLE public.appraisal_assessments
  ADD COLUMN IF NOT EXISTS teacher_code_snapshot TEXT NOT NULL DEFAULT '';

ALTER TABLE public.appraisal_drafts
  ADD COLUMN IF NOT EXISTS teacher_name_snapshot TEXT NOT NULL DEFAULT '';
ALTER TABLE public.appraisal_drafts
  ADD COLUMN IF NOT EXISTS teacher_code_snapshot TEXT NOT NULL DEFAULT '';

-- Backfill any existing rows with clean snapshots
UPDATE public.appraisal_assessments
SET
  teacher_name_snapshot = COALESCE(
    NULLIF(TRIM(matched_teacher_name), ''),
    NULLIF(TRIM(entered_teacher_name), ''),
    ''
  ),
  teacher_code_snapshot = COALESCE(NULLIF(TRIM(staff_code), ''), '')
WHERE TRIM(teacher_name_snapshot) = '' OR TRIM(teacher_code_snapshot) = '';

UPDATE public.appraisal_drafts
SET
  teacher_name_snapshot = COALESCE(
    NULLIF(TRIM(matched_teacher_name), ''),
    NULLIF(TRIM(entered_teacher_name), ''),
    ''
  ),
  teacher_code_snapshot = COALESCE(NULLIF(TRIM(staff_code), ''), '')
WHERE TRIM(teacher_name_snapshot) = '' OR TRIM(teacher_code_snapshot) = '';

CREATE OR REPLACE FUNCTION public.appraisal_sync_teacher_snapshot()
RETURNS TRIGGER
LANGUAGE plpgsql
AS $$
BEGIN
  IF TRIM(COALESCE(NEW.teacher_name_snapshot, '')) = '' THEN
    NEW.teacher_name_snapshot := COALESCE(
      NULLIF(TRIM(NEW.matched_teacher_name), ''),
      NULLIF(TRIM(NEW.entered_teacher_name), ''),
      ''
    );
  END IF;
  IF TRIM(COALESCE(NEW.teacher_code_snapshot, '')) = '' THEN
    NEW.teacher_code_snapshot := COALESCE(TRIM(NEW.staff_code), '');
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_appraisal_assess_snapshot ON public.appraisal_assessments;
CREATE TRIGGER trg_appraisal_assess_snapshot
  BEFORE INSERT OR UPDATE ON public.appraisal_assessments
  FOR EACH ROW EXECUTE FUNCTION public.appraisal_sync_teacher_snapshot();

DROP TRIGGER IF EXISTS trg_appraisal_drafts_snapshot ON public.appraisal_drafts;
CREATE TRIGGER trg_appraisal_drafts_snapshot
  BEFORE INSERT OR UPDATE ON public.appraisal_drafts
  FOR EACH ROW EXECUTE FUNCTION public.appraisal_sync_teacher_snapshot();

-- Permanent Admin Staff Delete RPC (preserves all historical assessment & compliance records)
CREATE OR REPLACE FUNCTION public.appraisal_force_delete_staff(p_staff_ids UUID[])
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_deleted INT := 0;
  v_fk RECORD;
BEGIN
  IF NOT public.appraisal_is_admin() THEN
    RAISE EXCEPTION 'Only Appraisal Admins can permanently delete staff.';
  END IF;

  IF p_staff_ids IS NULL OR array_length(p_staff_ids, 1) IS NULL THEN
    RETURN 0;
  END IF;

  -- Snapshot columns + preservation trigger backfill before delete so kept records remain self-contained
  UPDATE public.appraisal_assessments a
  SET
    teacher_name_snapshot = COALESCE(
      NULLIF(TRIM(a.teacher_name_snapshot), ''),
      NULLIF(TRIM(a.matched_teacher_name), ''),
      NULLIF(TRIM(a.entered_teacher_name), ''),
      s.name,
      ''
    ),
    teacher_code_snapshot = COALESCE(
      NULLIF(TRIM(a.teacher_code_snapshot), ''),
      NULLIF(TRIM(a.staff_code), ''),
      s.staff_code,
      ''
    )
  FROM public.staff s
  WHERE a.staff_id = s.id
    AND a.staff_id = ANY(p_staff_ids);

  UPDATE public.appraisal_drafts d
  SET
    teacher_name_snapshot = COALESCE(
      NULLIF(TRIM(d.teacher_name_snapshot), ''),
      NULLIF(TRIM(d.matched_teacher_name), ''),
      NULLIF(TRIM(d.entered_teacher_name), ''),
      s.name,
      ''
    ),
    teacher_code_snapshot = COALESCE(
      NULLIF(TRIM(d.teacher_code_snapshot), ''),
      NULLIF(TRIM(d.staff_code), ''),
      s.staff_code,
      ''
    )
  FROM public.staff s
  WHERE d.staff_id = s.id
    AND d.staff_id = ANY(p_staff_ids);

  -- Nullify any nullable FK column pointing to public.staff(id) so history rows stay intact
  FOR v_fk IN
    SELECT
      tc.table_schema,
      tc.table_name,
      kcu.column_name
    FROM information_schema.table_constraints tc
    JOIN information_schema.key_column_usage kcu
      ON tc.constraint_name = kcu.constraint_name
     AND tc.table_schema = kcu.table_schema
    JOIN information_schema.constraint_column_usage ccu
      ON ccu.constraint_name = tc.constraint_name
     AND ccu.table_schema = tc.table_schema
    JOIN information_schema.columns col
      ON col.table_schema = tc.table_schema
     AND col.table_name = tc.table_name
     AND col.column_name = kcu.column_name
    WHERE tc.constraint_type = 'FOREIGN KEY'
      AND ccu.table_schema = 'public'
      AND ccu.table_name = 'staff'
      AND ccu.column_name = 'id'
      AND col.is_nullable = 'YES'
  LOOP
    EXECUTE format(
      'UPDATE %I.%I SET %I = NULL WHERE %I = ANY($1)',
      v_fk.table_schema, v_fk.table_name, v_fk.column_name, v_fk.column_name
    ) USING p_staff_ids;
  END LOOP;

  -- Bypass shared governance DELETE block triggers during explicit permanent Admin delete
  ALTER TABLE public.staff DISABLE TRIGGER USER;
  BEGIN
    DELETE FROM public.staff WHERE id = ANY(p_staff_ids);
    GET DIAGNOSTICS v_deleted = ROW_COUNT;
    ALTER TABLE public.staff ENABLE TRIGGER USER;
  EXCEPTION WHEN OTHERS THEN
    ALTER TABLE public.staff ENABLE TRIGGER USER;
    RAISE;
  END;

  RETURN v_deleted;
END;
$$;

-- Atomically remove old teacher records on confirmed teacher replacement
CREATE OR REPLACE FUNCTION public.appraisal_remove_teacher_old_records(
  p_assessment_ids TEXT[] DEFAULT '{}',
  p_draft_ids TEXT[] DEFAULT '{}'
)
RETURNS INT
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_deleted INT := 0;
  v_cnt INT := 0;
BEGIN
  IF NOT public.appraisal_is_admin() THEN
    RAISE EXCEPTION 'Only Appraisal Admins can remove teacher appraisal records.';
  END IF;

  IF p_assessment_ids IS NOT NULL AND array_length(p_assessment_ids, 1) IS NOT NULL THEN
    DELETE FROM public.appraisal_assessments WHERE id = ANY(p_assessment_ids);
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    v_deleted := v_deleted + v_cnt;
  END IF;

  IF p_draft_ids IS NOT NULL AND array_length(p_draft_ids, 1) IS NOT NULL THEN
    DELETE FROM public.appraisal_drafts WHERE id = ANY(p_draft_ids);
  END IF;

  RETURN v_deleted;
END;
$$;

-- Atomic consent-driven bulk/single delete: deletes consented histories AND
-- removes staff rows cleanly while preserving kept records with intact snapshots.
CREATE OR REPLACE FUNCTION public.appraisal_delete_staff_with_consent(
  p_delete_staff_ids UUID[],
  p_delete_record_staff_ids UUID[] DEFAULT '{}',
  p_delete_assessment_ids TEXT[] DEFAULT '{}',
  p_delete_draft_ids TEXT[] DEFAULT '{}'
)
RETURNS JSONB
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_deleted_staff INT := 0;
  v_deleted_records INT := 0;
  v_cnt INT := 0;
BEGIN
  IF NOT public.appraisal_is_admin() THEN
    RAISE EXCEPTION 'Only Appraisal Admins can delete teachers and appraisal records.';
  END IF;

  IF p_delete_assessment_ids IS NOT NULL AND array_length(p_delete_assessment_ids, 1) IS NOT NULL THEN
    DELETE FROM public.appraisal_assessments WHERE id = ANY(p_delete_assessment_ids);
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    v_deleted_records := v_deleted_records + v_cnt;
  END IF;

  IF p_delete_record_staff_ids IS NOT NULL AND array_length(p_delete_record_staff_ids, 1) IS NOT NULL THEN
    DELETE FROM public.appraisal_assessments WHERE staff_id = ANY(p_delete_record_staff_ids);
    GET DIAGNOSTICS v_cnt = ROW_COUNT;
    v_deleted_records := v_deleted_records + v_cnt;

    DELETE FROM public.appraisal_drafts WHERE staff_id = ANY(p_delete_record_staff_ids);
  END IF;

  IF p_delete_draft_ids IS NOT NULL AND array_length(p_delete_draft_ids, 1) IS NOT NULL THEN
    DELETE FROM public.appraisal_drafts WHERE id = ANY(p_delete_draft_ids);
  END IF;

  IF p_delete_staff_ids IS NOT NULL AND array_length(p_delete_staff_ids, 1) IS NOT NULL THEN
    v_deleted_staff := public.appraisal_force_delete_staff(p_delete_staff_ids);
  END IF;

  RETURN jsonb_build_object(
    'deleted_staff', v_deleted_staff,
    'deleted_records', v_deleted_records
  );
END;
$$;

-- =============================================================================
-- 7. ADMIN-ONLY MISSED ASSESSMENT MERCY UNLOCKS (48-HOUR / 2-DAY REOPEN WINDOW)
-- =============================================================================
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

CREATE INDEX IF NOT EXISTS idx_mercy_unlocks_lookup
  ON public.assessment_mercy_unlocks (officer_id, assessment_date, expires_at);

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
