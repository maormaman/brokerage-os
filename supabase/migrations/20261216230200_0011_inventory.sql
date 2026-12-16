-- 0011 Property intelligence and inventory
-- Rollback: supabase/rollback/0011_down.sql

create type public.space_status    as enum ('unknown','available','coming_available','occupied','under_negotiation','under_loi','under_lease','leased','off_market');
create type public.property_status as enum ('active','off_market','under_redevelopment','under_construction','demolished','unknown');
create type public.rent_basis      as enum ('per_sf_year','per_sf_month','per_month','per_year');
create type public.lease_structure as enum ('nnn','modified_gross','full_service_gross','gross','absolute_net','percentage','other');

------------------------------------------------------------------------
-- shopping_centers
------------------------------------------------------------------------
create table public.shopping_centers (
  id             uuid primary key default gen_random_uuid(),
  org_id         uuid not null references public.organizations (id) on delete cascade,
  name           text not null check (length(btrim(name)) > 0),
  center_type    text references public.property_types (code),
  address_id     uuid,
  gla_sf         numeric(12,2) check (gla_sf > 0),
  anchor_tenants text[],
  parking_spaces integer check (parking_spaces >= 0),
  parking_ratio  numeric(6,2) check (parking_ratio >= 0),
  year_built     smallint check (year_built between 1800 and 2100),
  market_id      uuid,
  submarket_id   uuid,
  website        text,
  source         text,
  verified_at    timestamptz,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  created_by     uuid references auth.users (id) on delete set null,
  updated_by     uuid references auth.users (id) on delete set null,
  deleted_at     timestamptz,
  deleted_by     uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  foreign key (org_id, address_id)   references public.addresses (org_id, id),
  foreign key (org_id, market_id)    references public.markets (org_id, id),
  foreign key (org_id, submarket_id) references public.submarkets (org_id, id)
);
create index shopping_centers_name_trgm_idx on public.shopping_centers using gin (name extensions.gin_trgm_ops);

------------------------------------------------------------------------
-- properties
------------------------------------------------------------------------
create table public.properties (
  id                    uuid primary key default gen_random_uuid(),
  org_id                uuid not null references public.organizations (id) on delete cascade,
  name                  text,
  address_id            uuid not null,
  location              extensions.geography(Point, 4326),
  property_type_code    text references public.property_types (code),
  property_subtype_code text references public.property_types (code),
  zoning_code           text,
  building_sf           numeric(12,2) check (building_sf > 0),
  lot_sf                numeric(14,2) check (lot_sf > 0),
  year_built            smallint check (year_built between 1800 and 2100),
  year_renovated        smallint check (year_renovated between 1800 and 2100),
  parking_spaces        integer check (parking_spaces >= 0),
  parking_ratio         numeric(6,2) check (parking_ratio >= 0),
  occupancy_pct         numeric(5,2) check (occupancy_pct between 0 and 100),
  market_id             uuid,
  submarket_id          uuid,
  shopping_center_id    uuid,
  status                public.property_status not null default 'active',
  source                text not null default 'manual',
  verified_at           timestamptz,
  verification_status   public.verification_status not null default 'unverified',
  search_tsv            tsvector generated always as (to_tsvector('simple', coalesce(name,'') || ' ' || coalesce(zoning_code,''))) stored,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now(),
  created_by            uuid references auth.users (id) on delete set null,
  updated_by            uuid references auth.users (id) on delete set null,
  deleted_at            timestamptz,
  deleted_by            uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  foreign key (org_id, address_id)         references public.addresses (org_id, id),
  foreign key (org_id, market_id)          references public.markets (org_id, id),
  foreign key (org_id, submarket_id)       references public.submarkets (org_id, id),
  foreign key (org_id, shopping_center_id) references public.shopping_centers (org_id, id)
);
create index properties_location_gix    on public.properties using gist (location);
create index properties_org_type_idx    on public.properties (org_id, property_type_code) where deleted_at is null;
create index properties_center_idx      on public.properties (shopping_center_id) where shopping_center_id is not null;
create index properties_submarket_idx   on public.properties (org_id, submarket_id) where deleted_at is null;
create index properties_search_idx      on public.properties using gin (search_tsv);
create index properties_name_trgm_idx   on public.properties using gin (name extensions.gin_trgm_ops);
create unique index properties_org_address_uidx on public.properties (org_id, address_id) where deleted_at is null;

