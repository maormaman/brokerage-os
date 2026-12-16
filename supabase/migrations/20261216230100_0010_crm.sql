-- 0010 CRM: contacts, companies, roles, relationships, leads, preferences, tags, lists, duplicates
-- Rollback: supabase/rollback/0010_down.sql

create type public.lead_status as enum (
  'new', 'researching', 'qualified', 'outreach_scheduled', 'contacted', 'responded',
  'meeting_scheduled', 'active_opportunity', 'converted',
  'nurturing', 'unqualified', 'lost', 'do_not_contact');
create type public.lead_type as enum ('landlord_prospect', 'tenant_prospect', 'buyer', 'seller', 'investor', 'owner_prospect', 'referral', 'other');
create type public.contact_channel as enum ('email', 'phone', 'sms', 'mail', 'in_person');

------------------------------------------------------------------------
-- companies
------------------------------------------------------------------------
create table public.companies (
  id                    uuid primary key default gen_random_uuid(),
  org_id                uuid not null references public.organizations (id) on delete cascade,
  legal_name            text not null check (length(btrim(legal_name)) > 0),
  dba_name              text,
  domain                extensions.citext check (domain ~* '^[a-z0-9.-]+\.[a-z]{2,}$'),
  website               text,
  linkedin_url          text check (linkedin_url ~* '^https://([a-z]+\.)?linkedin\.com/'),
  phone                 text check (phone ~ '^\+[1-9][0-9]{7,14}$'),
  industry              text,
  retail_category_code  text references public.retail_categories (code),
  entity_type           text check (entity_type in ('llc','corporation','partnership','trust','individual','government','nonprofit','reit','other')),
  parent_company_id     uuid,
  address_id            uuid,
  relationship_strength smallint check (relationship_strength between 1 and 5),
  assigned_to           uuid references auth.users (id) on delete set null,
  lead_source_id        uuid,
  verification_status   public.verification_status not null default 'unverified',
  search_tsv            tsvector generated always as (
                          to_tsvector('simple', coalesce(legal_name,'') || ' ' || coalesce(dba_name,'') || ' ' || coalesce(domain::text,'') || ' ' || coalesce(industry,''))
                        ) stored,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now(),
  created_by            uuid references auth.users (id) on delete set null,
  updated_by            uuid references auth.users (id) on delete set null,
  deleted_at            timestamptz,
  deleted_by            uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  check (parent_company_id is distinct from id),
  foreign key (org_id, parent_company_id) references public.companies (org_id, id),
  foreign key (org_id, address_id) references public.addresses (org_id, id),
  foreign key (org_id, lead_source_id) references public.lead_sources (org_id, id)
);
create unique index companies_org_domain_uidx on public.companies (org_id, domain) where deleted_at is null and domain is not null;
create index companies_search_idx    on public.companies using gin (search_tsv);
create index companies_name_trgm_idx on public.companies using gin (legal_name extensions.gin_trgm_ops);
create index companies_parent_idx    on public.companies (org_id, parent_company_id) where parent_company_id is not null;

------------------------------------------------------------------------
-- contacts
------------------------------------------------------------------------
create table public.contacts (
  id                    uuid primary key default gen_random_uuid(),
  org_id                uuid not null references public.organizations (id) on delete cascade,
  first_name            text,
  last_name             text,
  full_name             text generated always as (btrim(coalesce(first_name,'') || ' ' || coalesce(last_name,''))) stored,
  job_title             text,
  website               text,
  linkedin_url          text check (linkedin_url ~* '^https://([a-z]+\.)?linkedin\.com/'),
  industry              text,
  address_id            uuid,
  relationship_strength smallint check (relationship_strength between 1 and 5),
  assigned_to           uuid references auth.users (id) on delete set null,
  last_contacted_at     timestamptz,
  next_follow_up_at     timestamptz,
  lead_source_id        uuid,
  do_not_contact        boolean not null default false,
  verification_status   public.verification_status not null default 'unverified',
  search_tsv            tsvector generated always as (
                          to_tsvector('simple', coalesce(first_name,'') || ' ' || coalesce(last_name,'') || ' ' || coalesce(job_title,'') || ' ' || coalesce(industry,''))
                        ) stored,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now(),
  created_by            uuid references auth.users (id) on delete set null,
  updated_by            uuid references auth.users (id) on delete set null,
  deleted_at            timestamptz,
  deleted_by            uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  check (coalesce(btrim(first_name),'') <> '' or coalesce(btrim(last_name),'') <> ''),
  foreign key (org_id, address_id) references public.addresses (org_id, id),
  foreign key (org_id, lead_source_id) references public.lead_sources (org_id, id)
);
create index contacts_org_name_idx      on public.contacts (org_id, last_name, first_name) where deleted_at is null;
create index contacts_name_trgm_idx     on public.contacts using gin (full_name extensions.gin_trgm_ops);
create index contacts_search_idx        on public.contacts using gin (search_tsv);
create index contacts_follow_up_idx     on public.contacts (org_id, next_follow_up_at) where deleted_at is null and next_follow_up_at is not null;
create index contacts_last_contact_idx  on public.contacts (org_id, last_contacted_at) where deleted_at is null;
create index contacts_assigned_idx      on public.contacts (assigned_to) where deleted_at is null;

