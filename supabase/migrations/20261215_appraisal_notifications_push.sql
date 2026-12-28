-- Ensure public.notifications supports Appraisal offline-to-online push sync cleanly
DO $$
BEGIN
  IF EXISTS (
    SELECT 1 FROM information_schema.tables
    WHERE table_schema = 'public' AND table_name = 'notifications'
  ) THEN
    CREATE INDEX IF NOT EXISTS idx_notifications_appraisal_type_created
      ON public.notifications (type, created_at DESC);
  END IF;
END $$;
