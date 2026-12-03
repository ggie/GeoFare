-- GeoFare database schema migration
-- Location: GeoFare/db-schema/001_initial_schema.sql
-- Target: Supabase PostgreSQL
--
-- IMPORTANT:
-- 1. Run this migration against the intended Supabase project.
-- 2. This migration creates schema objects; it does not truncate, drop, or reseed data.
-- 3. The source schema inventory did not specify every FK/default/check constraint.
--    Relationships below follow the column names and GeoFare's documented data model.
-- 4. Review the FK delete actions and policy notes before applying to a production DB.

begin;

-- Required for gen_random_uuid() on standard Supabase PostgreSQL installations.
create extension if not exists pgcrypto;

-- ---------------------------------------------------------------------------
-- ENUM TYPES
-- ---------------------------------------------------------------------------
do $$ begin
  create type public.app_role as enum ('commuter', 'rider', 'admin');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.verification_status as enum ('Pending', 'Verified', 'Rejected', 'Suspended');
exception when duplicate_object then null; end $$;

do $$ begin
  create type public.report_status as enum ('New', 'Under Review', 'Resolved', 'Dismissed');
exception when duplicate_object then null; end $$;

-- ---------------------------------------------------------------------------
-- ADMIN HELPER
-- SECURITY DEFINER avoids recursive RLS evaluation when policies inspect profiles.
-- The function only returns true for the currently authenticated active admin.
-- ---------------------------------------------------------------------------
create or replace function public.is_admin()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1
    from public.profiles p
    where p.id = auth.uid()
      and p.role = 'admin'::public.app_role
      and lower(coalesce(p.status, 'active')) = 'active'
  );
$$;

revoke all on function public.is_admin() from public;
grant execute on function public.is_admin() to authenticated;

