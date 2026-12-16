-- 0012 Listings
-- Rollback: supabase/rollback/0012_down.sql

create type public.listing_status as enum ('draft','pending_agreement','active','marketing','under_negotiation','under_loi','under_contract','leased','sold','expired','withdrawn');
create type public.listing_transaction_type as enum ('lease','sale');
create type public.listing_exclusivity as enum ('exclusive','non_exclusive','open');
create type public.commission_basis as enum ('aggregate_base_rent','first_year_rent','sale_price','flat','per_sf','other');

create table public.listings (
  id                  uuid primary key default gen_random_uuid(),
  org_id              uuid not null references public.organizations (id) on delete cascade,
  property_id         uuid not null,
  transaction_type    public.listing_transaction_type not null,
  exclusivity         public.listing_exclusivity not null default 'exclusive',
  status              public.listing_status not null default 'draft',
  title               text,
  asking_price        numeric(14,2) check (asking_price > 0),
  asking_rent         numeric(12,4) check (asking_rent > 0),
  rent_basis          public.rent_basis,
  lease_structure     public.lease_structure,
  cam_amount          numeric(12,4) check (cam_amount >= 0),
  nnn_amount          numeric(12,4) check (nnn_amount >= 0),
  opex_basis          public.rent_basis,
  currency            char(3) not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
  starts_on           date,
  expires_on          date,
  landlord_company_id uuid,
  landlord_contact_id uuid,
  description         text,
  special_conditions  text,
  assigned_to         uuid references auth.users (id) on delete set null,
  search_tsv          tsvector generated always as (
                        to_tsvector('english', coalesce(title,'') || ' ' || coalesce(description,'') || ' ' || coalesce(special_conditions,''))
                      ) stored,
  created_at          timestamptz not null default now(),
  updated_at          timestamptz not null default now(),
  created_by          uuid references auth.users (id) on delete set null,
  updated_by          uuid references auth.users (id) on delete set null,
  deleted_at          timestamptz,
  deleted_by          uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  check (transaction_type = 'sale' or asking_price is null),
  check (transaction_type = 'lease' or asking_rent is null),
  check (asking_rent is null or rent_basis is not null),
  check ((cam_amount is null and nnn_amount is null) or opex_basis is not null),
  check (expires_on is null or starts_on is null or expires_on >= starts_on),
  foreign key (org_id, property_id)         references public.properties (org_id, id),
  foreign key (org_id, landlord_company_id) references public.companies (org_id, id),
  foreign key (org_id, landlord_contact_id) references public.contacts (org_id, id)
);
create index listings_org_status_idx  on public.listings (org_id, status) where deleted_at is null;
create index listings_expires_idx     on public.listings (org_id, expires_on) where deleted_at is null and status in ('active','marketing','under_negotiation','under_loi','under_contract');
create index listings_property_idx    on public.listings (property_id);
create index listings_landlord_co_idx on public.listings (landlord_company_id) where landlord_company_id is not null;
create index listings_landlord_ct_idx on public.listings (landlord_contact_id) where landlord_contact_id is not null;
create index listings_search_idx      on public.listings using gin (search_tsv);
create index listings_assigned_idx    on public.listings (assigned_to) where deleted_at is null;

alter table public.leads add constraint leads_converted_listing_fk
  foreign key (org_id, converted_listing_id) references public.listings (org_id, id);

create table public.listing_spaces (
  org_id     uuid not null,
  listing_id uuid not null,
  space_id   uuid not null,
  created_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null default auth.uid(),
  primary key (listing_id, space_id),
  foreign key (org_id, listing_id) references public.listings (org_id, id) on delete cascade,
  foreign key (org_id, space_id)   references public.property_spaces (org_id, id)
);
create index listing_spaces_space_idx on public.listing_spaces (space_id);

-- A listed space must belong to the listing's property.
create or replace function private.tg_listing_space_same_property()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (
    select 1 from public.listings l join public.property_spaces s on s.property_id = l.property_id
    where l.id = new.listing_id and s.id = new.space_id
  ) then
    raise exception 'space % is not part of the listing''s property', new.space_id using errcode = '23514';
  end if;
  return new;
end
$$;
create trigger listing_spaces_same_property before insert on public.listing_spaces
  for each row execute function private.tg_listing_space_same_property();

create table public.listing_agents (
  id         uuid primary key default gen_random_uuid(),
  org_id     uuid not null,
  listing_id uuid not null,
  user_id    uuid not null references auth.users (id) on delete cascade,
  role       text not null default 'lead' check (role in ('lead','co_list','support')),
  split_pct  numeric(5,2) check (split_pct between 0 and 100),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null,
  updated_by uuid references auth.users (id) on delete set null,
  unique (listing_id, user_id),
  foreign key (org_id, listing_id) references public.listings (org_id, id) on delete cascade
);
create index listing_agents_user_idx on public.listing_agents (user_id);

