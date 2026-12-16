-- 0014 Synthetic New York City demo data (development only)
-- Rollback: supabase/rollback/0014_down.sql
--
-- private.seed_demo_data(p_org, p_owner, p_agent) fills an existing organization with
-- fictional companies, contacts, properties, spaces, listings, leads and follow-ups.
-- Every name, email (@example.test) and phone (555-01xx) is invented. Coordinates are
-- approximate neighbourhood centres across the five NYC boroughs, not real buildings.
-- Only the database owner and service_role can run it; it is never exposed to clients.
-- It refuses to run when org_settings.outbound_mode is 'live'.

create or replace function private.seed_demo_data(p_org uuid, p_owner uuid, p_agent uuid default null)
returns jsonb
language plpgsql set search_path = ''
as $$
declare
  v_agent uuid := coalesce(p_agent, p_owner);
  v_mkt uuid; m_mn uuid; m_qn uuid; m_bx uuid; m_si uuid;
  sm_wyn uuid; sm_bri uuid; sm_cg uuid; sm_dor uuid; sm_lh uuid; sm_mb uuid;
  src_ref uuid; src_sign uuid; src_cold uuid; src_portal uuid;
  tag_rest uuid; tag_hot uuid;
  a1 uuid; a2 uuid; a3 uuid; a4 uuid; a5 uuid; a6 uuid; a_sc uuid;
  sc1 uuid;
  p1 uuid; p2 uuid; p3 uuid; p4 uuid; p5 uuid; p6 uuid;
  s11 uuid; s12 uuid; s21 uuid; s22 uuid; s23 uuid; s31 uuid; s32 uuid;
  s41 uuid; s42 uuid; s43 uuid; s44 uuid; s51 uuid; s52 uuid; s61 uuid; s62 uuid;
  co_ll1 uuid; co_ll2 uuid; co_ll3 uuid; co_ll4 uuid;
  co_t1 uuid; co_t2 uuid; co_t3 uuid; co_t4 uuid; co_t5 uuid; co_t6 uuid; co_brk uuid;
  c1 uuid; c2 uuid; c3 uuid; c4 uuid; c5 uuid; c6 uuid; c7 uuid; c8 uuid; c9 uuid; c10 uuid; c11 uuid; c12 uuid;
  l1 uuid; l2 uuid; l3 uuid; l4 uuid; l5 uuid;
  ld uuid; v_act uuid; v_note uuid; v_task uuid;
