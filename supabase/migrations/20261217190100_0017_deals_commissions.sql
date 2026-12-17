-- 0017 Deals, terms, LOIs, milestones, expenses, commissions, splits and payments
-- Rollback: supabase/rollback/0017_down.sql
-- Money is numeric(14,2) + currency. Expected commission is never counted as cash: only
-- commission_payments are cash, and commission status follows the payments.

create type public.deal_stage as enum (
  'opportunity_identified','qualified','requirements_confirmed','properties_presented','showing_scheduled',
  'negotiation','loi_submitted','loi_accepted','due_diligence','contract_negotiation',
  'executed','commission_pending','closed','lost','on_hold');
create type public.deal_type as enum ('lease','sale','renewal','expansion','sublease');
create type public.deal_representation as enum ('landlord','tenant','buyer','seller','dual');
create type public.commission_status as enum ('projected','earned','invoiced','partially_paid','paid','written_off');

create table public.deal_stage_defaults (
  id                 uuid primary key default gen_random_uuid(),
  org_id             uuid not null references public.organizations (id) on delete cascade,
  stage              public.deal_stage not null,
  probability_pct    numeric(5,2) not null check (probability_pct between 0 and 100),
  milestone_template jsonb,
  created_at         timestamptz not null default now(),
  updated_at         timestamptz not null default now(),
  created_by         uuid references auth.users (id) on delete set null,
  updated_by         uuid references auth.users (id) on delete set null,
  unique (org_id, stage)
);

-- Default win probability per stage. Orgs override rows in deal_stage_defaults.
create or replace function private.default_stage_probability(p_org uuid, p_stage public.deal_stage)
returns numeric
language sql stable security definer set search_path = ''
as $$
  select coalesce(
    (select d.probability_pct from public.deal_stage_defaults d where d.org_id = p_org and d.stage = p_stage),
    case p_stage
      when 'opportunity_identified' then 5 when 'qualified' then 10 when 'requirements_confirmed' then 15
      when 'properties_presented' then 20 when 'showing_scheduled' then 25 when 'negotiation' then 40
      when 'loi_submitted' then 50 when 'loi_accepted' then 65 when 'due_diligence' then 75
      when 'contract_negotiation' then 85 when 'executed' then 100 when 'commission_pending' then 100
      when 'closed' then 100 when 'lost' then 0 else null end)
$$;

create table public.deals (
  id                    uuid primary key default gen_random_uuid(),
  org_id                uuid not null references public.organizations (id) on delete cascade,
  name                  text not null check (length(btrim(name)) > 0),
  deal_type             public.deal_type not null,
  representation        public.deal_representation not null,
  stage                 public.deal_stage not null default 'opportunity_identified',
  lead_id               uuid,
  requirement_id        uuid,
  listing_id            uuid,
  expected_value        numeric(14,2) check (expected_value >= 0),
  expected_value_basis  text check (expected_value_basis in ('aggregate_rent','first_year_rent','sale_price','other')),
  currency              char(3) not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
  estimated_commission  numeric(14,2) check (estimated_commission >= 0),
  probability_pct       numeric(5,2) check (probability_pct between 0 and 100),
  probability_source    text not null default 'stage_default' check (probability_source in ('stage_default','manual')),
  expected_close_on     date,
  executed_on           date,
  lost_reason           text,
  assigned_to           uuid references auth.users (id) on delete set null,
  search_tsv            tsvector generated always as (to_tsvector('english', coalesce(name,''))) stored,
  created_at            timestamptz not null default now(),
  updated_at            timestamptz not null default now(),
  created_by            uuid references auth.users (id) on delete set null,
  updated_by            uuid references auth.users (id) on delete set null,
  deleted_at            timestamptz,
  deleted_by            uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  check (stage <> 'lost' or lost_reason is not null),
  foreign key (org_id, lead_id)        references public.leads (org_id, id),
  foreign key (org_id, requirement_id) references public.client_requirements (org_id, id),
  foreign key (org_id, listing_id)     references public.listings (org_id, id)
);
create index deals_org_stage_idx  on public.deals (org_id, stage) where deleted_at is null;
create index deals_close_idx      on public.deals (org_id, expected_close_on) where deleted_at is null;
create index deals_assigned_idx   on public.deals (assigned_to) where deleted_at is null;
create index deals_search_idx     on public.deals using gin (search_tsv);