create table public.contact_emails (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null,
  contact_id  uuid not null,
  email       extensions.citext not null check (email ~* '^[^@\s]+@[^@\s]+\.[^@\s]+$'),
  label       text not null default 'work' check (label in ('work','personal','other')),
  is_primary  boolean not null default false,
  is_verified boolean not null default false,
  bounced_at  timestamptz,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  created_by  uuid references auth.users (id) on delete set null,
  updated_by  uuid references auth.users (id) on delete set null,
  unique (org_id, email),
  foreign key (org_id, contact_id) references public.contacts (org_id, id) on delete cascade
);
create unique index contact_emails_one_primary_uidx on public.contact_emails (contact_id) where is_primary;
create index contact_emails_contact_idx on public.contact_emails (contact_id);

create table public.contact_phones (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null,
  contact_id  uuid not null,
  e164        text not null check (e164 ~ '^\+[1-9][0-9]{7,14}$'),
  extension   text,
  label       text not null default 'mobile' check (label in ('mobile','office','home','fax','other')),
  is_primary  boolean not null default false,
  sms_capable boolean,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  created_by  uuid references auth.users (id) on delete set null,
  updated_by  uuid references auth.users (id) on delete set null,
  unique (contact_id, e164),
  foreign key (org_id, contact_id) references public.contacts (org_id, id) on delete cascade
);
create unique index contact_phones_one_primary_uidx on public.contact_phones (contact_id) where is_primary;
create index contact_phones_org_e164_idx on public.contact_phones (org_id, e164);

create table public.company_contacts (
  id         uuid primary key default gen_random_uuid(),
  org_id     uuid not null,
  company_id uuid not null,
  contact_id uuid not null,
  title      text,
  is_primary boolean not null default false,
  valid_from date,
  valid_to   date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null,
  updated_by uuid references auth.users (id) on delete set null,
  check (valid_to is null or valid_from is null or valid_to >= valid_from),
  foreign key (org_id, company_id) references public.companies (org_id, id) on delete cascade,
  foreign key (org_id, contact_id) references public.contacts (org_id, id) on delete cascade
);
create unique index company_contacts_current_uidx on public.company_contacts (company_id, contact_id) where valid_to is null;
create index company_contacts_contact_idx on public.company_contacts (contact_id);

create table public.contact_roles (
  id         uuid primary key default gen_random_uuid(),
  org_id     uuid not null,
  contact_id uuid not null,
  role_code  text not null references public.contact_role_types (code),
  company_id uuid,
  valid_from date,
  valid_to   date,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null,
  updated_by uuid references auth.users (id) on delete set null,
  check (valid_to is null or valid_from is null or valid_to >= valid_from),
  foreign key (org_id, contact_id) references public.contacts (org_id, id) on delete cascade,
  foreign key (org_id, company_id) references public.companies (org_id, id)
);
create unique index contact_roles_current_uidx on public.contact_roles (contact_id, role_code, coalesce(company_id, '00000000-0000-0000-0000-000000000000'::uuid)) where valid_to is null;
create index contact_roles_role_idx on public.contact_roles (org_id, role_code) where valid_to is null;

create table public.contact_relationships (
  id                uuid primary key default gen_random_uuid(),
  org_id            uuid not null,
  from_contact_id   uuid not null,
  to_contact_id     uuid not null,
  relationship_type text not null check (relationship_type in ('referred_by','business_partner','assistant_of','reports_to','spouse_or_family','attorney_for','broker_for','other')),
  strength          smallint check (strength between 1 and 5),
  notes             text,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  created_by        uuid references auth.users (id) on delete set null,
  updated_by        uuid references auth.users (id) on delete set null,
  check (from_contact_id <> to_contact_id),
  unique (from_contact_id, to_contact_id, relationship_type),
  foreign key (org_id, from_contact_id) references public.contacts (org_id, id) on delete cascade,
  foreign key (org_id, to_contact_id)   references public.contacts (org_id, id) on delete cascade
);
create index contact_relationships_to_idx on public.contact_relationships (to_contact_id);

