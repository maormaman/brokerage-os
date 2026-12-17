-- 0018 Pipeline and commission views, change_status for requirements/deals/commissions,
--      demo pipeline seed, covering FK indexes for the new tables
-- Rollback: supabase/rollback/0018_down.sql

------------------------------------------------------------------------
-- change_status now also covers requirements, deals and commissions
------------------------------------------------------------------------
create or replace function public.change_status(p_entity text, p_id uuid, p_status text, p_reason text default null)
returns text
language plpgsql security invoker set search_path = ''
as $$
declare
  v_table text;
  v_col   text;
  v_type  text;
  v_rows  int;
begin
  case p_entity
    when 'lead'        then v_table := 'leads';               v_col := 'status';              v_type := 'public.lead_status';
    when 'listing'     then v_table := 'listings';            v_col := 'status';              v_type := 'public.listing_status';
    when 'space'       then v_table := 'property_spaces';     v_col := 'availability_status'; v_type := 'public.space_status';
    when 'property'    then v_table := 'properties';          v_col := 'status';              v_type := 'public.property_status';
    when 'requirement' then v_table := 'client_requirements'; v_col := 'status';              v_type := 'public.requirement_status';
    when 'deal'        then v_table := 'deals';               v_col := 'stage';               v_type := 'public.deal_stage';
    when 'commission'  then v_table := 'commissions';         v_col := 'status';              v_type := 'public.commission_status';
    else raise exception 'unknown entity %', p_entity using errcode = '22023';
  end case;
  perform set_config('app.status_reason', coalesce(p_reason, ''), true);
  if p_entity = 'deal' and p_status = 'lost' then
    execute format('update public.deals set stage = $1::public.deal_stage, lost_reason = coalesce(lost_reason, $3) where id = $2')
      using p_status, p_id, p_reason;
  else
    execute format('update public.%I set %I = $1::%s where id = $2', v_table, v_col, v_type) using p_status, p_id;
  end if;
  get diagnostics v_rows = row_count;
  perform set_config('app.status_reason', '', true);
  if v_rows = 0 then
    raise exception '% % not found or not editable by you', p_entity, p_id using errcode = 'P0002';
  end if;
  return p_status;
end
$$;
comment on function public.change_status(text, uuid, text, text) is
  'Capability: lead/listing/space/property/requirement/deal/commission .change_status. Reason is stored in the history table.';

------------------------------------------------------------------------
-- Views (security_invoker: the caller''s RLS applies)
------------------------------------------------------------------------
create view public.deal_documents with (security_invoker = on) as
  select l.deal_id, d.* from public.document_links l join public.documents d on d.id = l.document_id
  where l.deal_id is not null and d.deleted_at is null;

create view public.requirement_documents with (security_invoker = on) as
  select l.requirement_id, d.* from public.document_links l join public.documents d on d.id = l.document_id
  where l.requirement_id is not null and d.deleted_at is null;

create view public.v_open_deals with (security_invoker = on) as
  select d.id, d.org_id, d.name, d.deal_type, d.representation, d.stage, d.assigned_to, d.expected_close_on,
         d.estimated_commission, d.currency, d.probability_pct,
         round(coalesce(d.estimated_commission, 0) * coalesce(d.probability_pct, 0) / 100, 2) as weighted_commission,
         (select max(h.changed_at) from public.deal_stage_history h where h.deal_id = d.id) as stage_changed_at,
         (current_date - (select max(h.changed_at) from public.deal_stage_history h where h.deal_id = d.id)::date) as days_in_stage,
         (select p.name from public.deal_properties dp join public.properties p on p.id = dp.property_id
           where dp.deal_id = d.id order by dp.is_primary desc, dp.created_at limit 1) as property_name,
         (select co.legal_name from public.deal_participants dp join public.companies co on co.id = dp.company_id
           where dp.deal_id = d.id and dp.role in ('tenant','buyer') limit 1) as client_name
  from public.deals d
  where d.deleted_at is null and d.stage not in ('executed','commission_pending','closed','lost');

create view public.v_deal_pipeline with (security_invoker = on) as
  select org_id, stage, currency, count(*) as deals,
         sum(coalesce(estimated_commission, 0)) as estimated_commission,
         sum(round(coalesce(estimated_commission, 0) * coalesce(probability_pct, 0) / 100, 2)) as weighted_commission
  from public.deals
  where deleted_at is null and stage not in ('executed','commission_pending','closed','lost')
  group by org_id, stage, currency;