-- properties.location follows the address unless set explicitly.
create or replace function private.tg_property_location()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.location is null or (tg_op = 'UPDATE' and new.address_id is distinct from old.address_id and new.location is not distinct from old.location) then
    select a.location into new.location from public.addresses a where a.id = new.address_id;
  end if;
  return new;
end
$$;
create trigger properties_location before insert or update of address_id, location on public.properties
  for each row execute function private.tg_property_location();

create table public.property_status_history (
  id          bigint generated always as identity primary key,
  org_id      uuid not null,
  property_id uuid not null,
  from_status text,
  to_status   text not null,
  changed_by  uuid references auth.users (id) on delete set null,
  changed_at  timestamptz not null default now(),
  reason      text,
  foreign key (org_id, property_id) references public.properties (org_id, id) on delete cascade
);
create index property_status_history_idx on public.property_status_history (property_id, changed_at desc);

insert into private.status_transitions (lifecycle, from_status, to_status)
select 'property', f, t
from unnest(enum_range(null::public.property_status)::text[]) f
cross join unnest(enum_range(null::public.property_status)::text[]) t
where f <> t and f <> 'demolished';

create trigger properties_status_transition after insert or update of status on public.properties
  for each row execute function private.tg_status_transition('property', 'status', 'property_status_history', 'property_id');

------------------------------------------------------------------------
-- parcels
------------------------------------------------------------------------
create table public.parcels (
  id            uuid primary key default gen_random_uuid(),
  org_id        uuid not null references public.organizations (id) on delete cascade,
  apn           text not null check (length(btrim(apn)) > 0),
  county_fips   char(5) check (county_fips ~ '^[0-9]{5}$'),
  county        text,
  state         char(2) check (state ~ '^[A-Z]{2}$'),
  boundary      extensions.geography(MultiPolygon, 4326),
  land_use_code text,
  land_use_desc text,
  lot_sf        numeric(14,2) check (lot_sf > 0),
  source        text not null default 'manual',
  verified_at   timestamptz,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  created_by    uuid references auth.users (id) on delete set null,
  updated_by    uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  unique (org_id, county_fips, apn)
);
create index parcels_boundary_gix on public.parcels using gist (boundary);
comment on column public.parcels.apn is 'Assessor parcel number (the folio in Miami-Dade).';

create table public.property_parcels (
  org_id      uuid not null,
  property_id uuid not null,
  parcel_id   uuid not null,
  created_at  timestamptz not null default now(),
  created_by  uuid references auth.users (id) on delete set null default auth.uid(),
  primary key (property_id, parcel_id),
  foreign key (org_id, property_id) references public.properties (org_id, id) on delete cascade,
  foreign key (org_id, parcel_id)   references public.parcels (org_id, id) on delete cascade
);
create index property_parcels_parcel_idx on public.property_parcels (parcel_id);

------------------------------------------------------------------------
-- dated relationships: ownership, management
------------------------------------------------------------------------
create table public.property_ownership (
  id                  uuid primary key default gen_random_uuid(),
  org_id              uuid not null,
  property_id         uuid not null,
  owner_company_id    uuid,
  owner_contact_id    uuid,
  ownership_pct       numeric(5,2) check (ownership_pct > 0 and ownership_pct <= 100),
  valid_from          date,
  valid_to            date,
  acquired_price      numeric(14,2) check (acquired_price >= 0),
  currency            char(3) not null default 'USD',
  source              text not null default 'manual',
  verification_status public.verification_status not null default 'unverified',
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  created_by          uuid references auth.users (id) on delete set null,
  updated_by          uuid references auth.users (id) on delete set null,
  check ((owner_company_id is not null) <> (owner_contact_id is not null)),
  check (valid_to is null or valid_from is null or valid_to >= valid_from),
  foreign key (org_id, property_id)      references public.properties (org_id, id) on delete cascade,
  foreign key (org_id, owner_company_id) references public.companies (org_id, id),
  foreign key (org_id, owner_contact_id) references public.contacts (org_id, id)
);
create index property_ownership_property_idx on public.property_ownership (property_id, valid_from desc);
create index property_ownership_company_idx  on public.property_ownership (owner_company_id) where owner_company_id is not null;
create index property_ownership_contact_idx  on public.property_ownership (owner_contact_id) where owner_contact_id is not null;