------------------------------------------------------------------------
-- leads
------------------------------------------------------------------------
create table public.leads (
  id                       uuid primary key default gen_random_uuid(),
  org_id                   uuid not null references public.organizations (id) on delete cascade,
  contact_id               uuid,
  company_id               uuid,
  lead_type                public.lead_type not null,
  title                    text not null check (length(btrim(title)) > 0),
  intent                   text,
  status                   public.lead_status not null default 'new',
  qualification_score      smallint check (qualification_score between 0 and 100),
  assigned_to              uuid references auth.users (id) on delete set null,
  lead_source_id           uuid,
  next_action_at           timestamptz,
  last_contacted_at        timestamptz,
  lost_reason              text,
  converted_at             timestamptz,
  converted_listing_id     uuid,  -- FK added in 0012
  converted_requirement_id uuid,  -- FK added in Phase 2
  converted_deal_id        uuid,  -- FK added in Phase 2
  created_at               timestamptz not null default now(),
  updated_at               timestamptz not null default now(),
  created_by               uuid references auth.users (id) on delete set null,
  updated_by               uuid references auth.users (id) on delete set null,
  deleted_at               timestamptz,
  deleted_by               uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  check (contact_id is not null or company_id is not null),
  check (status <> 'converted' or coalesce(converted_listing_id, converted_requirement_id, converted_deal_id) is not null),
  check (status <> 'lost' or lost_reason is not null),
  foreign key (org_id, contact_id) references public.contacts (org_id, id),
  foreign key (org_id, company_id) references public.companies (org_id, id),
  foreign key (org_id, lead_source_id) references public.lead_sources (org_id, id)
);
create index leads_org_status_idx    on public.leads (org_id, status) where deleted_at is null;
create index leads_assigned_next_idx on public.leads (assigned_to, next_action_at) where deleted_at is null;
create index leads_contact_idx       on public.leads (contact_id);
create index leads_company_idx       on public.leads (company_id);

create table public.lead_status_history (
  id          bigint generated always as identity primary key,
  org_id      uuid not null,
  lead_id     uuid not null,
  from_status text,
  to_status   text not null,
  changed_by  uuid references auth.users (id) on delete set null,
  changed_at  timestamptz not null default now(),
  reason      text,
  foreign key (org_id, lead_id) references public.leads (org_id, id) on delete cascade
);
create index lead_status_history_lead_idx on public.lead_status_history (lead_id, changed_at desc);

-- Converted stamps converted_at.
create or replace function private.tg_lead_converted_at()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if new.status = 'converted' and (tg_op = 'INSERT' or old.status is distinct from 'converted') then
    new.converted_at := coalesce(new.converted_at, now());
  end if;
  return new;
end
$$;
create trigger leads_converted_at before insert or update of status on public.leads
  for each row execute function private.tg_lead_converted_at();

-- Lead lifecycle: forward moves along the main path may skip steps; side exits from any open
-- status; reopen to researching; do_not_contact can be lifted only by owner/admin with a reason.
insert into private.status_transitions (lifecycle, from_status, to_status, requires_reason, admin_only)
select 'lead', f.s, t.s, false, false
from (values ('new',1),('researching',2),('qualified',3),('outreach_scheduled',4),('contacted',5),
             ('responded',6),('meeting_scheduled',7),('active_opportunity',8),('converted',9)) f(s, i)
join (values ('new',1),('researching',2),('qualified',3),('outreach_scheduled',4),('contacted',5),
             ('responded',6),('meeting_scheduled',7),('active_opportunity',8),('converted',9)) t(s, i)
  on t.i > f.i and f.s <> 'converted';
