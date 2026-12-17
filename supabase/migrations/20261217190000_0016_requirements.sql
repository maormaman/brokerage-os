-- 0016 Client requirements (tenant and buyer needs)
-- Rollback: supabase/rollback/0016_down.sql
-- The matching engine (scoring models, match runs, matches) comes in Phase 4.

create type public.requirement_status as enum ('draft','active','searching','touring','negotiating','fulfilled','paused','closed');
create type public.requirement_transaction as enum ('lease','purchase');
create type public.financial_qualification as enum ('unknown','pending','qualified','not_qualified');

create table public.client_requirements (
  id                        uuid primary key default gen_random_uuid(),
  org_id                    uuid not null references public.organizations (id) on delete cascade,
  company_id                uuid,
  contact_id                uuid,
  lead_id                   uuid,
  title                     text not null check (length(btrim(title)) > 0),
  transaction_type          public.requirement_transaction not null default 'lease',
  business_concept          text,
  retail_category_code      text references public.retail_categories (code),
  min_sf                    numeric(12,2) check (min_sf > 0),
  max_sf                    numeric(12,2) check (max_sf > 0),
  max_rent                  numeric(12,4) check (max_rent > 0),
  rent_basis                public.rent_basis,
  max_purchase_price        numeric(14,2) check (max_purchase_price > 0),
  currency                  char(3) not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
  min_frontage_ft           numeric(8,2) check (min_frontage_ft > 0),
  parking_requirement       text,
  foot_traffic_requirement  text,
  co_tenancy_preferences    text,
  demographic_preferences   jsonb,
  restaurant_requirements   text,
  needs_restaurant_ready    boolean,
  needs_venting             boolean,
  needs_drive_thru          boolean,
  target_open_on            date,
  expansion_plan            text,
  deal_breakers             text,
  financial_qualification   public.financial_qualification not null default 'unknown',
  status                    public.requirement_status not null default 'draft',
  assigned_to               uuid references auth.users (id) on delete set null,
  search_tsv                tsvector generated always as (
                              to_tsvector('english', coalesce(title,'') || ' ' || coalesce(business_concept,'') || ' ' || coalesce(deal_breakers,''))
                            ) stored,
  created_at                timestamptz not null default now(),
  updated_at                timestamptz not null default now(),
  created_by                uuid references auth.users (id) on delete set null,
  updated_by                uuid references auth.users (id) on delete set null,
  deleted_at                timestamptz,
  deleted_by                uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  check (company_id is not null or contact_id is not null),
  check (min_sf is null or max_sf is null or max_sf >= min_sf),
  check (max_rent is null or rent_basis is not null),
  check (transaction_type = 'purchase' or max_purchase_price is null),
  check (transaction_type = 'lease' or max_rent is null),
  foreign key (org_id, company_id) references public.companies (org_id, id),
  foreign key (org_id, contact_id) references public.contacts (org_id, id),
  foreign key (org_id, lead_id)    references public.leads (org_id, id)
);
create index client_requirements_org_status_idx on public.client_requirements (org_id, status) where deleted_at is null;
create index client_requirements_search_idx     on public.client_requirements using gin (search_tsv);
create index client_requirements_assigned_idx   on public.client_requirements (assigned_to) where deleted_at is null;

alter table public.leads add constraint leads_converted_requirement_fk
  foreign key (org_id, converted_requirement_id) references public.client_requirements (org_id, id);

create table public.requirement_locations (
  id             uuid primary key default gen_random_uuid(),
  org_id         uuid not null,
  requirement_id uuid not null,
  market_id      uuid,
  submarket_id   uuid,
  area           extensions.geography(MultiPolygon, 4326),
  center         extensions.geography(Point, 4326),
  radius_m       integer check (radius_m > 0),
  is_hard        boolean not null default false,
  weight         smallint not null default 1 check (weight between 0 and 10),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  created_by     uuid references auth.users (id) on delete set null,
  updated_by     uuid references auth.users (id) on delete set null,
  check (num_nonnulls(market_id, submarket_id, area, center) >= 1),
  check ((center is null) = (radius_m is null)),
  foreign key (org_id, requirement_id) references public.client_requirements (org_id, id) on delete cascade,
  foreign key (org_id, market_id)      references public.markets (org_id, id),
  foreign key (org_id, submarket_id)   references public.submarkets (org_id, id)
);
create index requirement_locations_area_gix   on public.requirement_locations using gist (area);
create index requirement_locations_center_gix on public.requirement_locations using gist (center);

create table public.requirement_property_types (
  org_id             uuid not null,
  requirement_id     uuid not null,
  property_type_code text not null references public.property_types (code),
  is_hard            boolean not null default false,
  created_at         timestamptz not null default now(),
  created_by         uuid references auth.users (id) on delete set null default auth.uid(),
  primary key (requirement_id, property_type_code),
  foreign key (org_id, requirement_id) references public.client_requirements (org_id, id) on delete cascade
);

