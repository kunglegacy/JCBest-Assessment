-- Enable Admins to manage (update / resolve / save for later / delete)
-- manual-teacher review items stored in `public.appraisal_drafts`.
ALTER TABLE public.appraisal_drafts ADD COLUMN IF NOT EXISTS assessment_context TEXT NOT NULL DEFAULT 'class_assessment';
ALTER TABLE public.appraisal_drafts ADD COLUMN IF NOT EXISTS photo_attachments JSONB NOT NULL DEFAULT '[]'::jsonb;
ALTER TABLE public.appraisal_drafts ADD COLUMN IF NOT EXISTS teacher_name_snapshot TEXT NOT NULL DEFAULT '';
ALTER TABLE public.appraisal_drafts ADD COLUMN IF NOT EXISTS teacher_code_snapshot TEXT NOT NULL DEFAULT '';

DROP POLICY IF EXISTS "appraisal_drafts_admin_select" ON public.appraisal_drafts;
DROP POLICY IF EXISTS "appraisal_drafts_admin_all" ON public.appraisal_drafts;
CREATE POLICY "appraisal_drafts_admin_all"
  ON public.appraisal_drafts FOR ALL
  USING (public.appraisal_is_admin())
  WITH CHECK (public.appraisal_is_admin());