begin
  if not exists (select 1 from public.organizations where id = p_org) then
    raise exception 'organization % does not exist', p_org;
  end if;
  if exists (select 1 from public.org_settings where org_id = p_org and outbound_mode = 'live') then
    raise exception 'refusing to seed demo data into an organization with live outbound mode';
  end if;
  if exists (select 1 from public.properties where org_id = p_org) then
    raise exception 'organization % already has properties; demo data goes only into an empty organization', p_org;
  end if;
  -- Act as the owner so audit, stamps and status history record a real member.
  perform set_config('request.jwt.claims', jsonb_build_object('sub', p_owner, 'role', 'authenticated')::text, true);

  -- Market, submarkets, sources, tags
  -- One market per borough (user covers the five NYC boroughs); more markets can be added later.
  insert into public.markets (org_id, name, state) values (p_org, 'Manhattan', 'NY')     returning id into m_mn;
  insert into public.markets (org_id, name, state) values (p_org, 'Brooklyn', 'NY')      returning id into v_mkt;
  insert into public.markets (org_id, name, state) values (p_org, 'Queens', 'NY')        returning id into m_qn;
  insert into public.markets (org_id, name, state) values (p_org, 'Bronx', 'NY')         returning id into m_bx;
  insert into public.markets (org_id, name, state) values (p_org, 'Staten Island', 'NY') returning id into m_si;
  insert into public.submarkets (org_id, market_id, name) values (p_org, v_mkt, 'Williamsburg')   returning id into sm_wyn;
  insert into public.submarkets (org_id, market_id, name) values (p_org, m_mn, 'SoHo')            returning id into sm_bri;
  insert into public.submarkets (org_id, market_id, name) values (p_org, v_mkt, 'Park Slope')     returning id into sm_cg;
  insert into public.submarkets (org_id, market_id, name) values (p_org, m_si, 'New Dorp')        returning id into sm_dor;
  insert into public.submarkets (org_id, market_id, name) values (p_org, m_qn, 'Astoria')         returning id into sm_lh;
  insert into public.submarkets (org_id, market_id, name) values (p_org, v_mkt, 'Greenpoint')     returning id into sm_mb;
  insert into public.submarkets (org_id, market_id, name) values
    (p_org, v_mkt, 'Downtown Brooklyn'), (p_org, v_mkt, 'Bushwick'), (p_org, v_mkt, 'Bay Ridge'),
    (p_org, m_mn, 'Upper West Side'), (p_org, m_mn, 'Flatiron'), (p_org, m_mn, 'Lower East Side'),
    (p_org, m_qn, 'Long Island City'), (p_org, m_qn, 'Flushing'), (p_org, m_bx, 'Fordham'), (p_org, m_bx, 'Arthur Avenue');

  insert into public.lead_sources (org_id, name, channel) values (p_org, 'Broker referral', 'referral')        returning id into src_ref;
  insert into public.lead_sources (org_id, name, channel) values (p_org, 'Sign call', 'sign_call')             returning id into src_sign;
  insert into public.lead_sources (org_id, name, channel) values (p_org, 'Cold outreach (demo)', 'cold_outreach') returning id into src_cold;
  insert into public.lead_sources (org_id, name, channel) values (p_org, 'Listing portal', 'listing_portal')    returning id into src_portal;
  insert into public.tags (org_id, name, color) values (p_org, 'Restaurant user', '#E07A5F') returning id into tag_rest;
  insert into public.tags (org_id, name, color) values (p_org, 'Hot', '#D62828')            returning id into tag_hot;

  -- Addresses (fictional street numbers, approximate coordinates)
  insert into public.addresses (org_id, line1, city, county, state, postal_code, location, geocode_source, geocode_confidence)
  values (p_org, '201 Bedford Ave (demo)', 'Brooklyn', 'Kings', 'NY', '11211', extensions.st_point(-73.9573, 40.7177, 4326)::extensions.geography, 'synthetic', 0.5) returning id into a1;
  insert into public.addresses (org_id, line1, city, county, state, postal_code, location, geocode_source, geocode_confidence)
  values (p_org, '501 Broadway (demo)', 'New York', 'New York', 'NY', '10012', extensions.st_point(-73.9990, 40.7230, 4326)::extensions.geography, 'synthetic', 0.5) returning id into a2;
  insert into public.addresses (org_id, line1, city, county, state, postal_code, location, geocode_source, geocode_confidence)
  values (p_org, '301 5th Ave (demo)', 'Brooklyn', 'Kings', 'NY', '11215', extensions.st_point(-73.9810, 40.6740, 4326)::extensions.geography, 'synthetic', 0.5) returning id into a3;
  insert into public.addresses (org_id, line1, city, county, state, postal_code, location, geocode_source, geocode_confidence)
  values (p_org, '2601 Hylan Blvd (demo)', 'Staten Island', 'Richmond', 'NY', '10306', extensions.st_point(-74.1150, 40.5720, 4326)::extensions.geography, 'synthetic', 0.5) returning id into a4;
  insert into public.addresses (org_id, line1, city, county, state, postal_code, location, geocode_source, geocode_confidence)
  values (p_org, '3101 30th Ave (demo)', 'Astoria', 'Queens', 'NY', '11102', extensions.st_point(-73.9200, 40.7670, 4326)::extensions.geography, 'synthetic', 0.5) returning id into a5;
  insert into public.addresses (org_id, line1, city, county, state, postal_code, location, geocode_source, geocode_confidence)
  values (p_org, '701 Manhattan Ave (demo)', 'Brooklyn', 'Kings', 'NY', '11222', extensions.st_point(-73.9540, 40.7290, 4326)::extensions.geography, 'synthetic', 0.5) returning id into a6;
  insert into public.addresses (org_id, line1, city, county, state, postal_code, location, geocode_source, geocode_confidence)
  values (p_org, '100 Demo Plaza Way', 'Staten Island', 'Richmond', 'NY', '10306', extensions.st_point(-74.1145, 40.5715, 4326)::extensions.geography, 'synthetic', 0.5) returning id into a_sc;

  -- Companies: landlords, tenants, a cooperating brokerage
  insert into public.companies (org_id, legal_name, entity_type, industry, relationship_strength, assigned_to, lead_source_id)
  values (p_org, 'Bedford Union Holdings LLC', 'llc', 'Real estate', 4, p_owner, src_ref) returning id into co_ll1;
  insert into public.companies (org_id, legal_name, entity_type, industry, relationship_strength, assigned_to)
  values (p_org, 'Prospect Retail Partners LP', 'partnership', 'Real estate', 3, p_owner) returning id into co_ll2;
  insert into public.companies (org_id, legal_name, entity_type, industry, relationship_strength, assigned_to)
  values (p_org, 'Hylan Commons Owner LLC', 'llc', 'Real estate', 2, v_agent) returning id into co_ll3;
  insert into public.companies (org_id, legal_name, entity_type, industry, relationship_strength, assigned_to, lead_source_id)
  values (p_org, 'Greenpoint Kiln Investments LLC', 'llc', 'Real estate', 2, p_owner, src_cold) returning id into co_ll4;
  insert into public.companies (org_id, legal_name, dba_name, industry, retail_category_code, domain, assigned_to)
  values (p_org, 'Stoop Coffee Co Inc', 'Stoop Coffee', 'Food and beverage', 'coffee_cafe', 'stoopcoffee-demo.example.test', v_agent) returning id into co_t1;
  insert into public.companies (org_id, legal_name, dba_name, industry, retail_category_code, assigned_to)
  values (p_org, 'Gowanus Strength LLC', 'Gowanus Strength', 'Fitness', 'fitness', p_owner) returning id into co_t2;
  insert into public.companies (org_id, legal_name, dba_name, industry, retail_category_code, assigned_to)
  values (p_org, 'Brownstone Kitchen Group LLC', 'Brownstone Kitchen', 'Restaurants', 'restaurant_full_service', p_owner) returning id into co_t3;
  insert into public.companies (org_id, legal_name, dba_name, industry, retail_category_code, assigned_to)
  values (p_org, 'Slope Smiles Dental PC', 'Slope Smiles Dental', 'Healthcare', 'health_medical', v_agent) returning id into co_t4;
  insert into public.companies (org_id, legal_name, dba_name, industry, retail_category_code, assigned_to)
  values (p_org, 'Kent Avenue Threads Corp', 'Kent Ave Threads', 'Apparel', 'apparel', p_owner) returning id into co_t5;
  insert into public.companies (org_id, legal_name, dba_name, industry, retail_category_code, assigned_to)
  values (p_org, 'Quick Pierogi Franchising LLC', 'Pierogi Express', 'Food and beverage', 'quick_service', v_agent) returning id into co_t6;
  insert into public.companies (org_id, legal_name, industry, relationship_strength)
  values (p_org, 'Kings County Tenant Advisors (demo)', 'Brokerage', 3) returning id into co_brk;

  -- Contacts
  insert into public.contacts (org_id, first_name, last_name, job_title, relationship_strength, assigned_to, lead_source_id, next_follow_up_at)
  values (p_org, 'Elena', 'Kowalski-Demo', 'Managing Member', 4, p_owner, src_ref, now() - interval '2 days') returning id into c1;
  insert into public.contacts (org_id, first_name, last_name, job_title, relationship_strength, assigned_to)
  values (p_org, 'Marcus', 'Whitfield-Demo', 'Asset Manager', 3, p_owner) returning id into c2;
  insert into public.contacts (org_id, first_name, last_name, job_title, relationship_strength, assigned_to)
  values (p_org, 'Priya', 'Natarajan-Demo', 'VP Leasing', 2, v_agent) returning id into c3;
  insert into public.contacts (org_id, first_name, last_name, job_title, assigned_to, lead_source_id, next_follow_up_at)
  values (p_org, 'Daniel', 'Okafor-Demo', 'Principal', p_owner, src_cold, now() + interval '3 days') returning id into c4;
  insert into public.contacts (org_id, first_name, last_name, job_title, assigned_to, lead_source_id)
  values (p_org, 'Sofia', 'Castillo-Demo', 'Founder', v_agent, src_sign) returning id into c5;
  insert into public.contacts (org_id, first_name, last_name, job_title, assigned_to)
  values (p_org, 'Jordan', 'Lee-Demo', 'Director of Real Estate', p_owner) returning id into c6;
  insert into public.contacts (org_id, first_name, last_name, job_title, assigned_to, next_follow_up_at)
  values (p_org, 'Andre', 'Baptiste-Demo', 'Chef and Owner', p_owner, now() - interval '1 day') returning id into c7;
  insert into public.contacts (org_id, first_name, last_name, job_title, assigned_to)
  values (p_org, 'Hannah', 'Goldberg-Demo', 'Practice Owner', v_agent) returning id into c8;
  insert into public.contacts (org_id, first_name, last_name, job_title, assigned_to)
  values (p_org, 'Luis', 'Fernandez-Demo', 'Expansion Manager', p_owner) returning id into c9;
  insert into public.contacts (org_id, first_name, last_name, job_title, assigned_to, lead_source_id)
  values (p_org, 'Camila', 'Duarte-Demo', 'Franchise Development', v_agent, src_portal) returning id into c10;
  insert into public.contacts (org_id, first_name, last_name, job_title, relationship_strength)
  values (p_org, 'Tom', 'Brennan-Demo', 'Senior Associate', 3) returning id into c11;
  insert into public.contacts (org_id, first_name, last_name, job_title, do_not_contact)
  values (p_org, 'Ray', 'Moreno-Demo', 'Owner', true) returning id into c12;

  insert into public.contact_emails (org_id, contact_id, email, is_primary) values
    (p_org, c1, 'elena.k@example.test', true), (p_org, c2, 'marcus.w@example.test', true),
    (p_org, c3, 'priya.n@example.test', true),    (p_org, c4, 'daniel.okafor@example.test', true),
    (p_org, c5, 'sofia@example.test', true),      (p_org, c6, 'jordan.lee@example.test', true),
    (p_org, c7, 'andre.b@example.test', true),    (p_org, c8, 'hannah.g@example.test', true),
    (p_org, c9, 'luis.f@example.test', true),     (p_org, c10, 'camila.d@example.test', true),
    (p_org, c11, 'tom.b@example.test', true);
  insert into public.contact_phones (org_id, contact_id, e164, label, is_primary) values
    (p_org, c1, '+17185550101', 'mobile', true), (p_org, c2, '+17185550102', 'office', true),
    (p_org, c4, '+17185550104', 'mobile', true), (p_org, c5, '+17185550105', 'mobile', true),
    (p_org, c7, '+17185550107', 'mobile', true), (p_org, c9, '+17185550109', 'office', true),
    (p_org, c10, '+17185550110', 'mobile', true);

  insert into public.company_contacts (org_id, company_id, contact_id, title, is_primary) values
    (p_org, co_ll1, c1, 'Managing Member', true), (p_org, co_ll2, c2, 'Asset Manager', true),
    (p_org, co_ll3, c3, 'VP Leasing', true),      (p_org, co_ll4, c4, 'Principal', true),
    (p_org, co_t1, c5, 'Founder', true),          (p_org, co_t2, c6, 'Director of Real Estate', true),
    (p_org, co_t3, c7, 'Chef and Owner', true),   (p_org, co_t4, c8, 'Practice Owner', true),
    (p_org, co_t5, c9, 'Expansion Manager', true),(p_org, co_t6, c10, 'Franchise Development', true),
    (p_org, co_brk, c11, 'Senior Associate', true);
  insert into public.contact_roles (org_id, contact_id, role_code, company_id) values
    (p_org, c1, 'landlord', co_ll1), (p_org, c1, 'property_owner', co_ll1), (p_org, c2, 'landlord', co_ll2),
    (p_org, c3, 'property_manager', co_ll3), (p_org, c4, 'property_owner', co_ll4), (p_org, c4, 'seller', co_ll4),
    (p_org, c5, 'prospective_tenant', co_t1), (p_org, c6, 'prospective_tenant', co_t2), (p_org, c7, 'prospective_tenant', co_t3),
    (p_org, c8, 'tenant', co_t4), (p_org, c9, 'prospective_tenant', co_t5), (p_org, c10, 'prospective_tenant', co_t6),
    (p_org, c11, 'broker', co_brk);
  insert into public.contact_tags (org_id, contact_id, tag_id) values
    (p_org, c5, tag_rest), (p_org, c7, tag_rest), (p_org, c10, tag_rest), (p_org, c7, tag_hot);

  -- Shopping center and properties
  insert into public.shopping_centers (org_id, name, center_type, address_id, gla_sf, anchor_tenants, parking_spaces, year_built, market_id, submarket_id, source)
  values (p_org, 'Hylan Commons (demo)', 'strip_center', a4, 48000, array['Fictional Grocer'], 220, 1998, m_si, sm_dor, 'synthetic') returning id into sc1;

  insert into public.properties (org_id, name, address_id, property_type_code, property_subtype_code, building_sf, lot_sf, year_built, market_id, submarket_id, source, verification_status)
  values (p_org, 'Bedford Corner (demo)', a1, 'retail', 'mixed_use_retail', 6200, 2500, 1931, v_mkt, sm_wyn, 'synthetic', 'unverified') returning id into p1;
  insert into public.properties (org_id, name, address_id, property_type_code, property_subtype_code, building_sf, year_built, market_id, submarket_id, source)
  values (p_org, 'Broadway SoHo Retail (demo)', a2, 'retail', 'street_retail', 14500, 1890, m_mn, sm_bri, 'synthetic') returning id into p2;
  insert into public.properties (org_id, name, address_id, property_type_code, property_subtype_code, building_sf, year_built, market_id, submarket_id, source)
  values (p_org, 'Fifth Avenue Storefronts (demo)', a3, 'retail', 'street_retail', 7800, 1910, v_mkt, sm_cg, 'synthetic') returning id into p3;
  insert into public.properties (org_id, name, address_id, property_type_code, property_subtype_code, building_sf, lot_sf, year_built, parking_spaces, market_id, submarket_id, shopping_center_id, source)
  values (p_org, 'Hylan Commons Building A (demo)', a4, 'retail', 'strip_center', 18000, 90000, 1998, 220, m_si, sm_dor, sc1, 'synthetic') returning id into p4;
  insert into public.properties (org_id, name, address_id, property_type_code, property_subtype_code, building_sf, year_built, market_id, submarket_id, source)
  values (p_org, '30th Avenue Retail (demo)', a5, 'retail', 'street_retail', 5400, 1925, m_qn, sm_lh, 'synthetic') returning id into p5;
  insert into public.properties (org_id, name, address_id, property_type_code, property_subtype_code, building_sf, year_built, market_id, submarket_id, source)
  values (p_org, 'Manhattan Avenue Shops (demo)', a6, 'retail', 'mixed_use_retail', 9600, 1915, v_mkt, sm_mb, 'synthetic') returning id into p6;

  insert into public.property_ownership (org_id, property_id, owner_company_id, ownership_pct, valid_from, source) values
    (p_org, p1, co_ll1, 100, '2019-03-01', 'synthetic'), (p_org, p2, co_ll1, 100, '2016-06-15', 'synthetic'),
    (p_org, p3, co_ll2, 100, '2011-09-30', 'synthetic'), (p_org, p4, co_ll3, 100, '2014-01-10', 'synthetic'),
    (p_org, p5, co_ll2, 100, '2008-05-20', 'synthetic'), (p_org, p6, co_ll4, 100, '2021-11-02', 'synthetic');

  -- Spaces
  insert into public.property_spaces (org_id, property_id, suite, total_sf, available_sf, frontage_ft, ceiling_height_ft, existing_use, permitted_uses, restaurant_ready, grease_trap, venting, outdoor_seating, end_cap, availability_status, available_on, last_verified_at, confidence, source)
  values (p_org, p1, '100', 2400, 2400, 40, 16, 'former restaurant', array['restaurant','retail','coffee'], true, true, true, true, true, 'available', current_date, now() - interval '10 days', 0.9, 'synthetic') returning id into s11;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, available_sf, frontage_ft, existing_use, permitted_uses, availability_status, available_on, last_verified_at, confidence, source)
  values (p_org, p1, '102', 1500, 1500, 22, 'gallery', array['retail','gallery','services'], 'coming_available', current_date + 75, now() - interval '45 days', 0.7, 'synthetic') returning id into s12;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, available_sf, min_divisible_sf, max_contiguous_sf, frontage_ft, ceiling_height_ft, permitted_uses, restaurant_ready, venting, outdoor_seating, availability_status, available_on, last_verified_at, confidence, source)
  values (p_org, p2, 'R-1', 4200, 4200, 1800, 4200, 60, 18, array['restaurant','fitness','retail'], false, true, true, 'available', current_date, now() - interval '5 days', 0.95, 'synthetic') returning id into s21;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, available_sf, frontage_ft, permitted_uses, availability_status, last_verified_at, confidence, source)
  values (p_org, p2, 'R-2', 1300, 1300, 18, array['coffee','retail','services'], 'available', now() - interval '120 days', 0.6, 'synthetic') returning id into s22;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, existing_use, availability_status, last_verified_at, source)
  values (p_org, p2, 'R-3', 3000, 'bank branch', 'occupied', now() - interval '30 days', 'synthetic') returning id into s23;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, available_sf, frontage_ft, permitted_uses, availability_status, last_verified_at, confidence, source)
  values (p_org, p3, '301', 1800, 1800, 25, array['retail','apparel','services','medical'], 'available', now() - interval '20 days', 0.85, 'synthetic') returning id into s31;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, existing_use, availability_status, last_verified_at, source)
  values (p_org, p3, '305', 2100, 'dental office', 'occupied', now() - interval '60 days', 'synthetic') returning id into s32;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, available_sf, frontage_ft, permitted_uses, drive_thru, end_cap, availability_status, last_verified_at, confidence, source)
  values (p_org, p4, 'A-1', 3200, 3200, 45, array['quick_service','restaurant','retail'], true, true, 'available', now() - interval '3 days', 0.9, 'synthetic') returning id into s41;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, available_sf, permitted_uses, availability_status, last_verified_at, confidence, source)
  values (p_org, p4, 'A-4', 1400, 1400, array['services','medical','retail'], 'available', null, 0.4, 'synthetic') returning id into s42;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, existing_use, availability_status, source)
  values (p_org, p4, 'A-6', 1200, 'nail salon', 'occupied', 'synthetic') returning id into s43;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, available_sf, permitted_uses, availability_status, last_verified_at, source)
  values (p_org, p4, 'A-8', 2600, 2600, array['fitness','retail'], 'under_negotiation', now() - interval '7 days', 'synthetic') returning id into s44;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, available_sf, frontage_ft, permitted_uses, restaurant_ready, grease_trap, venting, availability_status, last_verified_at, confidence, source)
  values (p_org, p5, '1', 1600, 1600, 20, array['restaurant','coffee','quick_service'], true, true, false, 'available', now() - interval '14 days', 0.8, 'synthetic') returning id into s51;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, availability_status, source)
  values (p_org, p5, '2', 1100, 'unknown', 'synthetic') returning id into s52;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, available_sf, frontage_ft, ceiling_height_ft, permitted_uses, availability_status, last_verified_at, confidence, source)
  values (p_org, p6, '701', 3500, 3500, 35, 20, array['retail','apparel','fitness'], 'available', now() - interval '2 days', 0.95, 'synthetic') returning id into s61;
  insert into public.property_spaces (org_id, property_id, suite, total_sf, existing_use, availability_status, source)
  values (p_org, p6, '705', 2200, 'apparel', 'occupied', 'synthetic') returning id into s62;

  -- Current tenants on occupied spaces (estimated rents are flagged as such)
  insert into public.property_tenants (org_id, property_id, space_id, tenant_company_id, lease_start, lease_end, sf, rent_amount, rent_basis, lease_structure, is_estimated, source) values
    (p_org, p3, s32, co_t4, '2020-02-01', '2027-01-31', 2100, 85, 'per_sf_year', 'gross', false, 'synthetic'),
    (p_org, p6, s62, co_t5, '2022-07-01', '2027-06-30', 2200, 90, 'per_sf_year', 'gross', true, 'synthetic');

  -- Listings: created as draft, then activated once agreement and spaces exist
  insert into public.listings (org_id, property_id, transaction_type, title, asking_rent, rent_basis, lease_structure, nnn_amount, opex_basis, starts_on, expires_on, landlord_company_id, landlord_contact_id, description, assigned_to)
  values (p_org, p1, 'lease', 'Bedford Ave corner restaurant space (demo)', 125, 'per_sf_year', 'gross', null, null, current_date - 120, current_date + 40, co_ll1, c1, 'Second-generation restaurant with hood, grease trap and patio.', p_owner) returning id into l1;
  insert into public.listings (org_id, property_id, transaction_type, title, asking_rent, rent_basis, lease_structure, nnn_amount, opex_basis, starts_on, expires_on, landlord_company_id, landlord_contact_id, assigned_to)
  values (p_org, p2, 'lease', 'Broadway SoHo flagship retail (demo)', 300, 'per_sf_year', 'gross', null, null, current_date - 60, current_date + 300, co_ll1, c1, p_owner) returning id into l2;
  insert into public.listings (org_id, property_id, transaction_type, title, asking_rent, rent_basis, lease_structure, starts_on, expires_on, landlord_company_id, landlord_contact_id, assigned_to)
  values (p_org, p4, 'lease', 'Hylan Commons drive-thru end cap (demo)', 55, 'per_sf_year', 'nnn', current_date - 30, current_date + 335, co_ll3, c3, v_agent) returning id into l3;
  insert into public.listings (org_id, property_id, transaction_type, title, asking_price, starts_on, expires_on, landlord_company_id, landlord_contact_id, assigned_to)
  values (p_org, p6, 'sale', 'Manhattan Ave mixed-use building for sale (demo)', 9500000, current_date - 10, current_date + 170, co_ll4, c4, p_owner) returning id into l4;
  insert into public.listings (org_id, property_id, transaction_type, title, asking_rent, rent_basis, lease_structure, landlord_company_id, assigned_to)
  values (p_org, p5, 'lease', '30th Ave Astoria cafe space (demo)', 60, 'per_sf_year', 'gross', co_ll2, v_agent) returning id into l5;

  insert into public.listing_agreements (org_id, listing_id, status, signed_on, starts_on, expires_on, commission_basis, commission_pct, protection_period_days) values
    (p_org, l1, 'signed', current_date - 121, current_date - 120, current_date + 40, 'aggregate_base_rent', 6, 180),
    (p_org, l2, 'signed', current_date - 61, current_date - 60, current_date + 300, 'aggregate_base_rent', 6, 180),
    (p_org, l3, 'signed', current_date - 31, current_date - 30, current_date + 335, 'aggregate_base_rent', 5, 120),
    (p_org, l4, 'signed', current_date - 11, current_date - 10, current_date + 170, 'sale_price', 3, 180),
    (p_org, l5, 'sent', null, null, null, 'aggregate_base_rent', 6, null);
  insert into public.listing_spaces (org_id, listing_id, space_id) values
    (p_org, l1, s11), (p_org, l1, s12), (p_org, l2, s21), (p_org, l2, s22), (p_org, l3, s41), (p_org, l3, s42), (p_org, l5, s51);
  insert into public.listing_agents (org_id, listing_id, user_id, role, split_pct) values
    (p_org, l1, p_owner, 'lead', 100), (p_org, l2, p_owner, 'lead', 100), (p_org, l4, p_owner, 'lead', 100);
  if v_agent <> p_owner then
    insert into public.listing_agents (org_id, listing_id, user_id, role, split_pct) values
      (p_org, l3, v_agent, 'lead', 60), (p_org, l3, p_owner, 'co_list', 40), (p_org, l5, v_agent, 'lead', 100);
  else
    insert into public.listing_agents (org_id, listing_id, user_id, role, split_pct) values
      (p_org, l3, p_owner, 'lead', 100), (p_org, l5, p_owner, 'lead', 100);
  end if;

  update public.listings set status = 'active' where id in (l1, l2, l3, l4);
  update public.listings set status = 'marketing' where id = l2;
  update public.listings set status = 'pending_agreement' where id = l5;
  update public.listings set asking_rent = 115 where id = l1;  -- price reduction lands in pricing history

  insert into public.listing_inquiries (org_id, listing_id, contact_id, company_id, channel, received_at, message) values
    (p_org, l1, c7, co_t3, 'sign_call', now() - interval '9 days', 'Looking for a second-gen kitchen with patio.'),
    (p_org, l1, c5, co_t1, 'listing_portal', now() - interval '4 days', 'Would they split suite 100?'),
    (p_org, l2, c6, co_t2, 'broker', now() - interval '6 days', 'Gowanus Strength needs 4,000 SF with high ceilings.'),
    (p_org, l3, c10, co_t6, 'email', now() - interval '2 days', 'Drive-thru required for Pierogi Express.');
  insert into public.listing_showings (org_id, listing_id, space_id, contact_id, company_id, scheduled_at, duration_min, status, feedback, assigned_to) values
    (p_org, l1, s11, c7, co_t3, now() - interval '5 days', 45, 'completed', 'Liked the patio; concerned about parking.', p_owner),
    (p_org, l2, s21, c6, co_t2, now() + interval '2 days', 30, 'scheduled', null, p_owner),
    (p_org, l3, s41, c10, co_t6, now() + interval '4 days', 30, 'scheduled', null, v_agent);

  -- Leads across the pipeline
  insert into public.leads (org_id, contact_id, company_id, lead_type, title, status, qualification_score, assigned_to, lead_source_id, next_action_at)
  values (p_org, c7, co_t3, 'tenant_prospect', 'Brownstone Kitchen second location', 'meeting_scheduled', 80, p_owner, src_sign, now() + interval '1 day');
  insert into public.leads (org_id, contact_id, company_id, lead_type, title, status, qualification_score, assigned_to, lead_source_id, next_action_at)
  values (p_org, c6, co_t2, 'tenant_prospect', 'Gowanus Strength SoHo expansion', 'active_opportunity', 85, p_owner, src_ref, now() + interval '2 days');
  insert into public.leads (org_id, contact_id, company_id, lead_type, title, status, qualification_score, assigned_to, lead_source_id, next_action_at)
  values (p_org, c10, co_t6, 'tenant_prospect', 'Pierogi Express Staten Island drive-thru', 'contacted', 60, v_agent, src_portal, now() - interval '1 day');
  insert into public.leads (org_id, contact_id, company_id, lead_type, title, status, qualification_score, assigned_to, lead_source_id, next_action_at)
  values (p_org, c5, co_t1, 'tenant_prospect', 'Stoop Coffee Astoria cafe', 'qualified', 55, v_agent, src_sign, now() + interval '5 days');
  insert into public.leads (org_id, contact_id, company_id, lead_type, title, status, assigned_to, lead_source_id, next_action_at)
  values (p_org, c4, co_ll4, 'owner_prospect', 'Greenpoint Kiln: other holdings', 'researching', p_owner, src_cold, now() + interval '7 days');
  insert into public.leads (org_id, contact_id, company_id, lead_type, title, status, assigned_to, lead_source_id)
  values (p_org, c9, co_t5, 'tenant_prospect', 'Kent Ave Threads second store', 'nurturing', p_owner, src_ref);
  insert into public.leads (org_id, contact_id, company_id, lead_type, title, status, lost_reason, assigned_to)
  values (p_org, c8, co_t4, 'tenant_prospect', 'Slope Smiles Dental relocation', 'lost', 'Renewed in place', v_agent);
  insert into public.leads (org_id, company_id, lead_type, title, status, assigned_to, lead_source_id)
  values (p_org, co_ll2, 'landlord_prospect', 'Prospect Retail: Astoria listing', 'new', v_agent, src_ref) returning id into ld;
  -- converting the landlord lead into the Astoria listing
  update public.leads set status = 'qualified' where id = ld;
  update public.leads set status = 'converted', converted_listing_id = l5 where id = ld;

  -- Activities, notes, tasks with links
  insert into public.activities (org_id, activity_type, occurred_at, subject, body, outcome, duration_min, assigned_to)
  values (p_org, 'showing', now() - interval '5 days', 'Tour of Bedford Ave suite 100', 'Walked kitchen and patio with Andre.', 'Interested; wants parking info', 45, p_owner) returning id into v_act;
  insert into public.activity_links (org_id, activity_id, contact_id) values (p_org, v_act, c7);
  insert into public.activity_links (org_id, activity_id, listing_id) values (p_org, v_act, l1);
  insert into public.activities (org_id, activity_type, occurred_at, subject, outcome, duration_min, assigned_to)
  values (p_org, 'call', now() - interval '12 days', 'Pricing call with Elena', 'Approved rent reduction to $115/SF gross', 15, p_owner) returning id into v_act;
  insert into public.activity_links (org_id, activity_id, contact_id) values (p_org, v_act, c1);
  insert into public.activity_links (org_id, activity_id, listing_id) values (p_org, v_act, l1);

  insert into public.notes (org_id, body, pinned) values (p_org, 'Landlord will consider a TI allowance for a 10-year restaurant deal.', true) returning id into v_note;
  insert into public.note_links (org_id, note_id, listing_id) values (p_org, v_note, l1);
  insert into public.note_links (org_id, note_id, contact_id) values (p_org, v_note, c1);
  insert into public.notes (org_id, body) values (p_org, 'Broadway R-2 availability not re-confirmed since summer; call property manager.') returning id into v_note;
  insert into public.note_links (org_id, note_id, space_id) values (p_org, v_note, s22);

  insert into public.tasks (org_id, title, due_at, priority, assigned_to) values (p_org, 'Send parking plan to Andre', now() - interval '1 day', 'high', p_owner) returning id into v_task;
  insert into public.task_links (org_id, task_id, contact_id) values (p_org, v_task, c7);
  insert into public.tasks (org_id, title, due_at, assigned_to) values (p_org, 'Re-verify Broadway R-2 availability', now() + interval '2 days', p_owner) returning id into v_task;
  insert into public.task_links (org_id, task_id, space_id) values (p_org, v_task, s22);
  insert into public.tasks (org_id, title, due_at, assigned_to) values (p_org, 'Get Astoria listing agreement signed', now() + interval '3 days', v_agent) returning id into v_task;
  insert into public.task_links (org_id, task_id, listing_id) values (p_org, v_task, l5);

  perform set_config('request.jwt.claims', '', true);

  return jsonb_build_object(
    'properties', (select count(*) from public.properties where org_id = p_org),
    'spaces',     (select count(*) from public.property_spaces where org_id = p_org),
    'companies',  (select count(*) from public.companies where org_id = p_org),
    'contacts',   (select count(*) from public.contacts where org_id = p_org),
    'listings',   (select count(*) from public.listings where org_id = p_org),
    'leads',      (select count(*) from public.leads where org_id = p_org));
end
$$;
comment on function private.seed_demo_data(uuid, uuid, uuid) is 'Development only: fills an empty organization with fictional New York City retail data.';

revoke execute on function private.seed_demo_data(uuid, uuid, uuid) from public, anon, authenticated;