alter table public.leads add constraint leads_converted_deal_fk
  foreign key (org_id, converted_deal_id) references public.deals (org_id, id);

create table public.deal_stage_history (
  id          bigint generated always as identity primary key,
  org_id      uuid not null,
  deal_id     uuid not null,
  from_status text,
  to_status   text not null,
  changed_by  uuid references auth.users (id) on delete set null,
  changed_at  timestamptz not null default now(),
  reason      text,
  foreign key (org_id, deal_id) references public.deals (org_id, id) on delete cascade
);
create index deal_stage_history_idx on public.deal_stage_history (deal_id, changed_at desc);

create table public.deal_participants (
  id         uuid primary key default gen_random_uuid(),
  org_id     uuid not null,
  deal_id    uuid not null,
  contact_id uuid,
  company_id uuid,
  role       text not null check (role in ('landlord','tenant','buyer','seller','co_broker','attorney','lender','guarantor','other')),
  side       text check (side in ('landlord','tenant','buyer','seller','neutral')),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null,
  updated_by uuid references auth.users (id) on delete set null,
  check (contact_id is not null or company_id is not null),
  foreign key (org_id, deal_id)    references public.deals (org_id, id) on delete cascade,
  foreign key (org_id, contact_id) references public.contacts (org_id, id),
  foreign key (org_id, company_id) references public.companies (org_id, id)
);

create table public.deal_properties (
  id          uuid primary key default gen_random_uuid(),
  org_id      uuid not null,
  deal_id     uuid not null,
  property_id uuid not null,
  space_id    uuid,
  listing_id  uuid,
  is_primary  boolean not null default false,
  created_at  timestamptz not null default now(),
  updated_at  timestamptz not null default now(),
  created_by  uuid references auth.users (id) on delete set null,
  updated_by  uuid references auth.users (id) on delete set null,
  unique nulls not distinct (deal_id, property_id, space_id),
  foreign key (org_id, deal_id)     references public.deals (org_id, id) on delete cascade,
  foreign key (org_id, property_id) references public.properties (org_id, id),
  foreign key (org_id, space_id)    references public.property_spaces (org_id, id),
  foreign key (org_id, listing_id)  references public.listings (org_id, id)
);
create unique index deal_properties_one_primary on public.deal_properties (deal_id) where is_primary;

create or replace function private.tg_deal_property_space()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.space_id is not null and not exists (
    select 1 from public.property_spaces s where s.id = new.space_id and s.property_id = new.property_id) then
    raise exception 'space % is not part of property %', new.space_id, new.property_id using errcode = '23514';
  end if;
  return new;
end
$$;
create trigger deal_properties_space_check before insert or update of space_id, property_id on public.deal_properties
  for each row execute function private.tg_deal_property_space();

-- Negotiated terms are versioned and append-only: a new offer or counter is a new row.
create table public.deal_terms (
  id                uuid primary key default gen_random_uuid(),
  org_id            uuid not null,
  deal_id           uuid not null,
  version           integer not null,
  term_type         text not null check (term_type in ('proposed','counter','final')),
  offered_by        text check (offered_by in ('landlord','tenant','buyer','seller')),
  base_rent         numeric(12,4) check (base_rent >= 0),
  rent_basis        public.rent_basis,
  lease_structure   public.lease_structure,
  term_months       integer check (term_months > 0),
  free_rent_months  numeric(5,2) check (free_rent_months >= 0),
  ti_allowance      numeric(14,2) check (ti_allowance >= 0),
  ti_basis          text check (ti_basis in ('per_sf','total')),
  escalation_pct    numeric(5,2) check (escalation_pct >= 0),
  security_deposit  numeric(14,2) check (security_deposit >= 0),
  purchase_price    numeric(14,2) check (purchase_price >= 0),
  currency          char(3) not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
  effective_on      date,
  notes             text,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  created_by        uuid references auth.users (id) on delete set null,
  updated_by        uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  unique (deal_id, version),
  check (base_rent is null or rent_basis is not null),
  foreign key (org_id, deal_id) references public.deals (org_id, id) on delete cascade
);

