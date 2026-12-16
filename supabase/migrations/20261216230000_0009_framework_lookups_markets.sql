-- 0009 Phase 1 framework: RLS installer, status-transition engine, lookups, markets
-- Rollback: supabase/rollback/0009_down.sql

------------------------------------------------------------------------
-- RLS installer: one call per table keeps every table on the same rules.
--   standard : member read (trash rules), write roles insert, can_edit update, no delete
--   link     : member read, write roles insert and delete (links are removable), no update
--   history  : member read only; rows are written by SECURITY DEFINER triggers
--   lookup   : global reference data, read by any signed-in user
------------------------------------------------------------------------
create or replace function private.apply_rls(p_table regclass, p_mode text, p_assigned_col text default null)
returns void
language plpgsql set search_path = ''
as $$
declare
  v_name text := (select c.relname from pg_catalog.pg_class c where c.oid = p_table);
  v_has_deleted boolean := exists (select 1 from pg_catalog.pg_attribute where attrelid = p_table and attname = 'deleted_at' and not attisdropped);
  v_edit text;
begin
  execute format('alter table %s enable row level security', p_table);
  execute format('revoke all on %s from anon', p_table);

  if p_mode = 'standard' then
    if v_has_deleted then
      execute format('create policy %I on %s for select to authenticated using ((select private.can_see_row(org_id, deleted_at, created_by)))', v_name || '_select', p_table);
    else
      execute format('create policy %I on %s for select to authenticated using (org_id in (select private.user_org_ids()))', v_name || '_select', p_table);
    end if;
    execute format('create policy %I on %s for insert to authenticated with check ((select private.can_write(org_id)))', v_name || '_insert', p_table);
    v_edit := case when p_assigned_col is null then 'private.can_edit(org_id, created_by)'
                   else format('private.can_edit(org_id, created_by, %I)', p_assigned_col) end;
    execute format('create policy %I on %s for update to authenticated using ((select %s)) with check ((select private.can_write(org_id)))', v_name || '_update', p_table, v_edit);
    execute format('grant select, insert, update on %s to authenticated', p_table);
  elsif p_mode = 'link' then
    execute format('create policy %I on %s for select to authenticated using (org_id in (select private.user_org_ids()))', v_name || '_select', p_table);
    execute format('create policy %I on %s for insert to authenticated with check ((select private.can_write(org_id)))', v_name || '_insert', p_table);
    execute format('create policy %I on %s for delete to authenticated using ((select private.can_write(org_id)))', v_name || '_delete', p_table);
    execute format('grant select, insert, delete on %s to authenticated', p_table);
  elsif p_mode = 'history' then
    execute format('create policy %I on %s for select to authenticated using (org_id in (select private.user_org_ids()))', v_name || '_select', p_table);
    execute format('grant select on %s to authenticated', p_table);
  elsif p_mode = 'lookup' then
    execute format('create policy %I on %s for select to authenticated using (true)', v_name || '_select', p_table);
    execute format('grant select on %s to authenticated', p_table);
  else
    raise exception 'unknown rls mode %', p_mode;
  end if;
  execute format('grant all on %s to service_role', p_table);
end
$$;

------------------------------------------------------------------------
-- Status transition engine
--   private.status_transitions lists every allowed move per lifecycle.
--   private.tg_status_transition(lifecycle, status_col, history_table, fk_col)
--   rejects other moves and writes a history row (actor, time, reason).
--   A reason can be passed per transaction: select set_config('app.status_reason', '...', true);
------------------------------------------------------------------------
create table private.status_transitions (
  lifecycle   text not null,
  from_status text not null,
  to_status   text not null,
  requires_reason boolean not null default false,
  admin_only  boolean not null default false,
  primary key (lifecycle, from_status, to_status)
);

create or replace function private.tg_status_transition()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_lifecycle text := tg_argv[0];
  v_col       text := tg_argv[1];
  v_hist      text := tg_argv[2];
  v_fk        text := tg_argv[3];
  v_old       text;
  v_new       text;
  v_rule      private.status_transitions;
  v_reason    text := nullif(current_setting('app.status_reason', true), '');
  v_uid       uuid := (select auth.uid());
begin
  v_new := to_jsonb(new) ->> v_col;
  if tg_op = 'UPDATE' then
    v_old := to_jsonb(old) ->> v_col;
    if v_old is not distinct from v_new then
      return new;
    end if;
    select * into v_rule from private.status_transitions
    where lifecycle = v_lifecycle and from_status = v_old and to_status = v_new;
    if not found then
      raise exception 'invalid % status change: % -> %', v_lifecycle, v_old, v_new
        using errcode = '23514', hint = 'see private.status_transitions';
    end if;
    if v_rule.requires_reason and v_reason is null then
      raise exception '% status change % -> % requires a reason (set app.status_reason)', v_lifecycle, v_old, v_new using errcode = '23514';
    end if;
    if v_rule.admin_only and v_uid is not null and not private.is_admin((to_jsonb(new) ->> 'org_id')::uuid) then
      raise exception '% status change % -> % requires an owner or administrator', v_lifecycle, v_old, v_new using errcode = '42501';
    end if;
  end if;

  execute format(
    'insert into public.%I (org_id, %I, from_status, to_status, changed_by, changed_at, reason) values ($1, $2, $3, $4, $5, now(), $6)',
    v_hist, v_fk)
  using new.org_id, new.id, v_old, v_new, v_uid, v_reason;
  return new;
end
$$;