create or replace function private.tg_user_is_member()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if not exists (select 1 from public.organization_members m where m.org_id = new.org_id and m.user_id = new.user_id and m.status = 'active') then
    raise exception 'user must be an active member of the organization' using errcode = '23503';
  end if;
  return new;
end
$$;
create trigger listing_agents_member before insert or update of user_id on public.listing_agents
  for each row execute function private.tg_user_is_member();

create table public.listing_agreements (
  id                     uuid primary key default gen_random_uuid(),
  org_id                 uuid not null,
  listing_id             uuid not null,
  status                 text not null default 'draft' check (status in ('draft','sent','signed','expired','terminated')),
  signed_on              date,
  starts_on              date,
  expires_on             date,
  commission_basis       public.commission_basis,
  commission_pct         numeric(6,3) check (commission_pct >= 0 and commission_pct <= 100),
  commission_flat_amount numeric(14,2) check (commission_flat_amount >= 0),
  commission_terms       jsonb,
  protection_period_days integer check (protection_period_days >= 0),
  document_id            uuid,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  created_by             uuid references auth.users (id) on delete set null,
  updated_by             uuid references auth.users (id) on delete set null,
  check (status <> 'signed' or signed_on is not null),
  check (expires_on is null or starts_on is null or expires_on >= starts_on),
  foreign key (org_id, listing_id)  references public.listings (org_id, id) on delete cascade,
  foreign key (org_id, document_id) references public.documents (org_id, id)
);
create index listing_agreements_listing_idx on public.listing_agreements (listing_id);
create index listing_agreements_expires_idx on public.listing_agreements (org_id, expires_on) where status = 'signed';

create table public.listing_status_history (
  id          bigint generated always as identity primary key,
  org_id      uuid not null,
  listing_id  uuid not null,
  from_status text,
  to_status   text not null,
  changed_by  uuid references auth.users (id) on delete set null,
  changed_at  timestamptz not null default now(),
  reason      text,
  foreign key (org_id, listing_id) references public.listings (org_id, id) on delete cascade
);
create index listing_status_history_idx on public.listing_status_history (listing_id, changed_at desc);

create table public.listing_pricing_history (
  id              bigint generated always as identity primary key,
  org_id          uuid not null,
  listing_id      uuid not null,
  asking_price    numeric(14,2),
  asking_rent     numeric(12,4),
  rent_basis      public.rent_basis,
  lease_structure public.lease_structure,
  cam_amount      numeric(12,4),
  nnn_amount      numeric(12,4),
  currency        char(3) not null,
  effective_at    timestamptz not null default now(),
  changed_by      uuid references auth.users (id) on delete set null,
  foreign key (org_id, listing_id) references public.listings (org_id, id) on delete cascade
);
create index listing_pricing_history_idx on public.listing_pricing_history (listing_id, effective_at desc);

create or replace function private.tg_listing_pricing_history()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'INSERT' or (new.asking_price, new.asking_rent, new.rent_basis, new.lease_structure, new.cam_amount, new.nnn_amount, new.currency)
       is distinct from (old.asking_price, old.asking_rent, old.rent_basis, old.lease_structure, old.cam_amount, old.nnn_amount, old.currency) then
    insert into public.listing_pricing_history (org_id, listing_id, asking_price, asking_rent, rent_basis, lease_structure, cam_amount, nnn_amount, currency, changed_by)
    values (new.org_id, new.id, new.asking_price, new.asking_rent, new.rent_basis, new.lease_structure, new.cam_amount, new.nnn_amount, new.currency, (select auth.uid()));
  end if;
  return new;
end
$$;
create trigger listings_pricing_history after insert or update on public.listings
  for each row execute function private.tg_listing_pricing_history();

-- Listing lifecycle
insert into private.status_transitions (lifecycle, from_status, to_status)
select 'listing', f, t from (values
  ('draft','pending_agreement'), ('draft','active'), ('pending_agreement','draft'), ('pending_agreement','active'),
  ('active','marketing'), ('marketing','active'),
  ('active','under_negotiation'), ('marketing','under_negotiation'),
  ('under_negotiation','under_loi'), ('under_loi','under_contract'),
  ('active','under_loi'), ('marketing','under_loi'), ('under_negotiation','under_contract'),
  ('under_negotiation','active'), ('under_negotiation','marketing'),
  ('under_loi','active'), ('under_loi','marketing'),
  ('under_contract','active'), ('under_contract','marketing'),
  ('under_contract','leased'), ('under_contract','sold'), ('under_loi','leased'),
  ('expired','draft'), ('withdrawn','draft')
) v(f, t);
insert into private.status_transitions (lifecycle, from_status, to_status)
select 'listing', f, t
from unnest(array['draft','pending_agreement','active','marketing','under_negotiation','under_loi','under_contract']) f
cross join unnest(array['expired','withdrawn']) t
on conflict do nothing;