create or replace function private.tg_deal_terms_version()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  perform pg_advisory_xact_lock(hashtextextended(new.deal_id::text, 0));
  new.version := coalesce((select max(t.version) from public.deal_terms t where t.deal_id = new.deal_id), 0) + 1;
  return new;
end
$$;
create trigger deal_terms_version before insert on public.deal_terms
  for each row execute function private.tg_deal_terms_version();

create table public.letters_of_intent (
  id            uuid primary key default gen_random_uuid(),
  org_id        uuid not null,
  deal_id       uuid not null,
  deal_terms_id uuid,
  from_party    text check (from_party in ('landlord','tenant','buyer','seller')),
  status        text not null default 'draft' check (status in ('draft','sent','countered','accepted','rejected','expired')),
  sent_on       date,
  expires_on    date,
  responded_on  date,
  document_id   uuid,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  created_by    uuid references auth.users (id) on delete set null,
  updated_by    uuid references auth.users (id) on delete set null,
  check (status = 'draft' or sent_on is not null),
  foreign key (org_id, deal_id)       references public.deals (org_id, id) on delete cascade,
  foreign key (org_id, deal_terms_id) references public.deal_terms (org_id, id),
  foreign key (org_id, document_id)   references public.documents (org_id, id)
);

create table public.deal_milestones (
  id             uuid primary key default gen_random_uuid(),
  org_id         uuid not null,
  deal_id        uuid not null,
  milestone_type text not null check (milestone_type in ('loi_response','due_diligence_end','lease_draft','lease_signature','permit','possession','rent_commencement','closing','commission_due','other')),
  title          text,
  due_on         date,
  completed_on   date,
  status         text not null default 'open' check (status in ('open','done','waived','missed')),
  assigned_to    uuid references auth.users (id) on delete set null,
  created_at     timestamptz not null default now(),
  updated_at     timestamptz not null default now(),
  created_by     uuid references auth.users (id) on delete set null,
  updated_by     uuid references auth.users (id) on delete set null,
  check ((status = 'done') = (completed_on is not null)),
  foreign key (org_id, deal_id) references public.deals (org_id, id) on delete cascade
);
create index deal_milestones_due_idx on public.deal_milestones (org_id, due_on) where status = 'open';
create trigger deal_milestones_assignee_member before insert or update of assigned_to on public.deal_milestones
  for each row execute function private.tg_assignee_is_member();

create table public.deal_expenses (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null,
  deal_id      uuid not null,
  category     text not null check (category in ('marketing','signage','travel','legal','referral_fee','printing','other')),
  description  text,
  amount       numeric(14,2) not null check (amount >= 0),
  currency     char(3) not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
  incurred_on  date not null default current_date,
  reimbursable boolean not null default false,
  created_at   timestamptz not null default now(),
  updated_at   timestamptz not null default now(),
  created_by   uuid references auth.users (id) on delete set null,
  updated_by   uuid references auth.users (id) on delete set null,
  foreign key (org_id, deal_id) references public.deals (org_id, id) on delete cascade
);