-- ---------------------------------------------------------------------------
-- TABLES
-- ---------------------------------------------------------------------------
create table if not exists public.profiles (
  id uuid primary key references auth.users(id) on delete cascade,
  full_name text not null,
  email text,
  role public.app_role not null default 'commuter',
  contact_number text,
  address text,
  status text not null default 'active',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create table if not exists public.rider_profiles (
  id uuid primary key default gen_random_uuid(),
  profile_id uuid not null unique references public.profiles(id) on delete restrict,
  public_id text not null unique,
  public_name text not null,
  business_permit_reference text,
  service_area text,
  verification_status public.verification_status not null default 'Pending',
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  full_name text,
  ally_group text,
  plate_number text,
  address text,
  license_no text,
  license_expiry text,
  or_cr_name text,
  make text,
  contact_no text,
  remarks text,
  source_no text,
  source_association text,
  qr_token uuid,
  average_rating numeric
);

create table if not exists public.rider_verifications (
  id uuid primary key default gen_random_uuid(),
  rider_id uuid not null references public.rider_profiles(id) on delete cascade,
  reviewed_by uuid references public.profiles(id) on delete set null,
  status public.verification_status not null,
  review_note text,
  reviewed_at timestamptz,
  created_at timestamptz not null default now()
);

create table if not exists public.fare_matrix_versions (
  id uuid primary key default gen_random_uuid(),
  version_code text not null,
  minimum_distance numeric not null,
  maximum_distance numeric not null,
  regular_fare numeric not null,
  discounted_fare numeric not null,
  effective_from timestamptz,
  effective_until timestamptz,
  status text not null default 'draft',
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint fare_matrix_distance_range_check
    check (minimum_distance >= 0 and maximum_distance >= minimum_distance),
  constraint fare_matrix_fares_nonnegative_check
    check (regular_fare >= 0 and discounted_fare >= 0),
  constraint fare_matrix_effective_range_check
    check (effective_until is null or effective_from is null or effective_until > effective_from)
);

create table if not exists public.fare_calculations (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete restrict,
  pickup text not null,
  dropoff text not null,
  pickup_lat numeric not null,
  pickup_lng numeric not null,
  dropoff_lat numeric not null,
  dropoff_lng numeric not null,
  distance_km numeric not null,
  regular_fare numeric not null,
  discounted_fare numeric not null,
  fare_matrix_version uuid references public.fare_matrix_versions(id) on delete set null,
  routing_provider text not null,
  calculated_at timestamptz not null default now(),
  "timestamp" timestamptz,
  constraint fare_calculations_distance_nonnegative_check check (distance_km >= 0),
  constraint fare_calculations_fares_nonnegative_check
    check (regular_fare >= 0 and discounted_fare >= 0),
  constraint fare_calculations_pickup_lat_check check (pickup_lat between -90 and 90),
  constraint fare_calculations_dropoff_lat_check check (dropoff_lat between -90 and 90),
  constraint fare_calculations_pickup_lng_check check (pickup_lng between -180 and 180),
  constraint fare_calculations_dropoff_lng_check check (dropoff_lng between -180 and 180)
);

create table if not exists public.ratings (
  id uuid primary key default gen_random_uuid(),
  commuter_id uuid not null references public.profiles(id) on delete restrict,
  rider_id uuid not null references public.rider_profiles(id) on delete restrict,
  professionalism int2 not null,
  safety int2 not null,
  punctuality int2 not null,
  service_quality int2 not null,
  comment text,
  trip_reference text,
  created_at timestamptz not null default now(),
  constraint ratings_score_range_check check (
    professionalism between 1 and 5 and
    safety between 1 and 5 and
    punctuality between 1 and 5 and
    service_quality between 1 and 5
  )
);

create table if not exists public.incidents (
  id uuid primary key default gen_random_uuid(),
  reference_no text not null unique,
  complainant_id uuid not null references public.profiles(id) on delete restrict,
  rider_reference text,
  category text not null,
  incident_datetime timestamptz not null,
  location_text text,
  description text not null,
  status public.report_status not null default 'New',
  administrative_note text,
  resolved_at timestamptz,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  reporter_user_id uuid references public.profiles(id) on delete set null
);

create table if not exists public.audit_logs (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete restrict,
  action text not null,
  target_type text,
  target_id text,
  previous_value jsonb,
  new_value jsonb,
  created_at timestamptz not null default now(),
  actor_id uuid references public.profiles(id) on delete set null
);

create table if not exists public.safety_alerts (
  id uuid primary key default gen_random_uuid(),
  user_id uuid references public.profiles(id) on delete cascade,
  title text not null,
  message text not null,
  severity text not null,
  is_read boolean not null default false,
  created_at timestamptz not null default now(),
  status text not null default 'New',
  updated_at timestamptz not null default now(),
  reference_no text
);

create table if not exists public.privacy_consents (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references public.profiles(id) on delete cascade,
  policy_version text not null,
  accepted_at timestamptz not null default now()
);

create table if not exists public.fare_matrix_resolutions (
  id uuid primary key default gen_random_uuid(),
  fare_matrix_id uuid not null references public.fare_matrix_versions(id) on delete cascade,
  resolution_title text not null,
  description text not null,
  document_path text not null,
  version_code text,
  created_by uuid references public.profiles(id) on delete set null,
  created_at timestamptz not null default now()
);

-- ---------------------------------------------------------------------------
-- INDEXES
-- ---------------------------------------------------------------------------
create index if not exists idx_rider_profiles_profile_id on public.rider_profiles(profile_id);
create index if not exists idx_rider_profiles_verification_status on public.rider_profiles(verification_status);
create index if not exists idx_rider_profiles_plate_number on public.rider_profiles(plate_number);
create index if not exists idx_rider_verifications_rider_id on public.rider_verifications(rider_id);
create index if not exists idx_rider_verifications_status on public.rider_verifications(status);
create index if not exists idx_fare_matrix_versions_status_effective on public.fare_matrix_versions(status, effective_from, effective_until);
create index if not exists idx_fare_calculations_user_calculated on public.fare_calculations(user_id, calculated_at desc);
create index if not exists idx_ratings_rider_created on public.ratings(rider_id, created_at desc);
create index if not exists idx_ratings_commuter_created on public.ratings(commuter_id, created_at desc);
create index if not exists idx_incidents_complainant_created on public.incidents(complainant_id, created_at desc);
create index if not exists idx_incidents_reporter_created on public.incidents(reporter_user_id, created_at desc);
create index if not exists idx_incidents_status on public.incidents(status);
create index if not exists idx_audit_logs_created on public.audit_logs(created_at desc);
create index if not exists idx_audit_logs_user_created on public.audit_logs(user_id, created_at desc);
create index if not exists idx_safety_alerts_user_created on public.safety_alerts(user_id, created_at desc);
create index if not exists idx_privacy_consents_user on public.privacy_consents(user_id);
create index if not exists idx_fare_matrix_resolutions_matrix on public.fare_matrix_resolutions(fare_matrix_id);

-- ---------------------------------------------------------------------------
-- ROW LEVEL SECURITY
-- ---------------------------------------------------------------------------
alter table public.profiles enable row level security;
alter table public.rider_profiles enable row level security;
alter table public.rider_verifications enable row level security;
alter table public.fare_matrix_versions enable row level security;
alter table public.fare_calculations enable row level security;
alter table public.ratings enable row level security;
alter table public.incidents enable row level security;
alter table public.audit_logs enable row level security;
alter table public.safety_alerts enable row level security;
alter table public.privacy_consents enable row level security;
alter table public.fare_matrix_resolutions enable row level security;

-- Profiles
drop policy if exists profiles_select_authenticated on public.profiles;
create policy profiles_select_authenticated on public.profiles
for select to authenticated
using (id = auth.uid() or public.is_admin());

drop policy if exists profiles_insert_own on public.profiles;
create policy profiles_insert_own on public.profiles
for insert to authenticated
with check (id = auth.uid());

drop policy if exists profiles_update_own_or_admin on public.profiles;
create policy profiles_update_own_or_admin on public.profiles
for update to authenticated
using (id = auth.uid() or public.is_admin())
with check (id = auth.uid() or public.is_admin());

drop policy if exists profiles_delete_admin on public.profiles;
create policy profiles_delete_admin on public.profiles
for delete to authenticated
using (public.is_admin());

-- Rider profiles
drop policy if exists rider_profiles_select on public.rider_profiles;
create policy rider_profiles_select on public.rider_profiles
for select to authenticated
using (profile_id = auth.uid() or public.is_admin());

drop policy if exists rider_profiles_insert on public.rider_profiles;
create policy rider_profiles_insert on public.rider_profiles
for insert to authenticated
with check (profile_id = auth.uid() or public.is_admin());

drop policy if exists rider_profiles_update on public.rider_profiles;
create policy rider_profiles_update on public.rider_profiles
for update to authenticated
using (profile_id = auth.uid() or public.is_admin())
with check (profile_id = auth.uid() or public.is_admin());

drop policy if exists rider_profiles_delete on public.rider_profiles;
create policy rider_profiles_delete on public.rider_profiles
for delete to authenticated
using (public.is_admin());

drop policy if exists public_verified_rider_qr on public.rider_profiles;
create policy public_verified_rider_qr on public.rider_profiles
for select to anon, authenticated
using (verification_status = 'Verified'::public.verification_status);

-- Verification history
drop policy if exists rider_verifications_select on public.rider_verifications;
create policy rider_verifications_select on public.rider_verifications
for select to authenticated
using (
  public.is_admin() or exists (
    select 1 from public.rider_profiles r
    where r.id = rider_verifications.rider_id and r.profile_id = auth.uid()
  )
);

drop policy if exists rider_verifications_insert on public.rider_verifications;
create policy rider_verifications_insert on public.rider_verifications
for insert to authenticated
with check (
  public.is_admin() or exists (
    select 1 from public.rider_profiles r
    where r.id = rider_verifications.rider_id and r.profile_id = auth.uid()
  )
);

drop policy if exists rider_verifications_update_admin on public.rider_verifications;
create policy rider_verifications_update_admin on public.rider_verifications
for update to authenticated
using (public.is_admin())
with check (public.is_admin());

-- Fare matrix
drop policy if exists fare_matrix_select on public.fare_matrix_versions;
create policy fare_matrix_select on public.fare_matrix_versions
for select to authenticated
using (status = 'active' or public.is_admin());

drop policy if exists fare_matrix_insert_admin on public.fare_matrix_versions;
create policy fare_matrix_insert_admin on public.fare_matrix_versions
for insert to authenticated with check (public.is_admin());

drop policy if exists fare_matrix_update_admin on public.fare_matrix_versions;
create policy fare_matrix_update_admin on public.fare_matrix_versions
for update to authenticated
using (public.is_admin()) with check (public.is_admin());

drop policy if exists fare_matrix_delete_admin on public.fare_matrix_versions;
create policy fare_matrix_delete_admin on public.fare_matrix_versions
for delete to authenticated using (public.is_admin());

-- Fare calculations
drop policy if exists fare_calculations_select on public.fare_calculations;
create policy fare_calculations_select on public.fare_calculations
for select to authenticated
using (user_id = auth.uid() or public.is_admin());

drop policy if exists fare_calculations_insert on public.fare_calculations;
create policy fare_calculations_insert on public.fare_calculations
for insert to authenticated with check (user_id = auth.uid());

drop policy if exists fare_calculations_delete on public.fare_calculations;
create policy fare_calculations_delete on public.fare_calculations
for delete to authenticated using (user_id = auth.uid() or public.is_admin());

-- Ratings
drop policy if exists ratings_select on public.ratings;
create policy ratings_select on public.ratings
for select to authenticated using (auth.uid() is not null);

drop policy if exists ratings_insert on public.ratings;
create policy ratings_insert on public.ratings
for insert to authenticated
with check (
  commuter_id = auth.uid()
  and exists (
    select 1 from public.profiles p
    where p.id = auth.uid()
      and p.role = 'commuter'::public.app_role
      and p.status = 'active'
  )
  and exists (
    select 1 from public.rider_profiles r
    where r.id = ratings.rider_id
      and r.verification_status = 'Verified'::public.verification_status
  )
);

drop policy if exists ratings_update_admin on public.ratings;
create policy ratings_update_admin on public.ratings
for update to authenticated
using (public.is_admin()) with check (public.is_admin());

drop policy if exists ratings_delete_admin on public.ratings;
create policy ratings_delete_admin on public.ratings
for delete to authenticated using (public.is_admin());

drop policy if exists ratings_update_own_verified_commuter on public.ratings;
create policy ratings_update_own_verified_commuter on public.ratings
for update to authenticated
using (
  commuter_id = auth.uid()
  and created_at <= now() - interval '12 hours'
  and exists (
    select 1 from public.profiles p
    where p.id = auth.uid()
      and p.role = 'commuter'::public.app_role
      and lower(coalesce(p.status, 'active')) = 'active'
  )
)
with check (
  commuter_id = auth.uid()
  and exists (
    select 1 from public.profiles p
    where p.id = auth.uid()
      and p.role = 'commuter'::public.app_role
      and lower(coalesce(p.status, 'active')) = 'active'
  )
  and exists (
    select 1 from public.rider_profiles rp
    where rp.id = ratings.rider_id
      and lower(rp.verification_status::text) = 'verified'
  )
);

-- Incidents: submitter, admin, and the referenced rider may read according to source rules.
drop policy if exists incidents_update_admin on public.incidents;
create policy incidents_update_admin on public.incidents
for update to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists incidents_delete_admin on public.incidents;
create policy incidents_delete_admin on public.incidents
for delete to authenticated using (public.is_admin());

drop policy if exists incidents_insert on public.incidents;
create policy incidents_insert on public.incidents
for insert to authenticated
with check (
  complainant_id = auth.uid()
  and exists (
    select 1 from public.profiles p
    where p.id = auth.uid()
      and p.role = 'commuter'::public.app_role
      and p.status = 'active'
  )
);

drop policy if exists incidents_select on public.incidents;
create policy incidents_select on public.incidents
for select to authenticated
using (
  complainant_id = auth.uid()
  or public.is_admin()
  or exists (
    select 1
    from public.rider_profiles rp
    where rp.profile_id = auth.uid()
      and (
        (nullif(trim(rp.public_id), '') is not null
          and lower(trim(incidents.rider_reference)) = lower(trim(rp.public_id)))
        or
        (nullif(trim(rp.plate_number), '') is not null
          and regexp_replace(upper(coalesce(incidents.rider_reference, '')), '[^A-Z0-9]', '', 'g')
            = regexp_replace(upper(coalesce(rp.plate_number, '')), '[^A-Z0-9]', '', 'g'))
      )
  )
);

-- Compatibility policies for records created through the GeoFare report form.
drop policy if exists "Users insert own GeoFare reports" on public.incidents;
create policy "Users insert own GeoFare reports" on public.incidents
for insert to authenticated with check (reporter_user_id = auth.uid());

drop policy if exists "Users read own GeoFare reports" on public.incidents;
create policy "Users read own GeoFare reports" on public.incidents
for select to authenticated using (reporter_user_id = auth.uid());

drop policy if exists "Admins read all GeoFare reports" on public.incidents;
create policy "Admins read all GeoFare reports" on public.incidents
for select to authenticated using (public.is_admin());

-- Audit logs
drop policy if exists audit_logs_select_admin on public.audit_logs;
create policy audit_logs_select_admin on public.audit_logs
for select to authenticated using (public.is_admin());

drop policy if exists audit_logs_insert_authenticated on public.audit_logs;
create policy audit_logs_insert_authenticated on public.audit_logs
for insert to authenticated with check (user_id = auth.uid());

-- Safety alerts
drop policy if exists "Users can view their own safety alerts" on public.safety_alerts;
create policy "Users can view their own safety alerts" on public.safety_alerts
for select to authenticated using (auth.uid() = user_id);

drop policy if exists "Users can update their own safety alerts" on public.safety_alerts;
create policy "Users can update their own safety alerts" on public.safety_alerts
for update to authenticated
using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "Users can create their own safety alerts" on public.safety_alerts;
create policy "Users can create their own safety alerts" on public.safety_alerts
for insert to authenticated with check (auth.uid() = user_id);

drop policy if exists "Admins can update safety alerts" on public.safety_alerts;
create policy "Admins can update safety alerts" on public.safety_alerts
for update to authenticated using (public.is_admin()) with check (public.is_admin());

drop policy if exists "Admins can view all safety alerts" on public.safety_alerts;
create policy "Admins can view all safety alerts" on public.safety_alerts
for select to authenticated using (public.is_admin());

-- Retain the source policy name; PostgreSQL permissive policies OR together.
drop policy if exists "Admins can manage safety alerts" on public.safety_alerts;
create policy "Admins can manage safety alerts" on public.safety_alerts
for update to authenticated using (public.is_admin()) with check (public.is_admin());

-- Privacy consent
drop policy if exists "Users insert own privacy consent" on public.privacy_consents;
create policy "Users insert own privacy consent" on public.privacy_consents
for insert to authenticated with check (auth.uid() = user_id);

drop policy if exists "Users read own privacy consent" on public.privacy_consents;
create policy "Users read own privacy consent" on public.privacy_consents
for select to authenticated using (auth.uid() = user_id);

-- Fare resolutions
drop policy if exists "Authenticated users can view fare resolutions" on public.fare_matrix_resolutions;
create policy "Authenticated users can view fare resolutions" on public.fare_matrix_resolutions
for select to authenticated using (true);

commit;

-- ---------------------------------------------------------------------------
-- POST-MIGRATION REVIEW CHECKLIST
-- ---------------------------------------------------------------------------
-- [ ] Confirm actual FK relationships and ON DELETE behavior against the live DB.
-- [ ] Confirm whether rider_profiles.profile_id must be NOT NULL. The supplied
--     inventory marks it UNIQUE but does not explicitly state nullability.
-- [ ] Confirm whether public_verified_rider_qr should expose the full rider row.
--     For production privacy, prefer a restricted public view containing only
--     public_id, public_name, plate_number (if approved), service_area,
--     verification_status, and average_rating; never expose permit/license data.
-- [ ] Confirm the 12-hour ratings rule. The supplied UPDATE policy permits edits
--     only when created_at <= now() - 12 hours (not within the first 12 hours).
-- [ ] Confirm report form behavior: the supplied incident policies allow both
--     complainant_id and reporter_user_id insertion paths.
-- [ ] Add explicit grants if the project has revoked default Supabase table grants.
-- [ ] Validate against the existing database before applying; do not use this as
--     a replacement for a schema diff or backup.
