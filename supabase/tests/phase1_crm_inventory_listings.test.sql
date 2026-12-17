-- Phase 1 tests: demo seed, status transitions, listing rules, link tables, views, search RPCs, isolation.
-- Runs inside one transaction and rolls back; all users, orgs and records are synthetic.
-- Run with `supabase test db`, or via scripts/mcp_test_wrap.py for the Supabase MCP.
begin;
select plan(54);
grant all on table __tcache__ to authenticated, anon;
grant all on sequence __tcache___id_seq to authenticated, anon;

create temp table _ctx (k text primary key, v uuid);
grant all on _ctx to authenticated, anon;

insert into auth.users (id, email, aud, role, instance_id) values
  ('00000000-0000-4000-a000-000000000001', 'owner.a@example.test',    'authenticated', 'authenticated', '00000000-0000-0000-0000-000000000000'),
  ('00000000-0000-4000-a000-000000000002', 'agent.a@example.test',    'authenticated', 'authenticated', '00000000-0000-0000-0000-000000000000'),
  ('00000000-0000-4000-a000-000000000004', 'readonly.a@example.test', 'authenticated', 'authenticated', '00000000-0000-0000-0000-000000000000'),
  ('00000000-0000-4000-a000-000000000005', 'admin.a@example.test',    'authenticated', 'authenticated', '00000000-0000-0000-0000-000000000000'),
  ('00000000-0000-4000-b000-000000000001', 'owner.b@example.test',    'authenticated', 'authenticated', '00000000-0000-0000-0000-000000000000');