------------------------------------------------------------------------
-- Commissions
------------------------------------------------------------------------
create table public.commissions (
  id                     uuid primary key default gen_random_uuid(),
  org_id                 uuid not null,
  deal_id                uuid not null,
  basis                  public.commission_basis not null,
  rate_pct               numeric(6,3) check (rate_pct between 0 and 100),
  basis_amount           numeric(14,2) check (basis_amount >= 0),
  gross_amount           numeric(14,2) check (gross_amount >= 0),
  currency               char(3) not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
  payable_by_company_id  uuid,
  status                 public.commission_status not null default 'projected',
  earned_on              date,
  invoiced_on            date,
  due_on                 date,
  notes                  text,
  created_at             timestamptz not null default now(),
  updated_at             timestamptz not null default now(),
  created_by             uuid references auth.users (id) on delete set null,
  updated_by             uuid references auth.users (id) on delete set null,
  deleted_at             timestamptz,
  deleted_by             uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  check (status = 'projected' or gross_amount is not null),
  foreign key (org_id, deal_id)               references public.deals (org_id, id) on delete cascade,
  foreign key (org_id, payable_by_company_id) references public.companies (org_id, id)
);
create index commissions_deal_idx   on public.commissions (deal_id);
create index commissions_status_idx on public.commissions (org_id, status) where deleted_at is null;

-- gross = rate x basis when both are known and gross was not typed in.
create or replace function private.tg_commission_amount()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  if new.gross_amount is null and new.rate_pct is not null and new.basis_amount is not null then
    new.gross_amount := round(new.basis_amount * new.rate_pct / 100, 2);
  end if;
  if new.status = 'earned' and new.earned_on is null then
    new.earned_on := current_date;
  elsif new.status = 'invoiced' and new.invoiced_on is null then
    new.invoiced_on := current_date;
  end if;
  return new;
end
$$;
create trigger commissions_amount before insert or update on public.commissions
  for each row execute function private.tg_commission_amount();

create table public.commission_status_history (
  id            bigint generated always as identity primary key,
  org_id        uuid not null,
  commission_id uuid not null,
  from_status   text,
  to_status     text not null,
  changed_by    uuid references auth.users (id) on delete set null,
  changed_at    timestamptz not null default now(),
  reason        text,
  foreign key (org_id, commission_id) references public.commissions (org_id, id) on delete cascade
);
create index commission_status_history_idx on public.commission_status_history (commission_id, changed_at desc);

create table public.commission_splits (
  id                   uuid primary key default gen_random_uuid(),
  org_id               uuid not null,
  commission_id        uuid not null,
  recipient_user_id    uuid references auth.users (id) on delete restrict,
  recipient_company_id uuid,
  recipient_contact_id uuid,
  recipient_role       text not null default 'agent' check (recipient_role in ('agent','house','co_broker','referral','other')),
  split_pct            numeric(5,2) check (split_pct > 0 and split_pct <= 100),
  amount               numeric(14,2) check (amount >= 0),
  created_at           timestamptz not null default now(),
  updated_at           timestamptz not null default now(),
  created_by           uuid references auth.users (id) on delete set null,
  updated_by           uuid references auth.users (id) on delete set null,
  check (num_nonnulls(recipient_user_id, recipient_company_id, recipient_contact_id) = 1),
  check (split_pct is not null or amount is not null),
  foreign key (org_id, commission_id)        references public.commissions (org_id, id) on delete cascade,
  foreign key (org_id, recipient_company_id) references public.companies (org_id, id),
  foreign key (org_id, recipient_contact_id) references public.contacts (org_id, id)
);

create or replace function private.tg_commission_split_rules()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.recipient_user_id is not null and not exists (
    select 1 from public.organization_members m where m.org_id = new.org_id and m.user_id = new.recipient_user_id) then
    raise exception 'a split to a user must go to a member of the organization' using errcode = '23503';
  end if;
  if (select coalesce(sum(s.split_pct), 0) from public.commission_splits s
      where s.commission_id = new.commission_id and s.id <> new.id) + coalesce(new.split_pct, 0) > 100 then
    raise exception 'commission splits cannot add up to more than 100 percent' using errcode = '23514';
  end if;
  return new;
end
$$;
create trigger commission_splits_rules before insert or update on public.commission_splits
  for each row execute function private.tg_commission_split_rules();