-- Earned commission not yet received. Projected commission never appears here.
create view public.v_commission_receivables with (security_invoker = on) as
  select c.id as commission_id, c.org_id, c.deal_id, d.name as deal_name, c.status, c.currency,
         c.gross_amount,
         coalesce((select sum(p.amount) from public.commission_payments p where p.commission_id = c.id), 0) as paid_to_date,
         c.gross_amount - coalesce((select sum(p.amount) from public.commission_payments p where p.commission_id = c.id), 0) as outstanding,
         c.earned_on, c.invoiced_on, c.due_on,
         (c.due_on is not null and c.due_on < current_date) as overdue,
         co.legal_name as payable_by
  from public.commissions c
  join public.deals d on d.id = c.deal_id
  left join public.companies co on co.id = c.payable_by_company_id
  where c.deleted_at is null and c.status in ('earned','invoiced','partially_paid');

-- Forecast by month: weighted open pipeline by expected close, plus earned-but-unpaid by due date.
create view public.v_commission_forecast with (security_invoker = on) as
  select org_id, date_trunc('month', expected_close_on)::date as month, currency,
         'weighted_pipeline'::text as kind,
         sum(round(coalesce(estimated_commission, 0) * coalesce(probability_pct, 0) / 100, 2)) as amount
  from public.deals
  where deleted_at is null and expected_close_on is not null
    and stage not in ('executed','commission_pending','closed','lost','on_hold')
  group by 1, 2, 3
  union all
  select r.org_id, date_trunc('month', coalesce(r.due_on, r.earned_on))::date, r.currency, 'earned_unpaid', sum(r.outstanding)
  from public.v_commission_receivables r
  group by 1, 2, 3;

create view public.v_active_requirements with (security_invoker = on) as
  select r.id, r.org_id, r.title, r.status, r.transaction_type, r.min_sf, r.max_sf, r.max_rent, r.rent_basis,
         r.max_purchase_price, r.target_open_on, r.assigned_to, r.financial_qualification,
         co.legal_name as company_name, c.full_name as contact_name,
         (select string_agg(coalesce(sm.name, m.name, 'custom area'), ', ' order by rl.weight desc)
            from public.requirement_locations rl
            left join public.submarkets sm on sm.id = rl.submarket_id
            left join public.markets m on m.id = rl.market_id
           where rl.requirement_id = r.id) as locations,
         (select count(*) from public.deals d where d.requirement_id = r.id and d.deleted_at is null) as deals,
         r.updated_at
  from public.client_requirements r
  left join public.companies co on co.id = r.company_id
  left join public.contacts c on c.id = r.contact_id
  where r.deleted_at is null and r.status in ('active','searching','touring','negotiating');

create view public.v_upcoming_milestones with (security_invoker = on) as
  select m.id, m.org_id, m.deal_id, d.name as deal_name, m.milestone_type, m.title, m.due_on,
         (m.due_on - current_date) as days_left, m.assigned_to
  from public.deal_milestones m join public.deals d on d.id = m.deal_id
  where m.status = 'open' and d.deleted_at is null and m.due_on <= current_date + 14;

grant select on public.deal_documents, public.requirement_documents, public.v_open_deals, public.v_deal_pipeline,
  public.v_commission_receivables, public.v_commission_forecast, public.v_active_requirements, public.v_upcoming_milestones
  to authenticated;
revoke all on public.deal_documents, public.requirement_documents, public.v_open_deals, public.v_deal_pipeline,
  public.v_commission_receivables, public.v_commission_forecast, public.v_active_requirements, public.v_upcoming_milestones
  from anon;

