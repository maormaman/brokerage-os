-- 0002 Tenancy, roles, security helpers and standard triggers
-- Phase 0 / Foundation
-- Rollback: supabase/rollback/0002_down.sql

------------------------------------------------------------------------
-- Enums
------------------------------------------------------------------------
create type public.org_role      as enum ('owner', 'admin', 'broker', 'agent', 'assistant', 'read_only');
create type public.member_status as enum ('invited', 'active', 'suspended', 'removed');
create type public.outbound_mode as enum ('disabled', 'sandbox', 'live');

------------------------------------------------------------------------
-- Tables
------------------------------------------------------------------------
create table public.organizations (
  id               uuid primary key default gen_random_uuid(),
  name             text not null check (length(btrim(name)) between 1 and 200),
  slug             extensions.citext not null unique check (slug ~ '^[a-z0-9][a-z0-9-]{1,62}$'),
  default_currency char(3) not null default 'USD' check (default_currency ~ '^[A-Z]{3}$'),
  timezone         text not null default 'America/New_York',
  license_state    char(2) check (license_state ~ '^[A-Z]{2}$'),
  created_at       timestamptz not null default now(),
  updated_at       timestamptz not null default now(),
  created_by       uuid references auth.users (id) on delete set null,
  updated_by       uuid references auth.users (id) on delete set null,
  deleted_at       timestamptz,
  deleted_by       uuid references auth.users (id) on delete set null
);
comment on table public.organizations is 'A brokerage. Every domain row belongs to exactly one organization.';

create table public.organization_members (
  id             uuid primary key default gen_random_uuid(),
  org_id         uuid not null references public.organizations (id) on delete cascade,
  user_id        uuid not null references auth.users (id) on delete cascade,
  role           public.org_role not null,
  status         public.member_status not null default 'active',
  license_number text,
  invited_by     uuid references auth.users (id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  created_by     uuid references auth.users (id) on delete set null,
  updated_by     uuid references auth.users (id) on delete set null,
  unique (org_id, user_id)
);
create index organization_members_user_idx on public.organization_members (user_id) where status = 'active';
comment on table public.organization_members is 'Who belongs to which organization, with which role.';

create table public.profiles (
  id          uuid primary key references auth.users (id) on delete cascade,
  full_name   text,
  email       extensions.citext,
  phone       text,
  avatar_path text,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now()
);
comment on table public.profiles is 'Display data for an authenticated user (1:1 auth.users).';

create table public.org_settings (
  org_id                     uuid primary key references public.organizations (id) on delete cascade,
  outbound_mode              public.outbound_mode not null default 'disabled',
  quiet_hours_start          time not null default '20:00',
  quiet_hours_end            time not null default '08:00',
  daily_send_limit           integer not null default 50 check (daily_send_limit >= 0),
  stale_lead_days            integer not null default 14 check (stale_lead_days > 0),
  soft_delete_retention_days integer not null default 90 check (soft_delete_retention_days >= 7),
  ai_enabled                 boolean not null default false,
  updated_at                 timestamptz not null default now(),
  updated_by                 uuid references auth.users (id) on delete set null
);
comment on column public.org_settings.outbound_mode is 'disabled = nothing leaves the system; sandbox = simulated sends only; live = real sends (owner approval required).';

------------------------------------------------------------------------
-- Security helpers (SECURITY DEFINER, empty search_path, STABLE)
------------------------------------------------------------------------
create or replace function private.user_org_ids()
returns setof uuid
language sql stable security definer set search_path = ''
as $$
  select m.org_id
  from public.organization_members m
  where m.user_id = (select auth.uid()) and m.status = 'active'
$$;

create or replace function private.is_member(p_org uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.organization_members m
    where m.org_id = p_org and m.user_id = (select auth.uid()) and m.status = 'active'
  )
$$;

create or replace function private.has_role(p_org uuid, p_roles public.org_role[])
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1 from public.organization_members m
    where m.org_id = p_org and m.user_id = (select auth.uid())
      and m.status = 'active' and m.role = any (p_roles)
  )
$$;