-- Payments are the only cash. Append-only: corrections are made by the owner through support, not the API.
create table public.commission_payments (
  id            uuid primary key default gen_random_uuid(),
  org_id        uuid not null,
  commission_id uuid not null,
  received_on   date not null default current_date,
  amount        numeric(14,2) not null check (amount > 0),
  currency      char(3) not null default 'USD' check (currency ~ '^[A-Z]{3}$'),
  method        text check (method in ('check','wire','ach','other')),
  reference     text,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  created_by    uuid references auth.users (id) on delete set null,
  updated_by    uuid references auth.users (id) on delete set null,
  foreign key (org_id, commission_id) references public.commissions (org_id, id) on delete cascade
);
create index commission_payments_commission_idx on public.commission_payments (commission_id);

-- Commission status follows the cash received.
create or replace function private.tg_commission_payment_status()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_c      public.commissions;
  v_paid   numeric;
  v_status public.commission_status;
begin
  select * into v_c from public.commissions where id = new.commission_id for update;
  if v_c.status in ('projected','written_off') then
    raise exception 'payments can be recorded only on an earned commission (this one is %)', v_c.status using errcode = '23514';
  end if;
  if new.currency <> v_c.currency then
    raise exception 'payment currency % does not match commission currency %', new.currency, v_c.currency using errcode = '23514';
  end if;
  select sum(p.amount) into v_paid from public.commission_payments p where p.commission_id = new.commission_id;
  v_status := case when v_paid >= v_c.gross_amount then 'paid' else 'partially_paid' end;
  if v_status is distinct from v_c.status then
    perform set_config('app.status_reason', format('payment of %s %s received', new.amount, new.currency), true);
    update public.commissions set status = v_status where id = v_c.id;
    perform set_config('app.status_reason', '', true);
  end if;
  return new;
end
$$;
create trigger commission_payments_status after insert on public.commission_payments
  for each row execute function private.tg_commission_payment_status();

-- Commission lifecycle (partially_paid and paid are normally set by payments)
insert into private.status_transitions (lifecycle, from_status, to_status, requires_reason, admin_only) values
  ('commission','projected','earned', false, false),
  ('commission','earned','invoiced', false, false),
  ('commission','earned','partially_paid', false, false),
  ('commission','earned','paid', false, false),
  ('commission','invoiced','partially_paid', false, false),
  ('commission','invoiced','paid', false, false),
  ('commission','partially_paid','paid', false, false),
  ('commission','earned','projected', true, false),
  ('commission','projected','written_off', true, true),
  ('commission','earned','written_off', true, true),
  ('commission','invoiced','written_off', true, true),
  ('commission','partially_paid','written_off', true, true),
  ('commission','written_off','earned', true, true);
create trigger commissions_status_transition after insert or update of status on public.commissions
  for each row execute function private.tg_status_transition('commission', 'status', 'commission_status_history', 'commission_id');

------------------------------------------------------------------------
-- Deal lifecycle
--   forward moves may skip steps up to executed; executed -> commission_pending -> closed (or executed -> closed);
--   any open stage -> lost (reason) or on_hold; on_hold returns only to its prior stage;
--   lost reopens to qualified; executed and later are past the point of losing.
------------------------------------------------------------------------
insert into private.status_transitions (lifecycle, from_status, to_status)
select 'deal', f.s, t.s
from (values ('opportunity_identified',1),('qualified',2),('requirements_confirmed',3),('properties_presented',4),
             ('showing_scheduled',5),('negotiation',6),('loi_submitted',7),('loi_accepted',8),('due_diligence',9),
             ('contract_negotiation',10),('executed',11)) f(s, i)
join (values ('opportunity_identified',1),('qualified',2),('requirements_confirmed',3),('properties_presented',4),
             ('showing_scheduled',5),('negotiation',6),('loi_submitted',7),('loi_accepted',8),('due_diligence',9),
             ('contract_negotiation',10),('executed',11)) t(s, i)
  on t.i > f.i;
-- negotiations can fall back (an LOI is rejected, a lease draft collapses)
insert into private.status_transitions (lifecycle, from_status, to_status) values
  ('deal','loi_submitted','negotiation'), ('deal','loi_accepted','negotiation'), ('deal','due_diligence','negotiation'),
  ('deal','contract_negotiation','negotiation'), ('deal','negotiation','properties_presented'),
  ('deal','executed','commission_pending'), ('deal','executed','closed'), ('deal','commission_pending','closed'),
  ('deal','lost','qualified');