create table public.property_managers (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null,
  property_id uuid not null,
  company_id  uuid,
  contact_id  uuid,
  valid_from  date,
  valid_to    date,
  source      text not null default 'manual',
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  created_by  uuid references auth.users (id) on delete set null,
  updated_by  uuid references auth.users (id) on delete set null,
  check (company_id is not null or contact_id is not null),
  check (valid_to is null or valid_from is null or valid_to >= valid_from),
  foreign key (org_id, property_id) references public.properties (org_id, id) on delete cascade,
  foreign key (org_id, company_id)  references public.companies (org_id, id),
  foreign key (org_id, contact_id)  references public.contacts (org_id, id)
);
create index property_managers_property_idx on public.property_managers (property_id);

------------------------------------------------------------------------
-- spaces
------------------------------------------------------------------------
create table public.property_spaces (
  id                       uuid primary key default gen_random_uuid(),
  org_id                   uuid not null,
  property_id              uuid not null,
  suite                    text not null check (length(btrim(suite)) > 0),
  floor                    text,
  total_sf                 numeric(12,2) check (total_sf > 0),
  available_sf             numeric(12,2) check (available_sf > 0),
  min_divisible_sf         numeric(12,2) check (min_divisible_sf > 0),
  max_contiguous_sf        numeric(12,2) check (max_contiguous_sf > 0),
  frontage_ft              numeric(8,2) check (frontage_ft > 0),
  depth_ft                 numeric(8,2) check (depth_ft > 0),
  ceiling_height_ft        numeric(6,2) check (ceiling_height_ft > 0),
  existing_use             text,
  former_tenant_company_id uuid,
  permitted_uses           text[],
  restrictions             text,
  exclusives               text,
  restaurant_ready         boolean,
  grease_trap              boolean,
  venting                  boolean,
  outdoor_seating          boolean,
  delivery_access          boolean,
  drive_thru               boolean,
  end_cap                  boolean,
  availability_status      public.space_status not null default 'unknown',
  available_on             date,
  last_verified_at         timestamptz,
  confidence               numeric(4,3) check (confidence between 0 and 1),
  source                   text not null default 'manual',
  search_tsv               tsvector generated always as (
                             to_tsvector('simple', coalesce(suite,'') || ' ' || coalesce(existing_use,'') || ' ' || coalesce(restrictions,'') || ' ' || coalesce(exclusives,''))
                           ) stored,
  created_at               timestamptz not null default now(),
  updated_at               timestamptz not null default now(),
  created_by               uuid references auth.users (id) on delete set null,
  updated_by               uuid references auth.users (id) on delete set null,
  deleted_at               timestamptz,
  deleted_by               uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  check (min_divisible_sf is null or available_sf is null or min_divisible_sf <= available_sf),
  check (available_sf is null or total_sf is null or available_sf <= total_sf),
  foreign key (org_id, property_id)              references public.properties (org_id, id),
  foreign key (org_id, former_tenant_company_id) references public.companies (org_id, id)
);
create unique index property_spaces_suite_uidx on public.property_spaces (property_id, lower(suite)) where deleted_at is null;
create index property_spaces_status_idx on public.property_spaces (org_id, availability_status, available_sf) where deleted_at is null;
create index property_spaces_search_idx on public.property_spaces using gin (search_tsv);
create index property_spaces_uses_idx   on public.property_spaces using gin (permitted_uses);

create table public.space_status_history (
  id          bigint generated always as identity primary key,
  org_id      uuid not null,
  space_id    uuid not null,
  from_status text,
  to_status   text not null,
  changed_by  uuid references auth.users (id) on delete set null,
  changed_at  timestamptz not null default now(),
  reason      text,
  foreign key (org_id, space_id) references public.property_spaces (org_id, id) on delete cascade
);
create index space_status_history_idx on public.space_status_history (space_id, changed_at desc);