insert into private.status_transitions (lifecycle, from_status, to_status, requires_reason)
select 'lead', f.s, t.s, t.s in ('lost','unqualified')
from unnest(array['new','researching','qualified','outreach_scheduled','contacted','responded','meeting_scheduled','active_opportunity','nurturing']) f(s)
cross join unnest(array['nurturing','unqualified','lost','do_not_contact']) t(s)
where f.s <> t.s;
insert into private.status_transitions (lifecycle, from_status, to_status)
select 'lead', f.s, t.s
from unnest(array['nurturing']) f(s)
cross join unnest(array['researching','qualified','outreach_scheduled','contacted','responded','meeting_scheduled','active_opportunity']) t(s);
insert into private.status_transitions (lifecycle, from_status, to_status)
values ('lead','unqualified','researching'), ('lead','lost','researching'), ('lead','unqualified','do_not_contact'), ('lead','lost','do_not_contact');
insert into private.status_transitions (lifecycle, from_status, to_status, requires_reason, admin_only)
values ('lead','do_not_contact','researching', true, true);

create trigger leads_status_transition after insert or update of status on public.leads
  for each row execute function private.tg_status_transition('lead', 'status', 'lead_status_history', 'lead_id');

-- A lead set to do_not_contact flags its contact too (outreach blocks on the contact).
create or replace function private.tg_lead_dnc_to_contact()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.status = 'do_not_contact' and new.contact_id is not null then
    update public.contacts set do_not_contact = true where id = new.contact_id and not do_not_contact;
  end if;
  return new;
end
$$;
create trigger leads_dnc_to_contact after insert or update of status on public.leads
  for each row execute function private.tg_lead_dnc_to_contact();

------------------------------------------------------------------------
-- preferences, tags, lists, duplicates
------------------------------------------------------------------------
create table public.contact_preferences (
  id             uuid primary key default gen_random_uuid(),
  org_id         uuid not null,
  contact_id     uuid not null,
  channel        public.contact_channel not null,
  allowed        boolean not null default true,
  preferred_time text,
  topics         text[],
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  created_by     uuid references auth.users (id) on delete set null,
  updated_by     uuid references auth.users (id) on delete set null,
  unique (contact_id, channel),
  foreign key (org_id, contact_id) references public.contacts (org_id, id) on delete cascade
);

create table public.contact_tags (
  org_id     uuid not null,
  contact_id uuid not null,
  tag_id     uuid not null,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null default auth.uid(),
  primary key (contact_id, tag_id),
  foreign key (org_id, contact_id) references public.contacts (org_id, id) on delete cascade,
  foreign key (org_id, tag_id) references public.tags (org_id, id) on delete cascade
);
create index contact_tags_tag_idx on public.contact_tags (tag_id);

create table public.contact_lists (
  id                uuid primary key default gen_random_uuid(),
  org_id            uuid not null references public.organizations (id) on delete cascade,
  name              text not null,
  kind              text not null default 'static' check (kind in ('static','dynamic')),
  filter_definition jsonb,
  description       text,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  created_by        uuid references auth.users (id) on delete set null,
  updated_by        uuid references auth.users (id) on delete set null,
  deleted_at        timestamptz,
  deleted_by        uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  check (kind = 'static' or filter_definition is not null)
);

create table public.contact_list_members (
  org_id     uuid not null,
  list_id    uuid not null,
  contact_id uuid not null,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null default auth.uid(),
  primary key (list_id, contact_id),
  foreign key (org_id, list_id) references public.contact_lists (org_id, id) on delete cascade,
  foreign key (org_id, contact_id) references public.contacts (org_id, id) on delete cascade
);
create index contact_list_members_contact_idx on public.contact_list_members (contact_id);

create table public.duplicate_candidates (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null references public.organizations (id) on delete cascade,
  entity_type text not null check (entity_type in ('contact','company','property')),
  entity_a    uuid not null,
  entity_b    uuid not null,
  score       numeric(5,2) not null check (score between 0 and 100),
  reasons     text[] not null default '{}',
  status      text not null default 'open' check (status in ('open','merged','not_duplicate')),
  reviewed_by uuid references auth.users (id) on delete set null,
  reviewed_at timestamptz,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  created_by  uuid references auth.users (id) on delete set null,
  updated_by  uuid references auth.users (id) on delete set null,
  check (entity_a < entity_b),
  unique (org_id, entity_type, entity_a, entity_b)
);
create index duplicate_candidates_open_idx on public.duplicate_candidates (org_id, entity_type) where status = 'open';

-- Flag possible duplicate contacts on insert or name change (never merges).
create or replace function private.tg_contact_duplicates()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.deleted_at is not null or new.full_name = '' then
    return new;
  end if;
  insert into public.duplicate_candidates (org_id, entity_type, entity_a, entity_b, score, reasons, created_by, updated_by)
  select new.org_id, 'contact', least(new.id, c.id), greatest(new.id, c.id),
         round((extensions.similarity(lower(c.full_name), lower(new.full_name)) * 100)::numeric, 2),
         array['similar_name'], (select auth.uid()), (select auth.uid())
  from public.contacts c
  where c.org_id = new.org_id and c.id <> new.id and c.deleted_at is null
    and extensions.similarity(lower(c.full_name), lower(new.full_name)) >= 0.8
  on conflict (org_id, entity_type, entity_a, entity_b) do nothing;
  return new;
