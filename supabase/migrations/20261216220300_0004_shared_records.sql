-- 0004 Shared records: addresses, documents, activities, notes, tasks
-- Phase 0 / Foundation
-- Link tables (activity_links, note_links, task_links, document_links) arrive in Phase 1,
-- when the entities they point to exist.
-- Rollback: supabase/rollback/0004_down.sql

create type public.activity_type      as enum ('call', 'meeting', 'email', 'text_message', 'note', 'site_visit', 'showing', 'other');
create type public.task_status        as enum ('open', 'in_progress', 'done', 'cancelled');
create type public.task_priority      as enum ('low', 'normal', 'high', 'urgent');
create type public.note_visibility    as enum ('org', 'private');
create type public.doc_sensitivity    as enum ('normal', 'confidential', 'restricted');
create type public.verification_status as enum ('unverified', 'provider_reported', 'broker_verified', 'disputed');

------------------------------------------------------------------------
-- addresses
------------------------------------------------------------------------
create table public.addresses (
  id                 uuid primary key default gen_random_uuid(),
  org_id             uuid not null references public.organizations (id) on delete cascade,
  line1              text not null check (length(btrim(line1)) > 0),
  line2              text,
  city               text,
  county             text,
  state              char(2) check (state ~ '^[A-Z]{2}$'),
  postal_code        text check (postal_code ~ '^[0-9]{5}(-[0-9]{4})?$'),
  country            char(2) not null default 'US' check (country ~ '^[A-Z]{2}$'),
  normalized_key     text generated always as (
                       lower(regexp_replace(
                         coalesce(line1,'') || '|' || coalesce(line2,'') || '|' || coalesce(city,'') || '|' || coalesce(state,'') || '|' || coalesce(left(postal_code,5),''),
                         '[^a-zA-Z0-9|]+', '', 'g'))
                     ) stored,
  location           extensions.geography(Point, 4326),
  geocode_source     text,
  geocode_confidence numeric(4,3) check (geocode_confidence between 0 and 1),
  verification_status public.verification_status not null default 'unverified',
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  created_by         uuid references auth.users (id) on delete set null,
  updated_by         uuid references auth.users (id) on delete set null,
  deleted_at         timestamptz,
  deleted_by         uuid references auth.users (id) on delete set null,
  unique (org_id, id)
);
create index addresses_location_gix   on public.addresses using gist (location);
create index addresses_org_key_idx    on public.addresses (org_id, normalized_key) where deleted_at is null;
create index addresses_line1_trgm_idx on public.addresses using gin (line1 extensions.gin_trgm_ops);
comment on table public.addresses is 'Normalized, geocoded address shared by contacts, companies and properties.';

------------------------------------------------------------------------
-- documents (Storage-backed)
------------------------------------------------------------------------
create table public.documents (
  id              uuid primary key default gen_random_uuid(),
  org_id          uuid not null references public.organizations (id) on delete cascade,
  bucket          text not null check (bucket in ('documents', 'media')),
  storage_path    text not null,
  file_name       text not null,
  mime_type       text,
  size_bytes      bigint check (size_bytes >= 0),
  sha256          text check (sha256 ~ '^[a-f0-9]{64}$'),
  doc_type        text not null default 'other',
  title           text,
  sensitivity     public.doc_sensitivity not null default 'normal',
  retention_until date,
  created_at      timestamptz not null default now(),
  updated_at      timestamptz not null default now(),
  created_by      uuid references auth.users (id) on delete set null,
  updated_by      uuid references auth.users (id) on delete set null,
  deleted_at      timestamptz,
  deleted_by      uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  unique (bucket, storage_path),
  check (split_part(storage_path, '/', 1) = org_id::text)
);
create index documents_org_type_idx on public.documents (org_id, doc_type) where deleted_at is null;
comment on table public.documents is 'One row per stored file. storage_path must start with the org_id folder.';

