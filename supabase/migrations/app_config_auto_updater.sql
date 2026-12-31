-- =============================================================================
-- Remote In-App Auto-Updater Configuration (`public.app_config`)
-- Used by JC-BEST Appraisal (Flutter Android) to toggle and serve GitHub Release
-- APK updates remotely without republishing the app.
-- =============================================================================

create table if not exists public.app_config (
  id text primary key default 'appraisal_android',
  latest_version text not null default '2.0.0',
  version_code integer not null default 4,
  allow_download boolean not null default false,
  force_update boolean not null default false,
  apk_url text not null default '',
  release_notes text not null default '',
  updated_at timestamptz not null default now(),
  updated_by uuid null references auth.users(id) on delete set null
);

alter table public.app_config enable row level security;

-- Everyone (including before login) can read update config
drop policy if exists "app_config_read_all" on public.app_config;
create policy "app_config_read_all"
  on public.app_config
  for select
  using (true);

-- Only authenticated active admins / owner can update config
drop policy if exists "app_config_admin_write" on public.app_config;
create policy "app_config_admin_write"
  on public.app_config
  for all
  to authenticated
  using (
    exists (
      select 1 from public.appraisal_user_roles r
      where r.user_id = auth.uid()
        and r.status = 'active'
        and (r.is_owner = true or r.app_role = 'appraisal_super_admin')
    )
    or exists (
      select 1 from public.user_roles u
      where u.user_id = auth.uid()
        and (u.is_owner = true or u.is_founder = true or u.role = 'super_admin')
    )
  )
  with check (
    exists (
      select 1 from public.appraisal_user_roles r
      where r.user_id = auth.uid()
        and r.status = 'active'
        and (r.is_owner = true or r.app_role = 'appraisal_super_admin')
    )
    or exists (
      select 1 from public.user_roles u
      where u.user_id = auth.uid()
        and (u.is_owner = true or u.is_founder = true or u.role = 'super_admin')
    )
  );

-- Seed default row safely
insert into public.app_config (
  id,
  latest_version,
  version_code,
  allow_download,
  force_update,
  apk_url,
  release_notes
)
values (
  'appraisal_android',
  '2.0.1',
  5,
  false,
  false,
  '',
  '- Initial auto-updater configuration ready.'
),
(
  'compliance_android',
  '1.1',
  2,
  false,
  false,
  '',
  '- Initial auto-updater configuration ready.'
)
on conflict (id) do nothing;