end
$$;
create trigger contacts_duplicates after insert or update of first_name, last_name on public.contacts
  for each row execute function private.tg_contact_duplicates();

-- Same email or phone on another contact is a strong duplicate signal.
create or replace function private.tg_contact_point_duplicates()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_table_name = 'contact_phones' then
    insert into public.duplicate_candidates (org_id, entity_type, entity_a, entity_b, score, reasons)
    select new.org_id, 'contact', least(new.contact_id, p.contact_id), greatest(new.contact_id, p.contact_id), 95, array['same_phone']
    from public.contact_phones p
    where p.org_id = new.org_id and p.e164 = new.e164 and p.contact_id <> new.contact_id
    on conflict (org_id, entity_type, entity_a, entity_b) do update
      set score = greatest(public.duplicate_candidates.score, excluded.score),
          reasons = (select array_agg(distinct r) from unnest(public.duplicate_candidates.reasons || excluded.reasons) r);
  end if;
  return new;
end
$$;
create trigger contact_phones_duplicates after insert or update of e164 on public.contact_phones
  for each row execute function private.tg_contact_point_duplicates();

------------------------------------------------------------------------
-- Triggers, assignee checks, RLS
------------------------------------------------------------------------
create trigger companies_assignee_member before insert or update of assigned_to on public.companies for each row execute function private.tg_assignee_is_member();
create trigger contacts_assignee_member  before insert or update of assigned_to on public.contacts  for each row execute function private.tg_assignee_is_member();
create trigger leads_assignee_member     before insert or update of assigned_to on public.leads     for each row execute function private.tg_assignee_is_member();

select private.install_standard_triggers(t) from unnest(array[
  'public.companies','public.contacts','public.contact_emails','public.contact_phones','public.company_contacts',
  'public.contact_roles','public.contact_relationships','public.leads','public.contact_preferences',
  'public.contact_lists','public.duplicate_candidates']::regclass[]) t;

select private.apply_rls('public.companies', 'standard', 'assigned_to');
select private.apply_rls('public.contacts', 'standard', 'assigned_to');
select private.apply_rls('public.leads', 'standard', 'assigned_to');
select private.apply_rls(t, 'standard') from unnest(array[
  'public.contact_emails','public.contact_phones','public.company_contacts','public.contact_roles',
  'public.contact_relationships','public.contact_preferences','public.contact_lists','public.duplicate_candidates']::regclass[]) t;
select private.apply_rls('public.contact_tags', 'link');
select private.apply_rls('public.contact_list_members', 'link');
select private.apply_rls('public.lead_status_history', 'history');

-- Contact points are removable (a wrong email must be deletable); everything else soft-deletes.
grant delete on public.contact_emails, public.contact_phones, public.contact_roles, public.company_contacts to authenticated;
create policy contact_emails_delete  on public.contact_emails  for delete to authenticated using ((select private.can_edit(org_id, created_by)));
create policy contact_phones_delete  on public.contact_phones  for delete to authenticated using ((select private.can_edit(org_id, created_by)));
create policy contact_roles_delete   on public.contact_roles   for delete to authenticated using ((select private.can_edit(org_id, created_by)));
create policy company_contacts_delete on public.company_contacts for delete to authenticated using ((select private.can_edit(org_id, created_by)));

revoke execute on all functions in schema private from public, anon, authenticated;
grant execute on function private.user_org_ids()                          to authenticated;
grant execute on function private.is_member(uuid)                         to authenticated;
grant execute on function private.has_role(uuid, public.org_role[])       to authenticated;
grant execute on function private.is_admin(uuid)                          to authenticated;
grant execute on function private.can_write(uuid)                         to authenticated;
grant execute on function private.can_edit(uuid, uuid, uuid)              to authenticated;
grant execute on function private.can_soft_delete(uuid, uuid)             to authenticated;
grant execute on function private.can_see_deleted(uuid)                   to authenticated;
grant execute on function private.can_see_row(uuid, timestamptz, uuid)    to authenticated;
grant execute on function private.shares_org(uuid)                        to authenticated;
grant execute on function private.try_uuid(text)                          to authenticated;