-- Owner or administrator.
create or replace function private.is_admin(p_org uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.has_role(p_org, array['owner','admin']::public.org_role[]) $$;

-- Any role that may create records (everyone except read_only).
create or replace function private.can_write(p_org uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.has_role(p_org, array['owner','admin','broker','agent','assistant']::public.org_role[]) $$;

-- Edit an existing record: owner/admin/broker/assistant edit anything in the org;
-- an agent edits only records they created or that are assigned to them.
create or replace function private.can_edit(p_org uuid, p_created_by uuid, p_assigned_to uuid default null)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select private.has_role(p_org, array['owner','admin','broker','assistant']::public.org_role[])
      or (private.has_role(p_org, array['agent']::public.org_role[])
          and (select auth.uid()) in (p_created_by, p_assigned_to))
$$;

-- Soft delete / restore: owner/admin/broker anything; agent only own records; assistant and read_only never.
create or replace function private.can_soft_delete(p_org uuid, p_created_by uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select private.has_role(p_org, array['owner','admin','broker']::public.org_role[])
      or (private.has_role(p_org, array['agent']::public.org_role[]) and (select auth.uid()) = p_created_by)
$$;

-- May see soft-deleted rows (trash): owner/admin/broker.
create or replace function private.can_see_deleted(p_org uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$ select private.has_role(p_org, array['owner','admin','broker']::public.org_role[]) $$;

-- Two users share at least one active organization.
create or replace function private.shares_org(p_user uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select exists (
    select 1
    from public.organization_members a
    join public.organization_members b on b.org_id = a.org_id
    where a.user_id = (select auth.uid()) and a.status = 'active'
      and b.user_id = p_user and b.status = 'active'
  )
$$;

create or replace function private.try_uuid(p text)
returns uuid
language plpgsql immutable set search_path = ''
as $$
begin
  return p::uuid;
exception when others then
  return null;
end
$$;

------------------------------------------------------------------------
-- Standard triggers, reused by every domain table
------------------------------------------------------------------------
-- created_by / updated_by / timestamps. created_by cannot be spoofed by an authenticated caller.
create or replace function private.tg_stamp()
returns trigger
language plpgsql set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if tg_op = 'INSERT' then
    new.created_at := now();
    new.updated_at := now();
    if v_uid is not null then
      new.created_by := v_uid;
    end if;
    new.updated_by := coalesce(v_uid, new.created_by);
  else
    new.created_at := old.created_at;
    new.created_by := old.created_by;
    new.updated_at := now();
    new.updated_by := coalesce(v_uid, new.updated_by);
  end if;
  return new;
end
$$;

-- org_id is immutable once a row exists.
create or replace function private.tg_org_immutable()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if new.org_id is distinct from old.org_id then
    raise exception 'org_id cannot be changed' using errcode = '42501';
  end if;
  return new;
end
$$;

-- Soft delete and restore permission + stamping.
create or replace function private.tg_soft_delete_guard()
returns trigger
language plpgsql set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
begin
  if new.deleted_at is distinct from old.deleted_at then
    if v_uid is not null and not private.can_soft_delete(old.org_id, old.created_by) then
      raise exception 'not allowed to delete or restore this record' using errcode = '42501';
    end if;
    if new.deleted_at is not null then
      new.deleted_by := v_uid;
    else
      new.deleted_by := null;
    end if;
  end if;
  return new;
end
$$;

------------------------------------------------------------------------
-- Membership guards
------------------------------------------------------------------------
create or replace function private.tg_member_guard()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_org uuid := coalesce(new.org_id, old.org_id);
  v_owners int;
begin
  -- Only an owner may grant or revoke the owner role.
  if v_uid is not null
     and ((tg_op in ('INSERT','UPDATE') and new.role = 'owner')
          or (tg_op in ('UPDATE','DELETE') and old.role = 'owner'))
     and not private.has_role(v_org, array['owner']::public.org_role[]) then
    raise exception 'only an owner can grant or change the owner role' using errcode = '42501';
  end if;

  if tg_op = 'UPDATE' and new.org_id is distinct from old.org_id then
    raise exception 'org_id cannot be changed' using errcode = '42501';
  end if;

  -- An organization must keep at least one active owner.
  if tg_op in ('UPDATE','DELETE') and old.role = 'owner' and old.status = 'active' then
    select count(*) into v_owners
    from public.organization_members
    where org_id = old.org_id and role = 'owner' and status = 'active' and id <> old.id;
    if v_owners = 0 and (tg_op = 'DELETE' or new.role <> 'owner' or new.status <> 'active') then
      raise exception 'an organization must keep at least one active owner' using errcode = '23514';
    end if;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end
$$;

create trigger organization_members_guard
  before insert or update or delete on public.organization_members
  for each row execute function private.tg_member_guard();
create trigger organization_members_stamp
  before insert or update on public.organization_members
  for each row execute function private.tg_stamp();
create trigger organizations_stamp
  before insert or update on public.organizations
  for each row execute function private.tg_stamp();

create or replace function private.tg_touch_updated_at()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  new.updated_at := now();
  if (select auth.uid()) is not null and tg_table_name = 'org_settings' then
    new.updated_by := (select auth.uid());
  end if;
  return new;
end
$$;
create trigger profiles_touch     before update on public.profiles     for each row execute function private.tg_touch_updated_at();
create trigger org_settings_touch before update on public.org_settings for each row execute function private.tg_touch_updated_at();

-- Only owners can switch outbound mode to live.
create or replace function private.tg_outbound_mode_guard()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if new.outbound_mode is distinct from old.outbound_mode
     and new.outbound_mode = 'live'
     and (select auth.uid()) is not null
     and not private.has_role(new.org_id, array['owner']::public.org_role[]) then
    raise exception 'only an owner can enable live outbound mode' using errcode = '42501';
  end if;
  return new;
end
$$;
create trigger org_settings_outbound_guard before update on public.org_settings for each row execute function private.tg_outbound_mode_guard();

------------------------------------------------------------------------
-- Profile on sign-up
------------------------------------------------------------------------
create or replace function private.handle_new_user()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.profiles (id, email, full_name)
  values (new.id, new.email, coalesce(new.raw_user_meta_data ->> 'full_name', null))
  on conflict (id) do nothing;
  return new;
end
$$;
create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function private.handle_new_user();

------------------------------------------------------------------------
-- RPC: create an organization (caller becomes owner)
------------------------------------------------------------------------
create or replace function public.create_organization(p_name text, p_slug text, p_timezone text default 'America/New_York')
returns public.organizations
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_org public.organizations;
begin
  if v_uid is null then
    raise exception 'authentication required' using errcode = '28000';
  end if;
  insert into public.organizations (name, slug, timezone, created_by, updated_by)
  values (p_name, lower(p_slug), p_timezone, v_uid, v_uid)
  returning * into v_org;
  insert into public.organization_members (org_id, user_id, role, status, created_by, updated_by)
  values (v_org.id, v_uid, 'owner', 'active', v_uid, v_uid);
  insert into public.org_settings (org_id, updated_by) values (v_org.id, v_uid);
  return v_org;
end
$$;
revoke all on function public.create_organization(text, text, text) from public, anon;
grant execute on function public.create_organization(text, text, text) to authenticated;
comment on function public.create_organization(text, text, text) is 'Creates an organization; the caller becomes its owner. Capability: org.create';

------------------------------------------------------------------------
-- RLS
------------------------------------------------------------------------
alter table public.organizations        enable row level security;
alter table public.organization_members enable row level security;
alter table public.profiles             enable row level security;
alter table public.org_settings         enable row level security;

create policy organizations_select on public.organizations
  for select to authenticated using (id in (select private.user_org_ids()));
create policy organizations_update on public.organizations
  for update to authenticated using ((select private.is_admin(id))) with check ((select private.is_admin(id)));

create policy members_select on public.organization_members
  for select to authenticated using (org_id in (select private.user_org_ids()));
create policy members_insert on public.organization_members
  for insert to authenticated with check ((select private.is_admin(org_id)));
create policy members_update on public.organization_members
  for update to authenticated using ((select private.is_admin(org_id))) with check ((select private.is_admin(org_id)));
create policy members_delete on public.organization_members
  for delete to authenticated using ((select private.is_admin(org_id)));

create policy profiles_select on public.profiles
  for select to authenticated using (id = (select auth.uid()) or (select private.shares_org(id)));
create policy profiles_update on public.profiles
  for update to authenticated using (id = (select auth.uid())) with check (id = (select auth.uid()));

create policy org_settings_select on public.org_settings
  for select to authenticated using (org_id in (select private.user_org_ids()));
create policy org_settings_update on public.org_settings
  for update to authenticated using ((select private.is_admin(org_id))) with check ((select private.is_admin(org_id)));

------------------------------------------------------------------------
-- Grants on helpers
------------------------------------------------------------------------
revoke execute on all functions in schema private from public, anon, authenticated;
grant execute on function private.user_org_ids()                       to authenticated;
grant execute on function private.is_member(uuid)                      to authenticated;
grant execute on function private.has_role(uuid, public.org_role[])    to authenticated;
grant execute on function private.is_admin(uuid)                       to authenticated;
grant execute on function private.can_write(uuid)                      to authenticated;
grant execute on function private.can_edit(uuid, uuid, uuid)           to authenticated;
grant execute on function private.can_soft_delete(uuid, uuid)          to authenticated;
grant execute on function private.can_see_deleted(uuid)                to authenticated;
grant execute on function private.shares_org(uuid)                     to authenticated;
grant execute on function private.try_uuid(text)                       to authenticated;

-- No anonymous access to anything in public.
revoke all on all tables in schema public from anon;