insert into private.status_transitions (lifecycle, from_status, to_status, requires_reason)
select 'deal', f, t, t = 'lost'
from unnest(array['opportunity_identified','qualified','requirements_confirmed','properties_presented','showing_scheduled',
                  'negotiation','loi_submitted','loi_accepted','due_diligence','contract_negotiation']) f
cross join unnest(array['lost','on_hold']) t;
insert into private.status_transitions (lifecycle, from_status, to_status)
select 'deal', 'on_hold', t
from unnest(array['opportunity_identified','qualified','requirements_confirmed','properties_presented','showing_scheduled',
                  'negotiation','loi_submitted','loi_accepted','due_diligence','contract_negotiation']) t;
insert into private.status_transitions (lifecycle, from_status, to_status, requires_reason)
values ('deal','on_hold','lost', true);

create trigger deals_stage_transition after insert or update of stage on public.deals
  for each row execute function private.tg_status_transition('deal', 'stage', 'deal_stage_history', 'deal_id');

-- Before a stage change: default probability, on-hold return, closing rule.
create or replace function private.tg_deal_stage_rules()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_prior text;
  v_prob  numeric;
begin
  if tg_op = 'UPDATE' and new.stage is not distinct from old.stage then
    if new.probability_source = 'stage_default' and old.probability_source = 'manual' then
      new.probability_pct := private.default_stage_probability(new.org_id, new.stage);
    end if;
    return new;
  end if;
  if new.probability_source = 'stage_default' then
    v_prob := private.default_stage_probability(new.org_id, new.stage);
    if v_prob is not null then
      new.probability_pct := v_prob;
    end if;
  end if;
  if tg_op = 'UPDATE' and old.stage = 'on_hold' and new.stage <> 'lost' then
    select h.from_status into v_prior from public.deal_stage_history h
    where h.deal_id = new.id and h.to_status = 'on_hold' order by h.id desc limit 1;
    if v_prior is not null and new.stage::text <> v_prior then
      raise exception 'a deal on hold returns to its prior stage (%)', v_prior using errcode = '23514';
    end if;
  end if;
  if new.stage = 'executed' and new.executed_on is null then
    new.executed_on := current_date;
  end if;
  if new.stage = 'closed' and exists (
    select 1 from public.commissions c where c.deal_id = new.id and c.deleted_at is null and c.status not in ('paid','written_off')) then
    raise exception 'a deal closes only when every commission is paid or written off' using errcode = '23514';
  end if;
  return new;
end
$$;
create trigger deals_stage_rules before insert or update of stage, probability_source on public.deals
  for each row execute function private.tg_deal_stage_rules();

-- Executed makes the commission earned: projected commissions are marked earned, or one is created from the estimate.
create or replace function private.tg_deal_executed()
returns trigger
language plpgsql security definer set search_path = ''
as $$
begin
  if new.stage = 'executed' and old.stage is distinct from 'executed' then
    perform set_config('app.status_reason', 'deal executed', true);
    update public.commissions set status = 'earned'
    where deal_id = new.id and status = 'projected' and deleted_at is null and gross_amount is not null;
    perform set_config('app.status_reason', '', true);
    if not exists (select 1 from public.commissions c where c.deal_id = new.id and c.deleted_at is null)
       and new.estimated_commission is not null then
      insert into public.commissions (org_id, deal_id, basis, gross_amount, currency, status, notes)
      values (new.org_id, new.id, 'flat', new.estimated_commission, new.currency, 'earned', 'Created from the deal estimate when the deal was executed');
    end if;
  end if;
  return new;
end
$$;
create trigger deals_executed after update of stage on public.deals
  for each row execute function private.tg_deal_executed();

create trigger deals_assignee_member before insert or update of assigned_to on public.deals
  for each row execute function private.tg_assignee_is_member();

-- A fulfilled requirement or a converted lead can now point at deals (rule in 0016 reads public.deals).