------------------------------------------------------------------------
-- activities
------------------------------------------------------------------------
create table public.activities (
  id            uuid primary key default gen_random_uuid(),
  org_id        uuid not null references public.organizations (id) on delete cascade,
  activity_type public.activity_type not null,
  occurred_at   timestamptz not null default now(),
  subject       text,
  body          text,
  outcome       text,
  duration_min  integer check (duration_min >= 0),
  source        text not null default 'manual',
  assigned_to   uuid references auth.users (id) on delete set null,
  search_tsv    tsvector generated always as (
                  to_tsvector('english', coalesce(subject,'') || ' ' || coalesce(body,'') || ' ' || coalesce(outcome,''))
                ) stored,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  created_by    uuid references auth.users (id) on delete set null,
  updated_by    uuid references auth.users (id) on delete set null,
  deleted_at    timestamptz,
  deleted_by    uuid references auth.users (id) on delete set null,
  unique (org_id, id)
);
create index activities_org_occurred_idx on public.activities (org_id, occurred_at desc) where deleted_at is null;
create index activities_search_idx       on public.activities using gin (search_tsv);

------------------------------------------------------------------------
-- notes
------------------------------------------------------------------------
create table public.notes (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null references public.organizations (id) on delete cascade,
  body        text not null check (length(btrim(body)) > 0),
  pinned      boolean not null default false,
  visibility  public.note_visibility not null default 'org',
  search_tsv  tsvector generated always as (to_tsvector('english', coalesce(body,''))) stored,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  created_by  uuid references auth.users (id) on delete set null,
  updated_by  uuid references auth.users (id) on delete set null,
  deleted_at  timestamptz,
  deleted_by  uuid references auth.users (id) on delete set null,
  unique (org_id, id)
);
create index notes_org_created_idx on public.notes (org_id, created_at desc) where deleted_at is null;
create index notes_search_idx      on public.notes using gin (search_tsv);

------------------------------------------------------------------------
-- tasks
------------------------------------------------------------------------
create table public.tasks (
  id                     uuid primary key default gen_random_uuid(),
  org_id                 uuid not null references public.organizations (id) on delete cascade,
  title                  text not null check (length(btrim(title)) > 0),
  description            text,
  due_at                 timestamptz,
  priority               public.task_priority not null default 'normal',
  status                 public.task_status not null default 'open',
  assigned_to            uuid references auth.users (id) on delete set null,
  completed_at           timestamptz,
  source                 text not null default 'manual',
  source_workflow_run_id uuid, -- FK added in Phase 6 (workflow_runs)
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  created_by             uuid references auth.users (id) on delete set null,
  updated_by             uuid references auth.users (id) on delete set null,
  deleted_at             timestamptz,
  deleted_by             uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  check ((status = 'done') = (completed_at is not null))
);
create index tasks_org_open_due_idx  on public.tasks (org_id, due_at) where status in ('open','in_progress') and deleted_at is null;
create index tasks_assignee_open_idx on public.tasks (assigned_to, due_at) where status in ('open','in_progress') and deleted_at is null;

-- Keep completed_at consistent with status.
create or replace function private.tg_task_completion()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if new.status = 'done' and new.completed_at is null then
    new.completed_at := now();
  elsif new.status <> 'done' then
    new.completed_at := null;
  end if;
  return new;
end
$$;
create trigger tasks_completion before insert or update on public.tasks
  for each row execute function private.tg_task_completion();

-- assigned_to must be an active member of the row's organization.
create or replace function private.tg_assignee_is_member()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.assigned_to is not null and not exists (
    select 1 from public.organization_members m
    where m.org_id = new.org_id and m.user_id = new.assigned_to and m.status = 'active'
  ) then
    raise exception 'assigned_to must be an active member of the organization' using errcode = '23503';
  end if;
  return new;
end
$$;
create trigger tasks_assignee_member      before insert or update of assigned_to on public.tasks      for each row execute function private.tg_assignee_is_member();
create trigger activities_assignee_member before insert or update of assigned_to on public.activities for each row execute function private.tg_assignee_is_member();

select private.install_standard_triggers('public.addresses');
select private.install_standard_triggers('public.documents');
select private.install_standard_triggers('public.activities');
select private.install_standard_triggers('public.notes');
select private.install_standard_triggers('public.tasks');