------------------------------------------------------------------------
-- Demo pipeline (development only): requirements, deals, terms, LOI, commissions on top of seed_demo_data.
------------------------------------------------------------------------
create or replace function private.seed_demo_pipeline(p_org uuid, p_owner uuid, p_agent uuid default null)
returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_agent uuid := coalesce(p_agent, p_owner);
  co_t2 uuid; co_t3 uuid; co_t4 uuid; co_t5 uuid; co_t6 uuid; co_t1 uuid; co_ll1 uuid; co_ll2 uuid; co_ll4 uuid; co_brk uuid;
  c5 uuid; c6 uuid; c7 uuid; c8 uuid; c9 uuid; c10 uuid; c11 uuid;
  p1 uuid; p2 uuid; p3 uuid; p4 uuid; p6 uuid; s11 uuid; s21 uuid; s32 uuid; s41 uuid;
  l1 uuid; l2 uuid; l3 uuid; l4 uuid;
  sm_wyn uuid; sm_gp uuid; sm_soho uuid; sm_dtbk uuid; sm_ast uuid; m_si uuid;
  r1 uuid; r2 uuid; r3 uuid; r4 uuid;
  d1 uuid; d2 uuid; d3 uuid; d4 uuid; d5 uuid; d6 uuid;
  t1 uuid; t2 uuid; cm uuid;