create trigger listings_status_transition after insert or update of status on public.listings
  for each row execute function private.tg_status_transition('listing', 'status', 'listing_status_history', 'listing_id');

-- Business rules on listing status
create or replace function private.tg_listing_status_rules()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if tg_op = 'UPDATE' and new.status is not distinct from old.status then
    return new;
  end if;
  if new.status in ('active','marketing') and (tg_op = 'INSERT' or old.status in ('draft','pending_agreement','expired','withdrawn')) then
    if not exists (select 1 from public.listing_agreements a where a.listing_id = new.id and a.status = 'signed') then
      raise exception 'a listing becomes active only with a signed listing agreement' using errcode = '23514';
    end if;
    if new.transaction_type = 'lease' and not exists (select 1 from public.listing_spaces s where s.listing_id = new.id) then
      raise exception 'a lease listing needs at least one space before it becomes active' using errcode = '23514';
    end if;
  end if;
  if new.status = 'leased' and new.transaction_type <> 'lease' then
    raise exception 'only lease listings can be marked leased' using errcode = '23514';
  end if;
  if new.status = 'sold' and new.transaction_type <> 'sale' then
    raise exception 'only sale listings can be marked sold' using errcode = '23514';
  end if;
  return new;
end
$$;
create trigger listings_status_rules before insert or update of status on public.listings
  for each row execute function private.tg_listing_status_rules();

create table public.listing_inquiries (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null,
  listing_id  uuid not null,
  contact_id  uuid,
  company_id  uuid,
  channel     text not null default 'other' check (channel in ('phone','email','sign_call','website','listing_portal','broker','walk_in','other')),
  received_at timestamptz not null default now(),
  message     text,
  lead_id     uuid,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  created_by  uuid references auth.users (id) on delete set null,
  updated_by  uuid references auth.users (id) on delete set null,
  foreign key (org_id, listing_id) references public.listings (org_id, id) on delete cascade,
  foreign key (org_id, contact_id) references public.contacts (org_id, id),
  foreign key (org_id, company_id) references public.companies (org_id, id),
  foreign key (org_id, lead_id)    references public.leads (org_id, id)
);
create index listing_inquiries_listing_idx on public.listing_inquiries (listing_id, received_at desc);

create table public.listing_showings (
  id                 uuid primary key default gen_random_uuid(),
  org_id             uuid not null,
  listing_id         uuid not null,
  space_id           uuid,
  contact_id         uuid,
  company_id         uuid,
  scheduled_at       timestamptz not null,
  duration_min       integer check (duration_min > 0),
  status             text not null default 'scheduled' check (status in ('scheduled','completed','cancelled','no_show')),
  feedback           text,
  follow_up_task_id  uuid,
  assigned_to        uuid references auth.users (id) on delete set null,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  created_by         uuid references auth.users (id) on delete set null,
  updated_by         uuid references auth.users (id) on delete set null,
  foreign key (org_id, listing_id)        references public.listings (org_id, id) on delete cascade,
  foreign key (org_id, space_id)          references public.property_spaces (org_id, id),
  foreign key (org_id, contact_id)        references public.contacts (org_id, id),
  foreign key (org_id, company_id)        references public.companies (org_id, id),
  foreign key (org_id, follow_up_task_id) references public.tasks (org_id, id)
);
create index listing_showings_upcoming_idx on public.listing_showings (org_id, scheduled_at) where status = 'scheduled';
create index listing_showings_listing_idx  on public.listing_showings (listing_id);
create trigger listing_showings_assignee_member before insert or update of assigned_to on public.listing_showings
  for each row execute function private.tg_assignee_is_member();

create table public.listing_performance (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null,
  listing_id  uuid not null,
  metric_date date not null,
  source      text not null default 'manual',
  views       integer check (views >= 0),
  inquiries   integer check (inquiries >= 0),
  showings    integer check (showings >= 0),
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  created_by  uuid references auth.users (id) on delete set null,
  updated_by  uuid references auth.users (id) on delete set null,
  unique (listing_id, metric_date, source),
  foreign key (org_id, listing_id) references public.listings (org_id, id) on delete cascade
);

create trigger listings_assignee_member before insert or update of assigned_to on public.listings
  for each row execute function private.tg_assignee_is_member();

select private.install_standard_triggers(t) from unnest(array[
  'public.listings','public.listing_agents','public.listing_agreements','public.listing_inquiries',
  'public.listing_showings','public.listing_performance']::regclass[]) t;
select private.apply_rls('public.listings', 'standard', 'assigned_to');
select private.apply_rls('public.listing_showings', 'standard', 'assigned_to');
select private.apply_rls(t, 'standard') from unnest(array[
  'public.listing_agents','public.listing_agreements','public.listing_inquiries','public.listing_performance']::regclass[]) t;
select private.apply_rls('public.listing_spaces', 'link');
select private.apply_rls('public.listing_status_history', 'history');
select private.apply_rls('public.listing_pricing_history', 'history');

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