------------------------------------------------------------------------
-- RLS: one pattern for every org-scoped table
--   select : member; soft-deleted rows only for owner/admin/broker
--   insert : any role except read_only
--   update : can_edit (agents: own or assigned rows)
--   delete : none (soft delete via deleted_at; hard delete only by service role)
------------------------------------------------------------------------
alter table public.addresses  enable row level security;
alter table public.documents  enable row level security;
alter table public.activities enable row level security;
alter table public.notes      enable row level security;
alter table public.tasks      enable row level security;

-- addresses
create policy addresses_select on public.addresses for select to authenticated
  using (org_id in (select private.user_org_ids()) and (deleted_at is null or (select private.can_see_deleted(org_id))));
create policy addresses_insert on public.addresses for insert to authenticated
  with check ((select private.can_write(org_id)));
create policy addresses_update on public.addresses for update to authenticated
  using ((select private.can_edit(org_id, created_by))) with check ((select private.can_write(org_id)));

-- documents: restricted files visible to owner/admin/broker and the uploader only
create policy documents_select on public.documents for select to authenticated
  using (org_id in (select private.user_org_ids())
         and (deleted_at is null or (select private.can_see_deleted(org_id)))
         and (sensitivity <> 'restricted' or created_by = (select auth.uid())
              or (select private.has_role(org_id, array['owner','admin','broker']::public.org_role[]))));
create policy documents_insert on public.documents for insert to authenticated
  with check ((select private.can_write(org_id)));
create policy documents_update on public.documents for update to authenticated
  using ((select private.can_edit(org_id, created_by))) with check ((select private.can_write(org_id)));

-- activities
create policy activities_select on public.activities for select to authenticated
  using (org_id in (select private.user_org_ids()) and (deleted_at is null or (select private.can_see_deleted(org_id))));
create policy activities_insert on public.activities for insert to authenticated
  with check ((select private.can_write(org_id)));
create policy activities_update on public.activities for update to authenticated
  using ((select private.can_edit(org_id, created_by, assigned_to))) with check ((select private.can_write(org_id)));

-- notes: private notes visible to their author only
create policy notes_select on public.notes for select to authenticated
  using (org_id in (select private.user_org_ids())
         and (visibility = 'org' or created_by = (select auth.uid()))
         and (deleted_at is null or (select private.can_see_deleted(org_id))));
create policy notes_insert on public.notes for insert to authenticated
  with check ((select private.can_write(org_id)));
create policy notes_update on public.notes for update to authenticated
  using ((select private.can_edit(org_id, created_by)) and (visibility = 'org' or created_by = (select auth.uid())))
  with check ((select private.can_write(org_id)));

-- tasks
create policy tasks_select on public.tasks for select to authenticated
  using (org_id in (select private.user_org_ids()) and (deleted_at is null or (select private.can_see_deleted(org_id))));
create policy tasks_insert on public.tasks for insert to authenticated
  with check ((select private.can_write(org_id)));
create policy tasks_update on public.tasks for update to authenticated
  using ((select private.can_edit(org_id, created_by, assigned_to))) with check ((select private.can_write(org_id)));

revoke all on public.addresses, public.documents, public.activities, public.notes, public.tasks from anon;
revoke execute on all functions in schema private from public, anon, authenticated;
grant execute on function private.user_org_ids()                    to authenticated;
grant execute on function private.is_member(uuid)                   to authenticated;
grant execute on function private.has_role(uuid, public.org_role[]) to authenticated;
grant execute on function private.is_admin(uuid)                    to authenticated;
grant execute on function private.can_write(uuid)                   to authenticated;
grant execute on function private.can_edit(uuid, uuid, uuid)        to authenticated;
grant execute on function private.can_soft_delete(uuid, uuid)       to authenticated;
grant execute on function private.can_see_deleted(uuid)             to authenticated;
grant execute on function private.shares_org(uuid)                  to authenticated;
grant execute on function private.try_uuid(text)                    to authenticated;