begin
  if not exists (select 1 from public.properties where org_id = p_org and source = 'synthetic') then
    raise exception 'run private.seed_demo_data first';
  end if;
  if exists (select 1 from public.deals where org_id = p_org) then
    raise exception 'organization % already has deals; the demo pipeline goes only into an org without deals', p_org;
  end if;
  if exists (select 1 from public.org_settings where org_id = p_org and outbound_mode = 'live') then
    raise exception 'refusing to seed demo data into an organization with live outbound mode';
  end if;
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_owner, 'role', 'authenticated')::text, true);

  select id into co_t1 from public.companies where org_id = p_org and legal_name = 'Stoop Coffee Co Inc';
  select id into co_t2 from public.companies where org_id = p_org and legal_name = 'Gowanus Strength LLC';
  select id into co_t3 from public.companies where org_id = p_org and legal_name = 'Brownstone Kitchen Group LLC';
  select id into co_t4 from public.companies where org_id = p_org and legal_name = 'Slope Smiles Dental PC';
  select id into co_t5 from public.companies where org_id = p_org and legal_name = 'Kent Avenue Threads Corp';
  select id into co_t6 from public.companies where org_id = p_org and legal_name = 'Quick Pierogi Franchising LLC';
  select id into co_ll1 from public.companies where org_id = p_org and legal_name = 'Bedford Union Holdings LLC';
  select id into co_ll2 from public.companies where org_id = p_org and legal_name = 'Prospect Retail Partners LP';
  select id into co_ll4 from public.companies where org_id = p_org and legal_name = 'Greenpoint Kiln Investments LLC';
  select id into co_brk from public.companies where org_id = p_org and legal_name = 'Kings County Tenant Advisors (demo)';
  select id into c5 from public.contacts where org_id = p_org and last_name = 'Castillo-Demo' limit 1;
  select id into c6 from public.contacts where org_id = p_org and last_name = 'Lee-Demo' limit 1;
  select id into c7 from public.contacts where org_id = p_org and last_name = 'Baptiste-Demo' limit 1;
  select id into c8 from public.contacts where org_id = p_org and last_name = 'Goldberg-Demo' limit 1;
  select id into c9 from public.contacts where org_id = p_org and last_name = 'Fernandez-Demo' limit 1;
  select id into c10 from public.contacts where org_id = p_org and last_name = 'Duarte-Demo' limit 1;
  select id into c11 from public.contacts where org_id = p_org and last_name = 'Brennan-Demo' limit 1;
  select id into p1 from public.properties where org_id = p_org and name = 'Bedford Corner (demo)';
  select id into p2 from public.properties where org_id = p_org and name = 'Broadway SoHo Retail (demo)';
  select id into p3 from public.properties where org_id = p_org and name = 'Fifth Avenue Storefronts (demo)';
  select id into p4 from public.properties where org_id = p_org and name = 'Hylan Commons Building A (demo)';
  select id into p6 from public.properties where org_id = p_org and name = 'Manhattan Avenue Shops (demo)';
  select id into s11 from public.property_spaces where property_id = p1 and suite = '100';
  select id into s21 from public.property_spaces where property_id = p2 and suite = 'R-1';
  select id into s32 from public.property_spaces where property_id = p3 and suite = '305';
  select id into s41 from public.property_spaces where property_id = p4 and suite = 'A-1';
  select id into l1 from public.listings where org_id = p_org and property_id = p1;
  select id into l2 from public.listings where org_id = p_org and property_id = p2;
  select id into l3 from public.listings where org_id = p_org and property_id = p4;
  select id into l4 from public.listings where org_id = p_org and property_id = p6;
  select id into sm_wyn from public.submarkets where org_id = p_org and name = 'Williamsburg';
  select id into sm_gp from public.submarkets where org_id = p_org and name = 'Greenpoint';
  select id into sm_soho from public.submarkets where org_id = p_org and name = 'SoHo';
  select id into sm_dtbk from public.submarkets where org_id = p_org and name = 'Downtown Brooklyn';
  select id into sm_ast from public.submarkets where org_id = p_org and name = 'Astoria';
  select id into m_si from public.markets where org_id = p_org and name = 'Staten Island';

  -- Requirements
  insert into public.client_requirements (org_id, company_id, contact_id, title, transaction_type, business_concept, retail_category_code,
    min_sf, max_sf, max_rent, rent_basis, min_frontage_ft, needs_restaurant_ready, needs_venting, target_open_on, deal_breakers,
    financial_qualification, status, assigned_to)
  values (p_org, co_t3, c7, 'Brownstone Kitchen: second location', 'lease', 'Full-service neighborhood restaurant, 80 seats',
    'restaurant_full_service', 2000, 3000, 130, 'per_sf_year', 25, true, true, current_date + 240, 'No basement-only kitchens',
    'qualified', 'touring', p_owner) returning id into r1;
  insert into public.client_requirements (org_id, company_id, contact_id, title, transaction_type, business_concept, retail_category_code,
    min_sf, max_sf, max_rent, rent_basis, target_open_on, financial_qualification, status, assigned_to)
  values (p_org, co_t2, c6, 'Gowanus Strength: Manhattan flagship', 'lease', 'Boutique strength gym with 16 ft ceilings',
    'fitness', 3500, 4500, 300, 'per_sf_year', current_date + 300, 'pending', 'negotiating', p_owner) returning id into r2;
  insert into public.client_requirements (org_id, company_id, contact_id, title, transaction_type, business_concept, retail_category_code,
    min_sf, max_sf, max_rent, rent_basis, needs_drive_thru, financial_qualification, status, assigned_to)
  values (p_org, co_t6, c10, 'Pierogi Express: Staten Island drive-thru', 'lease', 'Quick-service with drive-thru lane',
    'quick_service', 2500, 3500, 60, 'per_sf_year', true, 'qualified', 'searching', v_agent) returning id into r3;
  insert into public.client_requirements (org_id, company_id, contact_id, title, transaction_type, business_concept, retail_category_code,
    min_sf, max_sf, max_rent, rent_basis, financial_qualification, status, assigned_to)
  values (p_org, co_t1, c5, 'Stoop Coffee: Astoria cafe', 'lease', 'Specialty coffee with small seating area',
    'coffee_cafe', 800, 1600, 70, 'per_sf_year', 'unknown', 'active', v_agent) returning id into r4;

  insert into public.requirement_locations (org_id, requirement_id, submarket_id, is_hard, weight) values
    (p_org, r1, sm_wyn, false, 5), (p_org, r1, sm_gp, false, 3),
    (p_org, r2, sm_soho, false, 5), (p_org, r2, sm_dtbk, false, 2),
    (p_org, r4, sm_ast, true, 5);
  insert into public.requirement_locations (org_id, requirement_id, market_id, is_hard, weight) values (p_org, r3, m_si, true, 5);
  insert into public.requirement_property_types (org_id, requirement_id, property_type_code, is_hard) values
    (p_org, r1, 'street_retail', false), (p_org, r1, 'mixed_use_retail', false),
    (p_org, r3, 'strip_center', false), (p_org, r3, 'freestanding', false), (p_org, r3, 'outparcel', false);
  insert into public.requirement_preferences (org_id, requirement_id, criterion_code, operator, value, is_hard, weight) values
    (p_org, r2, 'ceiling_height_ft', 'gte', '16', true, 5),
    (p_org, r1, 'outdoor_seating', 'eq', 'true', false, 3);

  -- Deals
  insert into public.deals (org_id, name, deal_type, representation, stage, requirement_id, listing_id, expected_value, expected_value_basis,
    estimated_commission, expected_close_on, assigned_to)
  values (p_org, 'Brownstone Kitchen at Bedford Ave 100', 'lease', 'landlord', 'negotiation', r1, l1, 3264000, 'aggregate_rent',
    195840, current_date + 60, p_owner) returning id into d1;
  insert into public.deals (org_id, name, deal_type, representation, stage, requirement_id, listing_id, expected_value, expected_value_basis,
    estimated_commission, expected_close_on, assigned_to)
  values (p_org, 'Gowanus Strength at Broadway SoHo R-1', 'lease', 'dual', 'negotiation', r2, l2, 12600000, 'aggregate_rent',
    756000, current_date + 120, p_owner) returning id into d2;
  insert into public.deals (org_id, name, deal_type, representation, stage, expected_value, expected_value_basis,
    estimated_commission, expected_close_on, assigned_to)
  values (p_org, 'Slope Smiles Dental renewal, Fifth Ave 305', 'renewal', 'tenant', 'contract_negotiation', 892500, 'aggregate_rent',
    35700, current_date - 20, v_agent) returning id into d3;
  insert into public.deals (org_id, name, deal_type, representation, stage, requirement_id, listing_id, expected_value, expected_value_basis,
    estimated_commission, expected_close_on, assigned_to)
  values (p_org, 'Pierogi Express at Hylan Commons A-1', 'lease', 'landlord', 'showing_scheduled', r3, l3, 1760000, 'aggregate_rent',
    88000, current_date + 150, v_agent) returning id into d4;
  insert into public.deals (org_id, name, deal_type, representation, stage, listing_id, expected_value, expected_value_basis,
    estimated_commission, expected_close_on, assigned_to)
  values (p_org, 'Manhattan Ave mixed-use sale', 'sale', 'seller', 'qualified', l4, 9500000, 'sale_price',
    285000, current_date + 200, p_owner) returning id into d5;
  insert into public.deals (org_id, name, deal_type, representation, stage, lost_reason, expected_value, estimated_commission, assigned_to)
  values (p_org, 'Kent Ave Threads second store', 'lease', 'tenant', 'lost', 'Chose a Manhattan location with another broker',
    1200000, 48000, p_owner) returning id into d6;

  insert into public.deal_participants (org_id, deal_id, company_id, contact_id, role, side) values
    (p_org, d1, co_t3, c7, 'tenant', 'tenant'), (p_org, d1, co_ll1, null, 'landlord', 'landlord'),
    (p_org, d2, co_t2, c6, 'tenant', 'tenant'), (p_org, d2, co_ll1, null, 'landlord', 'landlord'),
    (p_org, d3, co_t4, c8, 'tenant', 'tenant'), (p_org, d3, co_ll2, null, 'landlord', 'landlord'),
    (p_org, d4, co_t6, c10, 'tenant', 'tenant'), (p_org, d4, co_brk, c11, 'co_broker', 'tenant'),
    (p_org, d5, co_ll4, null, 'seller', 'seller'), (p_org, d6, co_t5, c9, 'tenant', 'tenant');
  insert into public.deal_properties (org_id, deal_id, property_id, space_id, listing_id, is_primary) values
    (p_org, d1, p1, s11, l1, true), (p_org, d2, p2, s21, l2, true), (p_org, d3, p3, s32, null, true),
    (p_org, d4, p4, s41, l3, true), (p_org, d5, p6, null, l4, true);

  -- Terms: an offer and a counter on the Bedford Ave deal, then an LOI on the counter
  insert into public.deal_terms (org_id, deal_id, term_type, offered_by, base_rent, rent_basis, lease_structure, term_months,
    free_rent_months, ti_allowance, ti_basis, escalation_pct, security_deposit)
  values (p_org, d1, 'proposed', 'tenant', 105, 'per_sf_year', 'gross', 120, 6, 40, 'per_sf', 3, 75000) returning id into t1;
  insert into public.deal_terms (org_id, deal_id, term_type, offered_by, base_rent, rent_basis, lease_structure, term_months,
    free_rent_months, ti_allowance, ti_basis, escalation_pct, security_deposit)
  values (p_org, d1, 'counter', 'landlord', 115, 'per_sf_year', 'gross', 120, 4, 25, 'per_sf', 3, 90000) returning id into t2;
  insert into public.letters_of_intent (org_id, deal_id, deal_terms_id, from_party, status, sent_on, expires_on)
  values (p_org, d1, t2, 'landlord', 'sent', current_date - 3, current_date + 7);
  update public.deals set stage = 'loi_submitted' where id = d1;

  -- Projected commission on the SoHo deal, split 60/40 between the two members
  insert into public.commissions (org_id, deal_id, basis, rate_pct, basis_amount, currency, payable_by_company_id, status)
  values (p_org, d2, 'aggregate_base_rent', 6, 12600000, 'USD', co_ll1, 'projected') returning id into cm;
  insert into public.commission_splits (org_id, commission_id, recipient_user_id, recipient_role, split_pct) values
    (p_org, cm, p_owner, 'agent', 60);
  if v_agent <> p_owner then
    insert into public.commission_splits (org_id, commission_id, recipient_user_id, recipient_role, split_pct) values (p_org, cm, v_agent, 'agent', 40);
  end if;

  -- The dental renewal is executed: commission becomes earned from the estimate, half is paid
  update public.deals set stage = 'executed' where id = d3;
  select id into cm from public.commissions where deal_id = d3;
  update public.commissions set due_on = current_date + 10, payable_by_company_id = co_ll2 where id = cm;
  insert into public.commission_payments (org_id, commission_id, received_on, amount, method, reference)
  values (p_org, cm, current_date - 2, 17850, 'check', 'Demo check 1001');
  update public.deals set stage = 'commission_pending' where id = d3;

  insert into public.deal_milestones (org_id, deal_id, milestone_type, title, due_on, assigned_to) values
    (p_org, d1, 'loi_response', 'Tenant response to landlord counter', current_date + 7, p_owner),
    (p_org, d2, 'lease_draft', 'Landlord counsel circulates lease draft', current_date + 21, p_owner),
    (p_org, d3, 'commission_due', 'Second half of renewal commission', current_date + 10, v_agent),
    (p_org, d4, 'other', 'Confirm drive-thru stacking with site plan', current_date + 4, v_agent);
  insert into public.deal_expenses (org_id, deal_id, category, description, amount, incurred_on) values
    (p_org, d1, 'marketing', 'Restaurant broker email blast (demo)', 350, current_date - 30),
    (p_org, d5, 'printing', 'Offering memorandum printing (demo)', 420, current_date - 5);

  perform set_config('request.jwt.claims', '', true);
  return jsonb_build_object(
    'requirements', (select count(*) from public.client_requirements where org_id = p_org),
    'deals',        (select count(*) from public.deals where org_id = p_org),
    'commissions',  (select count(*) from public.commissions where org_id = p_org));