-- Any other criterion. Operators are fixed; values are validated by the matching engine in Phase 4.
create table public.requirement_preferences (
  id             uuid primary key default gen_random_uuid(),
  org_id         uuid not null,
  requirement_id uuid not null,
  criterion_code text not null check (criterion_code ~ '^[a-z][a-z0-9_]*$'),
  operator       text not null check (operator in ('eq','neq','gte','lte','between','in','not_in','exists','not_exists')),
  value          jsonb,
  is_hard        boolean not null default false,
  weight         smallint not null default 1 check (weight between 0 and 10),
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  created_by     uuid references auth.users (id) on delete set null,
  updated_by     uuid references auth.users (id) on delete set null,
  check (operator in ('exists','not_exists') or value is not null),
  foreign key (org_id, requirement_id) references public.client_requirements (org_id, id) on delete cascade
);

create table public.requirement_status_history (
  id             bigint generated always as identity primary key,
  org_id         uuid not null,
  requirement_id uuid not null,
  from_status    text,
  to_status      text not null,
  changed_by     uuid references auth.users (id) on delete set null,
  changed_at     timestamptz not null default now(),
  reason         text,
  foreign key (org_id, requirement_id) references public.client_requirements (org_id, id) on delete cascade
);
create index requirement_status_history_idx on public.requirement_status_history (requirement_id, changed_at desc);

-- Requirement lifecycle
--   draft -> active; the working states (active, searching, touring, negotiating) move freely among themselves;
--   any open state -> paused or closed; paused returns only to the state it paused from (rule trigger);
--   negotiating -> fulfilled needs a linked deal (rule trigger, Phase 2 deals); fulfilled -> closed;
--   closed reopens to active only by an owner or admin, with a reason.
insert into private.status_transitions (lifecycle, from_status, to_status)
select 'requirement', f, t
from unnest(array['draft','active','searching','touring','negotiating']) f
cross join unnest(array['active','searching','touring','negotiating']) t
where f <> t;
insert into private.status_transitions (lifecycle, from_status, to_status)
select 'requirement', f, t
from unnest(array['draft','active','searching','touring','negotiating']) f
cross join unnest(array['paused','closed']) t;
insert into private.status_transitions (lifecycle, from_status, to_status)
select 'requirement', 'paused', t from unnest(array['draft','active','searching','touring','negotiating','closed']) t;
insert into private.status_transitions (lifecycle, from_status, to_status) values
  ('requirement','negotiating','fulfilled'), ('requirement','touring','fulfilled'), ('requirement','fulfilled','closed');
insert into private.status_transitions (lifecycle, from_status, to_status, requires_reason, admin_only) values
  ('requirement','closed','active', true, true);

create trigger client_requirements_status_transition after insert or update of status on public.client_requirements
  for each row execute function private.tg_status_transition('requirement', 'status', 'requirement_status_history', 'requirement_id');

-- Paused returns to its prior state. Fulfilled needs a deal (checked once deals exist, see 0017).
create or replace function private.tg_requirement_status_rules()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_prior text;
begin
  if new.status is not distinct from old.status then
    return new;
  end if;
  if old.status = 'paused' and new.status <> 'closed' then
    select h.from_status into v_prior from public.requirement_status_history h
    where h.requirement_id = new.id and h.to_status = 'paused' order by h.id desc limit 1;
    if v_prior is not null and new.status::text <> v_prior then
      raise exception 'a paused requirement returns to its prior status (%)', v_prior using errcode = '23514';
    end if;
  end if;
  if new.status = 'fulfilled' and to_regclass('public.deals') is not null then
    if not exists (select 1 from public.deals d where d.requirement_id = new.id and d.deleted_at is null) then
      raise exception 'a requirement is fulfilled only with a linked deal' using errcode = '23514';
    end if;
  end if;
  return new;
end
$$;
create trigger client_requirements_status_rules before update of status on public.client_requirements
  for each row execute function private.tg_requirement_status_rules();
create trigger client_requirements_assignee_member before insert or update of assigned_to on public.client_requirements
  for each row execute function private.tg_assignee_is_member();

select private.install_standard_triggers(t) from unnest(array[
  'public.client_requirements','public.requirement_locations','public.requirement_preferences']::regclass[]) t;
select private.apply_rls('public.client_requirements', 'standard', 'assigned_to');
select private.apply_rls(t, 'standard') from unnest(array['public.requirement_locations','public.requirement_preferences']::regclass[]) t;
select private.apply_rls('public.requirement_property_types', 'link');
select private.apply_rls('public.requirement_status_history', 'history');