-- Org A with members, then the demo seed (runs as the database owner) --------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000001","role":"authenticated"}', true);
set local role authenticated;
insert into _ctx select 'orgA', (public.create_organization('Test Brokerage A', 'test-org-a')).id;
insert into public.organization_members (org_id, user_id, role) values
  ((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000002', 'agent'),
  ((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000004', 'read_only'),
  ((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000005', 'admin');
reset role;

select is(
  private.seed_demo_data((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-a000-000000000002'),
  '{"properties":6,"spaces":15,"companies":11,"contacts":12,"listings":5,"leads":8}'::jsonb,
  'demo seed creates the expected NYC records');
select throws_ok($$ select private.seed_demo_data((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000001') $$,
  'P0001', null, 'demo seed refuses a non-empty organization');
select is((select count(*)::int from public.markets where org_id = (select v from _ctx where k='orgA')), 5, 'one market per NYC borough');

insert into _ctx select 'l1', id from public.listings where title like 'Bedford Ave corner%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'l3', id from public.listings where title like 'Hylan Commons drive-thru%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'l4', id from public.listings where title like 'Manhattan Ave mixed-use%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'p3', id from public.properties where name like 'Fifth Avenue Storefronts%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 's11', s.id from public.property_spaces s join public.properties p on p.id = s.property_id where p.name like 'Bedford Corner%' and s.suite = '100' and s.org_id = (select v from _ctx where k='orgA');
insert into _ctx select 's31', s.id from public.property_spaces s join public.properties p on p.id = s.property_id where p.name like 'Fifth Avenue%' and s.suite = '301' and s.org_id = (select v from _ctx where k='orgA');
insert into _ctx select 's32', s.id from public.property_spaces s join public.properties p on p.id = s.property_id where p.name like 'Fifth Avenue%' and s.suite = '305' and s.org_id = (select v from _ctx where k='orgA');
insert into _ctx select 's44', s.id from public.property_spaces s where s.suite = 'A-8' and s.org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'a1', address_id from public.properties where name like 'Bedford Corner%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'c1', id from public.contacts where last_name = 'Kowalski-Demo' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'c7', id from public.contacts where last_name = 'Baptiste-Demo' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'c10', id from public.contacts where last_name = 'Duarte-Demo' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'co_t5', id from public.companies where legal_name = 'Kent Avenue Threads Corp' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'lead_stoop', id from public.leads where title = 'Stoop Coffee Astoria cafe' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'lead_pierogi', id from public.leads where title like 'Pierogi Express%' and org_id = (select v from _ctx where k='orgA');

-- Owner A: seeded views and history ---------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000001","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.v_active_listings), 4, 'four listings are live (active or marketing)');
select is((select count(*)::int from public.listing_status_history where listing_id = (select l.id from public.listings l where l.title like 'Broadway SoHo%')), 3, 'listing history records draft, active and marketing');
select is((select count(*)::int from public.listing_pricing_history where listing_id = (select v from _ctx where k='l1')), 2, 'price reduction is kept in pricing history');
select is((select array_agg(listing_id) from public.v_expiring_listings), array[(select v from _ctx where k='l1')], 'listing expiring within 60 days is flagged');
select is((select count(*)::int from public.v_stale_inventory), 3, 'three available spaces are unverified for over 30 days');
select ok((select bool_or(needs_verification) from public.v_available_spaces where suite = 'R-2'), 'space unverified for 120 days needs verification');
select is((select count(*)::int from public.v_overdue_follow_ups where kind = 'task'), 1, 'overdue task shows in follow-ups');
select ok((select last_contacted_at is not null from public.contacts where id = (select v from _ctx where k='c7')), 'logged showing updates last_contacted_at');
select ok((select converted_at is not null and converted_listing_id is not null from public.leads where title = 'Prospect Retail: Astoria listing'), 'converted lead links to its listing');
select ok((select count(*) > 0 from public.contact_activities where contact_id = (select v from _ctx where k='c1')), 'contact activity view joins through links');

-- Listing lifecycle and rules
select throws_ok($$ select public.change_status('listing', (select v from _ctx where k='l1'), 'draft') $$, '23514', null, 'active listing cannot go back to draft');
select lives_ok($$ select public.change_status('listing', (select v from _ctx where k='l3'), 'under_loi') $$, 'listing moves to under LOI');
select lives_ok($$ select public.change_status('listing', (select v from _ctx where k='l3'), 'under_contract') $$, 'listing moves to under contract');
select throws_ok($$ select public.change_status('listing', (select v from _ctx where k='l3'), 'sold') $$, '23514', null, 'lease listing cannot be marked sold');
select lives_ok($$ select public.change_status('listing', (select v from _ctx where k='l3'), 'leased') $$, 'lease listing can be marked leased');
select throws_ok($$ select public.change_status('listing', (select v from _ctx where k='l4'), 'leased') $$, '23514', null, 'sale listing cannot jump to leased');
with x as (
  insert into public.listings (org_id, property_id, transaction_type, title, asking_rent, rent_basis)
  values ((select v from _ctx where k='orgA'), (select v from _ctx where k='p3'), 'lease', 'Test listing', 90, 'per_sf_year') returning id)
insert into _ctx select 'lnew', id from x;
select throws_ok($$ select public.change_status('listing', (select v from _ctx where k='lnew'), 'active') $$, '23514', null, 'activation needs a signed agreement');
select throws_ok($$ insert into public.listing_agreements (org_id, listing_id, status) values ((select v from _ctx where k='orgA'), (select v from _ctx where k='lnew'), 'signed') $$, '23514', null, 'signed agreement needs a signed date');
insert into public.listing_agreements (org_id, listing_id, status, signed_on) values ((select v from _ctx where k='orgA'), (select v from _ctx where k='lnew'), 'signed', current_date);
select throws_ok($$ select public.change_status('listing', (select v from _ctx where k='lnew'), 'active') $$, '23514', null, 'lease listing needs a space before activation');
select throws_ok($$ insert into public.listing_spaces (org_id, listing_id, space_id) values ((select v from _ctx where k='orgA'), (select v from _ctx where k='lnew'), (select v from _ctx where k='s11')) $$, '23514', null, 'space from another property cannot be listed');
insert into public.listing_spaces (org_id, listing_id, space_id) values ((select v from _ctx where k='orgA'), (select v from _ctx where k='lnew'), (select v from _ctx where k='s31'));
select lives_ok($$ select public.change_status('listing', (select v from _ctx where k='lnew'), 'active', 'agreement signed today') $$, 'listing activates with agreement and space');
select is((select reason from public.listing_status_history where listing_id = (select v from _ctx where k='lnew') order by id desc limit 1), 'agreement signed today', 'reason is recorded in history');
select throws_ok($$ insert into public.listings (org_id, property_id, transaction_type, asking_price, asking_rent, rent_basis) values ((select v from _ctx where k='orgA'), (select v from _ctx where k='p3'), 'sale', 100, 10, 'per_sf_year') $$, '23514', null, 'sale listing cannot carry asking rent');

-- Spaces and tenancy
select throws_ok($$ select public.change_status('space', (select v from _ctx where k='s31'), 'occupied') $$, '23514', null, 'available space cannot jump to occupied');
select lives_ok($$ select public.change_status('space', (select v from _ctx where k='s44'), 'under_lease') $$, 'space moves to under lease');
select throws_ok($$ select public.change_status('space', (select v from _ctx where k='s44'), 'leased') $$, '23514', null, 'space cannot be leased without a tenant record');
insert into public.property_tenants (org_id, property_id, space_id, tenant_company_id, lease_start)
  select (select v from _ctx where k='orgA'), property_id, id, (select v from _ctx where k='co_t5'), current_date from public.property_spaces where id = (select v from _ctx where k='s44');
select lives_ok($$ select public.change_status('space', (select v from _ctx where k='s44'), 'leased') $$, 'space is leased once a tenant record exists');
select throws_ok($$ insert into public.property_tenants (org_id, property_id, space_id, tenant_company_id, lease_start, lease_end)
  values ((select v from _ctx where k='orgA'), (select v from _ctx where k='p3'), (select v from _ctx where k='s32'), (select v from _ctx where k='co_t5'), '2025-01-01', '2030-12-31') $$,
  '23P01', null, 'overlapping leases on one space are rejected');

-- Leads
select throws_ok($$ update public.leads set status = 'lost', lost_reason = 'Chose another site' where id = (select v from _ctx where k='lead_stoop') $$, '23514', null, 'losing a lead needs a reason in history');
select lives_ok($$ select public.change_status('lead', (select v from _ctx where k='lead_stoop'), 'responded', 'replied to email') $$, 'lead moves forward with a reason');
select throws_ok($$ select public.change_status('lead', (select v from _ctx where k='lead_stoop'), 'new') $$, '23514', null, 'lead cannot move backwards on the main path');

-- Link tables
select throws_ok($$ insert into public.note_links (org_id, note_id, contact_id, listing_id) select org_id, id, (select v from _ctx where k='c1'), (select v from _ctx where k='l1') from public.notes limit 1 $$, '23514', null, 'link row must point at exactly one record');
select throws_ok($$ insert into public.note_links (org_id, note_id) select org_id, id from public.notes limit 1 $$, '23514', null, 'link row cannot be empty');

-- Search RPCs
select is((select count(*)::int from public.search_available_spaces((select v from _ctx where k='orgA'), 40.7177, -73.9573, 1500)), 3, 'radius search finds the three spaces within 1.5 km of Bedford Ave');
select is((select property_name from public.search_available_spaces((select v from _ctx where k='orgA'), 40.7177, -73.9573, 1500) limit 1), 'Bedford Corner (demo)', 'radius search returns nearest first');
select is((select count(*)::int from public.search_available_spaces((select v from _ctx where k='orgA'), p_restaurant => true)), 2, 'restaurant-ready filter');
select is((select count(*)::int from public.search_available_spaces((select v from _ctx where k='orgA'), p_min_sf => 3000)), 3, 'minimum size filter');
select is((select full_name from public.search_contacts((select v from _ctx where k='orgA'), 'Elena Kowalsky') limit 1), 'Elena Kowalski-Demo', 'fuzzy name search tolerates a typo');
select is((select full_name from public.search_contacts((select v from _ctx where k='orgA'), '718-555-0107') limit 1), 'Andre Baptiste-Demo', 'phone search ignores formatting');
select is((select count(*)::int from public.search_contacts((select v from _ctx where k='orgA'), p_role => 'broker')), 1, 'role filter');

-- Duplicates
insert into public.contacts (org_id, first_name, last_name) values ((select v from _ctx where k='orgA'), 'Elena', 'Kowalski-Demo');
select ok((select count(*) > 0 from public.duplicate_candidates where status = 'open'), 'same-name contact is flagged as a possible duplicate');
reset role;

-- Agent: DNC propagation and admin-only reopen ----------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000002","role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ select public.change_status('listing', (select v from _ctx where k='l1'), 'marketing') $$, 'P0002', null, 'agent cannot change status of the owner''s listing');
select lives_ok($$ select public.change_status('lead', (select v from _ctx where k='lead_pierogi'), 'do_not_contact') $$, 'agent marks own lead do-not-contact');
select ok((select do_not_contact from public.contacts where id = (select v from _ctx where k='c10')), 'do-not-contact propagates to the contact');
select throws_ok($$ select public.change_status('lead', (select v from _ctx where k='lead_pierogi'), 'researching', 'asked to be contacted again') $$, '42501', null, 'only an admin can reopen a do-not-contact lead');
reset role;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000005","role":"authenticated"}', true);
set local role authenticated;
select lives_ok($$ select public.change_status('lead', (select v from _ctx where k='lead_pierogi'), 'researching', 'asked to be contacted again') $$, 'admin reopens a do-not-contact lead with a reason');
reset role;

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000004","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.v_active_listings), 4, 'read-only sees live listings');
select throws_ok($$ select public.change_status('listing', (select v from _ctx where k='l1'), 'marketing') $$, 'P0002', null, 'read-only cannot change status');
reset role;

-- Owner B: isolation ----------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-b000-000000000001","role":"authenticated"}', true);
set local role authenticated;
insert into _ctx select 'orgB', (public.create_organization('Test Brokerage B', 'test-org-b')).id;
select is((select count(*)::int from public.listings) + (select count(*)::int from public.contacts) + (select count(*)::int from public.property_spaces), 0, 'owner B sees no org A listings, contacts or spaces');
select is((select count(*)::int from public.search_available_spaces((select v from _ctx where k='orgA'))), 0, 'owner B gets nothing from org A space search');
select throws_ok($$ insert into public.properties (org_id, address_id) values ((select v from _ctx where k='orgB'), (select v from _ctx where k='a1')) $$, '23503', null, 'org B cannot attach an org A address');
reset role;

select * from finish();
rollback;