end
$$;
comment on function private.seed_demo_pipeline(uuid, uuid, uuid) is 'Development only: adds fictional requirements, deals and commissions after seed_demo_data.';

------------------------------------------------------------------------
-- Covering indexes for foreign keys, reusable for later phases (same rule as 0015)
------------------------------------------------------------------------
create or replace function private.create_fk_covering_indexes()
returns integer
language plpgsql set search_path = ''
as $$
declare
  r record;
  v_cols text;
  v_n integer := 0;
begin
  for r in
    select c.conrelid::regclass as tbl, cl.relname, c.conname, c.conkey
    from pg_catalog.pg_constraint c
    join pg_catalog.pg_class cl on cl.oid = c.conrelid
    join pg_catalog.pg_namespace n on n.oid = cl.relnamespace
    where c.contype = 'f' and n.nspname = 'public'
      and c.conname !~ '_(created|updated|deleted|changed|reviewed|invited)_by_fkey$'
      and not exists (
        select 1 from pg_catalog.pg_index i
        where i.indrelid = c.conrelid and i.indpred is null
          and (i.indkey::int2[])[0:cardinality(c.conkey) - 1] @> c.conkey
          and (i.indkey::int2[])[0:cardinality(c.conkey) - 1] <@ c.conkey)
    order by 2, 3
  loop
    select string_agg(format('%I', a.attname), ', ' order by k.ord) into v_cols
    from unnest(r.conkey) with ordinality k(attnum, ord)
    join pg_catalog.pg_attribute a on a.attrelid = r.tbl and a.attnum = k.attnum;
    execute format('create index %I on %s (%s)', left(r.relname || '_' || r.conname, 58) || '_cidx', r.tbl, v_cols);
    v_n := v_n + 1;
  end loop;
  return v_n;
end
$$;
select private.create_fk_covering_indexes();

------------------------------------------------------------------------
-- Function privileges
------------------------------------------------------------------------
revoke all on function public.change_status(text, uuid, text, text) from public, anon;
grant execute on function public.change_status(text, uuid, text, text) to authenticated;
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