-- Space lifecycle
insert into private.status_transitions (lifecycle, from_status, to_status)
select 'space', f, t from (values
  ('available','coming_available'), ('coming_available','available'),
  ('available','under_negotiation'), ('coming_available','under_negotiation'),
  ('under_negotiation','under_loi'), ('under_loi','under_lease'), ('under_lease','leased'),
  ('available','under_loi'), ('under_negotiation','under_lease'),
  ('under_negotiation','available'), ('under_loi','available'), ('under_lease','available'),
  ('under_negotiation','coming_available'), ('under_loi','coming_available'),
  ('leased','occupied'), ('occupied','leased'),
  ('leased','coming_available'), ('occupied','coming_available'),
  ('leased','available'), ('occupied','available')
) v(f, t);
insert into private.status_transitions (lifecycle, from_status, to_status)
select 'space', f, t
from unnest(enum_range(null::public.space_status)::text[]) f
cross join unnest(array['off_market','unknown']) t
where f <> t
on conflict do nothing;
insert into private.status_transitions (lifecycle, from_status, to_status)
select 'space', f, t
from unnest(array['unknown','off_market']) f
cross join unnest(enum_range(null::public.space_status)::text[]) t
where f <> t
on conflict do nothing;

create trigger property_spaces_status_transition after insert or update of availability_status on public.property_spaces
  for each row execute function private.tg_status_transition('space', 'availability_status', 'space_status_history', 'space_id');

------------------------------------------------------------------------
-- tenancy over time
------------------------------------------------------------------------
create table public.property_tenants (
  id                  uuid primary key default gen_random_uuid(),
  org_id              uuid not null,
  property_id         uuid not null,
  space_id            uuid,
  tenant_company_id   uuid not null,
  lease_start         date,
  lease_end           date,
  sf                  numeric(12,2) check (sf > 0),
  rent_amount         numeric(12,4) check (rent_amount >= 0),
  rent_basis          public.rent_basis,
  lease_structure     public.lease_structure,
  currency            char(3) not null default 'USD',
  is_estimated        boolean not null default false,
  source              text not null default 'manual',
  verification_status public.verification_status not null default 'unverified',
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  created_by          uuid references auth.users (id) on delete set null,
  updated_by          uuid references auth.users (id) on delete set null,
  check (lease_end is null or lease_start is null or lease_end >= lease_start),
  check (rent_amount is null or rent_basis is not null),
  foreign key (org_id, property_id)       references public.properties (org_id, id) on delete cascade,
  foreign key (org_id, space_id)          references public.property_spaces (org_id, id),
  foreign key (org_id, tenant_company_id) references public.companies (org_id, id),
  constraint property_tenants_no_overlap exclude using gist (
    space_id with =,
    daterange(lease_start, coalesce(lease_end, 'infinity'::date), '[]') with &&
  ) where (space_id is not null and lease_start is not null)
);
create index property_tenants_property_idx on public.property_tenants (property_id);
create index property_tenants_company_idx  on public.property_tenants (tenant_company_id);
create index property_tenants_expiry_idx   on public.property_tenants (org_id, lease_end) where lease_end is not null;

-- A space can only be marked leased when a tenancy record exists for it.
create or replace function private.tg_space_leased_requires_tenant()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.availability_status = 'leased'
     and (tg_op = 'INSERT' or old.availability_status is distinct from 'leased')
     and not exists (select 1 from public.property_tenants t where t.space_id = new.id and t.lease_start is not null) then
    raise exception 'a space can be marked leased only after a tenant record with a lease start date exists' using errcode = '23514';
  end if;
  return new;
end
$$;
create trigger property_spaces_leased_requires_tenant before insert or update of availability_status on public.property_spaces
  for each row execute function private.tg_space_leased_requires_tenant();

------------------------------------------------------------------------
-- features, valuations, transactions, taxes, neighbors
------------------------------------------------------------------------
create table public.property_features (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null,
  property_id  uuid,
  space_id     uuid,
  feature_code text not null,
  value        text,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  created_by   uuid references auth.users (id) on delete set null,
  updated_by   uuid references auth.users (id) on delete set null,
  check ((property_id is not null) <> (space_id is not null)),
  foreign key (org_id, property_id) references public.properties (org_id, id) on delete cascade,
  foreign key (org_id, space_id)    references public.property_spaces (org_id, id) on delete cascade
);
create index property_features_property_idx on public.property_features (property_id) where property_id is not null;
create index property_features_space_idx    on public.property_features (space_id) where space_id is not null;