------------------------------------------------------------------------
-- Link tables gain requirement and deal targets
------------------------------------------------------------------------
do $$
declare
  t text;
begin
  foreach t in array array['activity_links','note_links','task_links','document_links'] loop
    execute format('alter table public.%I add column requirement_id uuid, add column deal_id uuid', t);
    execute format('alter table public.%I add foreign key (org_id, requirement_id) references public.client_requirements (org_id, id) on delete cascade', t);
    execute format('alter table public.%I add foreign key (org_id, deal_id) references public.deals (org_id, id) on delete cascade', t);
    execute format('alter table public.%I drop constraint %I', t, t || '_exactly_one');
    execute format('alter table public.%I add constraint %I check (num_nonnulls(contact_id, company_id, lead_id, property_id, space_id, listing_id, requirement_id, deal_id) = 1)', t, t || '_exactly_one');
    execute format('alter table public.%I drop constraint %I', t, t || '_unique');
  end loop;
end
$$;
alter table public.activity_links add constraint activity_links_unique unique nulls not distinct (activity_id, contact_id, company_id, lead_id, property_id, space_id, listing_id, requirement_id, deal_id);
alter table public.note_links     add constraint note_links_unique     unique nulls not distinct (note_id, contact_id, company_id, lead_id, property_id, space_id, listing_id, requirement_id, deal_id);
alter table public.task_links     add constraint task_links_unique     unique nulls not distinct (task_id, contact_id, company_id, lead_id, property_id, space_id, listing_id, requirement_id, deal_id);
alter table public.document_links add constraint document_links_unique unique nulls not distinct (document_id, contact_id, company_id, lead_id, property_id, space_id, listing_id, requirement_id, deal_id);
create index activity_links_deal_idx on public.activity_links (deal_id) where deal_id is not null;
create index note_links_deal_idx     on public.note_links (deal_id) where deal_id is not null;
create index task_links_deal_idx     on public.task_links (deal_id) where deal_id is not null;
create index document_links_deal_idx on public.document_links (deal_id) where deal_id is not null;
create index activity_links_req_idx  on public.activity_links (requirement_id) where requirement_id is not null;
create index note_links_req_idx      on public.note_links (requirement_id) where requirement_id is not null;
create index task_links_req_idx      on public.task_links (requirement_id) where requirement_id is not null;
create index document_links_req_idx  on public.document_links (requirement_id) where requirement_id is not null;

------------------------------------------------------------------------
-- Triggers, RLS, grants
------------------------------------------------------------------------
select private.install_standard_triggers(t) from unnest(array[
  'public.deal_stage_defaults','public.deals','public.deal_participants','public.deal_properties','public.deal_terms',
  'public.letters_of_intent','public.deal_milestones','public.deal_expenses','public.commissions',
  'public.commission_splits','public.commission_payments']::regclass[]) t;
select private.apply_rls('public.deals', 'standard', 'assigned_to');
select private.apply_rls('public.deal_milestones', 'standard', 'assigned_to');
select private.apply_rls(t, 'standard') from unnest(array[
  'public.deal_participants','public.deal_properties','public.deal_terms','public.letters_of_intent',
  'public.deal_expenses','public.commissions','public.commission_splits','public.commission_payments']::regclass[]) t;
select private.apply_rls('public.deal_stage_history', 'history');
select private.apply_rls('public.commission_status_history', 'history');

-- Stage defaults are settings: everyone reads, owners and admins change.
alter table public.deal_stage_defaults enable row level security;
revoke all on public.deal_stage_defaults from anon;
create policy deal_stage_defaults_select on public.deal_stage_defaults for select to authenticated
  using (org_id in (select private.user_org_ids()));
create policy deal_stage_defaults_write on public.deal_stage_defaults for all to authenticated
  using ((select private.is_admin(org_id))) with check ((select private.is_admin(org_id)));
grant select, insert, update, delete on public.deal_stage_defaults to authenticated;
grant all on public.deal_stage_defaults to service_role;

-- Terms and payments are append-only through the API.
revoke update on public.deal_terms, public.commission_payments from authenticated;
