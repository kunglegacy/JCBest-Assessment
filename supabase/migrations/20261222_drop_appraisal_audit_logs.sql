-- =============================================================================
-- Migration: 20261222_drop_appraisal_audit_logs.sql
-- Purpose: Remove unused `public.appraisal_audit_logs` table cleanly.
-- =============================================================================

DROP TABLE IF EXISTS public.appraisal_audit_logs CASCADE;