create table public.property_valuations (
  id             uuid primary key default gen_random_uuid(),
  org_id         uuid not null,
  property_id    uuid not null,
  valuation_type text not null check (valuation_type in ('assessed','just_value','market','broker_opinion','appraisal')),
  amount         numeric(14,2) not null check (amount >= 0),
  currency       char(3) not null default 'USD',
  as_of          date not null,
  source         text not null default 'manual',
  verification_status public.verification_status not null default 'unverified',
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  created_by     uuid references auth.users (id) on delete set null,
  updated_by     uuid references auth.users (id) on delete set null,
  unique (property_id, valuation_type, as_of),
  foreign key (org_id, property_id) references public.properties (org_id, id) on delete cascade
);

create table public.property_transactions (
  id                uuid primary key default gen_random_uuid(),
  org_id            uuid not null,
  property_id       uuid not null,
  transaction_type  text not null check (transaction_type in ('sale','refinance','ground_lease','transfer','foreclosure','other')),
  recorded_on       date not null,
  price             numeric(14,2) check (price >= 0),
  currency          char(3) not null default 'USD',
  buyer_company_id  uuid,
  seller_company_id uuid,
  document_number   text,
  source            text not null default 'manual',
  verification_status public.verification_status not null default 'unverified',
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  created_by        uuid references auth.users (id) on delete set null,
  updated_by        uuid references auth.users (id) on delete set null,
  foreign key (org_id, property_id)       references public.properties (org_id, id) on delete cascade,
  foreign key (org_id, buyer_company_id)  references public.companies (org_id, id),
  foreign key (org_id, seller_company_id) references public.companies (org_id, id)
);
create index property_transactions_property_idx on public.property_transactions (property_id, recorded_on desc);

create table public.property_tax_records (
  id             uuid primary key default gen_random_uuid(),
  org_id         uuid not null,
  property_id    uuid not null,
  parcel_id      uuid,
  tax_year       smallint not null check (tax_year between 1900 and 2100),
  assessed_value numeric(14,2) check (assessed_value >= 0),
  taxable_value  numeric(14,2) check (taxable_value >= 0),
  tax_amount     numeric(14,2) check (tax_amount >= 0),
  currency       char(3) not null default 'USD',
  source         text not null default 'manual',
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  created_by     uuid references auth.users (id) on delete set null,
  updated_by     uuid references auth.users (id) on delete set null,
  foreign key (org_id, property_id) references public.properties (org_id, id) on delete cascade,
  foreign key (org_id, parcel_id)   references public.parcels (org_id, id)
);
create unique index property_tax_records_uidx on public.property_tax_records (property_id, coalesce(parcel_id, '00000000-0000-0000-0000-000000000000'::uuid), tax_year);

create table public.neighboring_businesses (
  id                uuid primary key default gen_random_uuid(),
  org_id            uuid not null,
  property_id       uuid not null,
  business_name     text not null,
  category          text,
  company_id        uuid,
  location          extensions.geography(Point, 4326),
  distance_m        numeric(10,2) check (distance_m >= 0),
  provider          text not null default 'manual',
  provider_place_id text,
  observed_at       timestamptz not null default now(),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  created_by        uuid references auth.users (id) on delete set null,
  updated_by        uuid references auth.users (id) on delete set null,
  foreign key (org_id, property_id) references public.properties (org_id, id) on delete cascade,
  foreign key (org_id, company_id)  references public.companies (org_id, id)
);
create index neighboring_businesses_property_idx on public.neighboring_businesses (property_id, distance_m);
create unique index neighboring_businesses_place_uidx on public.neighboring_businesses (property_id, provider, provider_place_id) where provider_place_id is not null;

------------------------------------------------------------------------
-- Triggers and RLS
------------------------------------------------------------------------
select private.install_standard_triggers(t) from unnest(array[
  'public.shopping_centers','public.properties','public.parcels','public.property_ownership','public.property_managers',
  'public.property_spaces','public.property_tenants','public.property_features','public.property_valuations',
  'public.property_transactions','public.property_tax_records','public.neighboring_businesses']::regclass[]) t;

select private.apply_rls(t, 'standard') from unnest(array[
  'public.shopping_centers','public.properties','public.parcels','public.property_ownership','public.property_managers',
  'public.property_spaces','public.property_tenants','public.property_features','public.property_valuations',
  'public.property_transactions','public.property_tax_records','public.neighboring_businesses']::regclass[]) t;
select private.apply_rls('public.property_parcels', 'link');
select private.apply_rls('public.property_status_history', 'history');
select private.apply_rls('public.space_status_history', 'history');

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