------------------------------------------------------------------------
-- Global lookups (seeded; readable by all signed-in users)
------------------------------------------------------------------------
create table public.contact_role_types (
  code  text primary key,
  label text not null,
  sort  smallint not null default 0
);
insert into public.contact_role_types (code, label, sort) values
  ('property_owner','Property owner',1), ('landlord','Landlord',2), ('tenant','Tenant',3),
  ('prospective_tenant','Prospective tenant',4), ('buyer','Buyer',5), ('seller','Seller',6),
  ('investor','Investor',7), ('broker','Broker',8), ('developer','Developer',9),
  ('property_manager','Property manager',10), ('attorney','Attorney',11), ('lender','Lender',12),
  ('referral_partner','Referral partner',13);

create table public.property_types (
  code        text primary key,
  label       text not null,
  parent_code text references public.property_types (code),
  sort        smallint not null default 0
);
insert into public.property_types (code, label, parent_code, sort) values
  ('retail','Retail',null,1), ('office','Office',null,2), ('industrial','Industrial',null,3),
  ('mixed_use','Mixed use',null,4), ('land','Land',null,5), ('multifamily','Multifamily',null,6),
  ('strip_center','Strip center','retail',11), ('neighborhood_center','Neighborhood center','retail',12),
  ('community_center','Community center','retail',13), ('power_center','Power center','retail',14),
  ('lifestyle_center','Lifestyle center','retail',15), ('regional_mall','Regional mall','retail',16),
  ('freestanding','Freestanding','retail',17), ('street_retail','Street retail','retail',18),
  ('outparcel','Outparcel / pad','retail',19), ('restaurant_building','Restaurant building','retail',20),
  ('retail_condo','Retail condo','retail',21), ('mixed_use_retail','Ground-floor retail in mixed use','mixed_use',41);

create table public.retail_categories (
  code        text primary key,
  label       text not null,
  parent_code text references public.retail_categories (code),
  sort        smallint not null default 0
);
insert into public.retail_categories (code, label, parent_code, sort) values
  ('food_beverage','Food and beverage',null,1), ('restaurant_full_service','Full-service restaurant','food_beverage',2),
  ('restaurant_fast_casual','Fast casual','food_beverage',3), ('quick_service','Quick service','food_beverage',4),
  ('coffee_cafe','Coffee and cafe','food_beverage',5), ('bar_nightlife','Bar and nightlife','food_beverage',6),
  ('fitness','Fitness',null,10), ('health_medical','Medical and dental',null,11), ('beauty_wellness','Beauty and wellness',null,12),
  ('grocery','Grocery and specialty food',null,13), ('apparel','Apparel and accessories',null,14),
  ('services','Personal and business services',null,15), ('banking','Banking and financial',null,16),
  ('entertainment','Entertainment',null,17), ('education','Education and childcare',null,18),
  ('home_goods','Home goods and furnishings',null,19), ('pharmacy','Pharmacy and convenience',null,20),
  ('pet','Pet',null,21), ('cannabis','Cannabis and dispensary',null,22), ('other','Other',null,99);

select private.apply_rls('public.contact_role_types', 'lookup');
select private.apply_rls('public.property_types', 'lookup');
select private.apply_rls('public.retail_categories', 'lookup');

------------------------------------------------------------------------
-- Org-scoped lookups
------------------------------------------------------------------------
create table public.lead_sources (
  id            uuid primary key default gen_random_uuid(),
  org_id        uuid not null references public.organizations (id) on delete cascade,
  name          text not null check (length(btrim(name)) > 0),
  channel       text not null default 'other' check (channel in ('referral','sign_call','website','listing_portal','cold_outreach','event','past_client','broker','social','enrichment','other')),
  cost_per_lead numeric(12,2) check (cost_per_lead >= 0),
  currency      char(3) not null default 'USD',
  active        boolean not null default true,
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now(),
  created_by    uuid references auth.users (id) on delete set null,
  updated_by    uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  unique (org_id, name)
);

create table public.tags (
  id         uuid primary key default gen_random_uuid(),
  org_id     uuid not null references public.organizations (id) on delete cascade,
  name       text not null check (length(btrim(name)) > 0),
  color      text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null,
  updated_by uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  unique (org_id, name)
);

------------------------------------------------------------------------
-- Markets and submarkets
------------------------------------------------------------------------
create table public.markets (
  id         uuid primary key default gen_random_uuid(),
  org_id     uuid not null references public.organizations (id) on delete cascade,
  name       text not null,
  state      char(2) check (state ~ '^[A-Z]{2}$'),
  boundary   extensions.geography(MultiPolygon, 4326),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null,
  updated_by uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  unique (org_id, name)
);
create index markets_boundary_gix on public.markets using gist (boundary);

create table public.submarkets (
  id         uuid primary key default gen_random_uuid(),
  org_id     uuid not null,
  market_id  uuid not null,
  name       text not null,
  boundary   extensions.geography(MultiPolygon, 4326),
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  created_by uuid references auth.users (id) on delete set null,
  updated_by uuid references auth.users (id) on delete set null,
  unique (org_id, id),
  unique (market_id, name),
  foreign key (org_id, market_id) references public.markets (org_id, id) on delete cascade
);
create index submarkets_boundary_gix on public.submarkets using gist (boundary);

select private.install_standard_triggers('public.lead_sources');
select private.install_standard_triggers('public.tags');
select private.install_standard_triggers('public.markets');
select private.install_standard_triggers('public.submarkets');
select private.apply_rls('public.lead_sources', 'standard');
select private.apply_rls('public.tags', 'standard');
select private.apply_rls('public.markets', 'standard');
select private.apply_rls('public.submarkets', 'standard');

-- Grants on new private helpers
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
