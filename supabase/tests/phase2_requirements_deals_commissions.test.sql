-- Phase 2 tests: requirements, deals, terms, commissions, splits, payments, pipeline views, isolation.
-- Runs inside one transaction and rolls back; all users, orgs and records are synthetic.
-- Every lookup is scoped to the test org, because the persistent demo org also exists.
-- Run with `supabase test db`, or via scripts/mcp_test_wrap.py for the Supabase MCP.
begin;
select plan(50);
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

select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000001","role":"authenticated"}', true);
set local role authenticated;
insert into _ctx select 'orgA', (public.create_organization('Test Brokerage A', 'test-org-a')).id;
insert into public.organization_members (org_id, user_id, role) values
  ((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000002', 'agent'),
  ((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000004', 'read_only'),
  ((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000005', 'admin');
reset role;

select private.seed_demo_data((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-a000-000000000002');
select is(
  private.seed_demo_pipeline((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000001', '00000000-0000-4000-a000-000000000002'),
  '{"requirements":4,"deals":6,"commissions":2}'::jsonb, 'demo pipeline creates requirements, deals and commissions');
select throws_ok($$ select private.seed_demo_pipeline((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000001') $$,
  'P0001', null, 'demo pipeline refuses an org that already has deals');

insert into _ctx select 'r1', id from public.client_requirements where title like 'Brownstone Kitchen%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'r4', id from public.client_requirements where title like 'Stoop Coffee%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'd1', id from public.deals where name like 'Brownstone Kitchen%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'd2', id from public.deals where name like 'Gowanus Strength%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'd4', id from public.deals where name like 'Pierogi Express%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'd5', id from public.deals where name like 'Manhattan Ave%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'd6', id from public.deals where name like 'Kent Ave%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 'cm2', id from public.commissions where deal_id = (select v from _ctx where k='d2');
insert into _ctx select 'p1', id from public.properties where name like 'Bedford Corner%' and org_id = (select v from _ctx where k='orgA');
insert into _ctx select 's31', s.id from public.property_spaces s join public.properties p on p.id = s.property_id where p.name like 'Fifth Avenue%' and s.suite = '301' and s.org_id = (select v from _ctx where k='orgA');

-- Owner A: seeded views --------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000001","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.v_active_requirements), 4, 'four requirements are active');
select is((select count(*)::int from public.v_upcoming_milestones), 3, 'three milestones fall in the next 14 days');
select is((select sum(weighted_commission) from public.v_deal_pipeline), 450820.00::numeric, 'weighted pipeline adds up');
select is((select sum(outstanding) from public.v_commission_receivables), 17850.00::numeric, 'half of the renewal commission is outstanding');
select is((select status::text from public.commissions where deal_id = (select id from public.deals where name like 'Slope Smiles%')), 'partially_paid', 'a partial payment marks the commission partially paid');
select is((select array_agg(version order by version) from public.deal_terms where deal_id = (select v from _ctx where k='d1')), array[1,2], 'offer and counter are versions 1 and 2');
select is((select probability_pct from public.deals where id = (select v from _ctx where k='d1')), 50.00::numeric, 'LOI submitted takes the 50 percent default');
select is((select count(*)::int from public.deal_stage_history where deal_id = (select v from _ctx where k='d1')), 2, 'deal history records negotiation and LOI submitted');

-- Deal lifecycle
select throws_ok($$ select public.change_status('deal', (select v from _ctx where k='d1'), 'qualified') $$, '23514', null, 'deal cannot jump back from LOI to qualified');
select lives_ok($$ select public.change_status('deal', (select v from _ctx where k='d1'), 'negotiation', 'LOI rejected') $$, 'deal falls back from LOI to negotiation');
select throws_ok($$ select public.change_status('deal', (select v from _ctx where k='d5'), 'lost') $$, '23514', null, 'losing a deal needs a reason');
select lives_ok($$ select public.change_status('deal', (select v from _ctx where k='d5'), 'on_hold') $$, 'deal goes on hold');
select throws_ok($$ select public.change_status('deal', (select v from _ctx where k='d5'), 'negotiation') $$, '23514', null, 'deal on hold returns only to its prior stage');
select lives_ok($$ select public.change_status('deal', (select v from _ctx where k='d5'), 'qualified') $$, 'deal on hold returns to its prior stage');
select lives_ok($$ select public.change_status('deal', (select v from _ctx where k='d6'), 'qualified') $$, 'lost deal reopens to qualified');
update public.deals set probability_pct = 33, probability_source = 'manual' where id = (select v from _ctx where k='d4');
select lives_ok($$ select public.change_status('deal', (select v from _ctx where k='d4'), 'negotiation') $$, 'deal with a manual probability moves stage');
select is((select probability_pct from public.deals where id = (select v from _ctx where k='d4')), 33.00::numeric, 'manual probability is kept across stage changes');

-- Executing creates the commission; closing waits for the cash
select lives_ok($$ select public.change_status('deal', (select v from _ctx where k='d1'), 'executed') $$, 'deal is executed');
insert into _ctx select 'cm1', id from public.commissions where deal_id = (select v from _ctx where k='d1');
select is((select status::text || ' ' || gross_amount::text from public.commissions where id = (select v from _ctx where k='cm1')), 'earned 195840.00', 'executing creates an earned commission from the estimate');
select ok((select executed_on = current_date from public.deals where id = (select v from _ctx where k='d1')), 'execution date is stamped');
select throws_ok($$ select public.change_status('deal', (select v from _ctx where k='d1'), 'closed') $$, '23514', null, 'deal cannot close while commission is unpaid');
insert into public.commission_payments (org_id, commission_id, amount, method, reference)
  values ((select v from _ctx where k='orgA'), (select v from _ctx where k='cm1'), 195840, 'wire', 'Test wire');
select is((select status::text from public.commissions where id = (select v from _ctx where k='cm1')), 'paid', 'full payment marks the commission paid');
select lives_ok($$ select public.change_status('deal', (select v from _ctx where k='d1'), 'closed') $$, 'deal closes once commission is paid');
select lives_ok($$ select public.change_status('requirement', (select v from _ctx where k='r1'), 'fulfilled') $$, 'requirement with a deal can be fulfilled');

-- Commission and split rules
select throws_ok($$ insert into public.commission_payments (org_id, commission_id, amount) values ((select v from _ctx where k='orgA'), (select v from _ctx where k='cm2'), 1000) $$,
  '23514', null, 'no payment on a projected commission');
select throws_ok($$ insert into public.commission_splits (org_id, commission_id, recipient_user_id, split_pct) values ((select v from _ctx where k='orgA'), (select v from _ctx where k='cm2'), '00000000-0000-4000-a000-000000000005', 10) $$,
  '23514', null, 'splits cannot exceed 100 percent');
select throws_ok($$ insert into public.commission_splits (org_id, commission_id, recipient_user_id, split_pct) values ((select v from _ctx where k='orgA'), (select v from _ctx where k='cm1'), '00000000-0000-4000-b000-000000000001', 10) $$,
  '23503', null, 'split to a non-member is rejected');
select throws_ok($$ update public.commission_payments set amount = 1 where commission_id = (select v from _ctx where k='cm1') $$, '42501', null, 'payments are append-only');
select throws_ok($$ update public.deal_terms set base_rent = 1 where deal_id = (select v from _ctx where k='d1') $$, '42501', null, 'terms are append-only');
select throws_ok($$ insert into public.deal_properties (org_id, deal_id, property_id, space_id) values ((select v from _ctx where k='orgA'), (select v from _ctx where k='d5'), (select v from _ctx where k='p1'), (select v from _ctx where k='s31')) $$,
  '23514', null, 'deal space must belong to the deal property');
select throws_ok($$ insert into public.note_links (org_id, note_id, deal_id, requirement_id) select n.org_id, n.id, (select v from _ctx where k='d1'), (select v from _ctx where k='r1') from public.notes n where n.org_id = (select v from _ctx where k='orgA') limit 1 $$,
  '23514', null, 'link row points at one deal or requirement, not both');
select lives_ok($$ insert into public.note_links (org_id, note_id, deal_id) select n.org_id, n.id, (select v from _ctx where k='d1') from public.notes n where n.org_id = (select v from _ctx where k='orgA') limit 1 $$,
  'note links to a deal');
select lives_ok($$ select public.change_status('deal', (select v from _ctx where k='d2'), 'executed') $$, 'SoHo deal is executed');
select is((select status::text from public.commissions where id = (select v from _ctx where k='cm2')), 'earned', 'executing turns a projected commission into earned');
reset role;

-- Agent: requirement rules and settings -----------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000002","role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ insert into public.deal_stage_defaults (org_id, stage, probability_pct) values ((select v from _ctx where k='orgA'), 'qualified', 90) $$,
  '42501', null, 'agent cannot change stage defaults');
select lives_ok($$ select public.change_status('requirement', (select v from _ctx where k='r4'), 'touring') $$, 'agent moves own requirement to touring');
select throws_ok($$ select public.change_status('requirement', (select v from _ctx where k='r4'), 'fulfilled') $$, '23514', null, 'requirement without a deal cannot be fulfilled');
select lives_ok($$ select public.change_status('requirement', (select v from _ctx where k='r4'), 'paused') $$, 'requirement is paused');
select throws_ok($$ select public.change_status('requirement', (select v from _ctx where k='r4'), 'active') $$, '23514', null, 'paused requirement returns only to its prior status');
select lives_ok($$ select public.change_status('requirement', (select v from _ctx where k='r4'), 'closed') $$, 'paused requirement can be closed');
select throws_ok($$ select public.change_status('requirement', (select v from _ctx where k='r4'), 'active', 'client is back') $$, '42501', null, 'only an admin reopens a closed requirement');
reset role;

-- Admin: reopen, write-off, stage default override --------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000005","role":"authenticated"}', true);
set local role authenticated;
select lives_ok($$ select public.change_status('requirement', (select v from _ctx where k='r4'), 'active', 'client is back') $$, 'admin reopens a closed requirement with a reason');
select lives_ok($$ select public.change_status('commission', (select v from _ctx where k='cm2'), 'written_off', 'landlord dispute settled') $$, 'admin writes off a commission with a reason');
insert into public.deal_stage_defaults (org_id, stage, probability_pct) values ((select v from _ctx where k='orgA'), 'requirements_confirmed', 30);
select lives_ok($$ select public.change_status('deal', (select v from _ctx where k='d5'), 'requirements_confirmed') $$, 'deal moves to requirements confirmed');
select is((select probability_pct from public.deals where id = (select v from _ctx where k='d5')), 30.00::numeric, 'org override of the stage default is applied');
reset role;

-- Read-only ----------------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000004","role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ select public.change_status('deal', (select v from _ctx where k='d4'), 'loi_submitted') $$, 'P0002', null, 'read-only cannot move a deal');
reset role;

-- Owner B: isolation -------------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-b000-000000000001","role":"authenticated"}', true);
set local role authenticated;
insert into _ctx select 'orgB', (public.create_organization('Test Brokerage B', 'test-org-b')).id;
select is((select count(*)::int from public.deals) + (select count(*)::int from public.client_requirements) + (select count(*)::int from public.commissions), 0, 'owner B sees no org A deals, requirements or commissions');
select throws_ok($$ insert into public.deals (org_id, name, deal_type, representation, requirement_id) values ((select v from _ctx where k='orgB'), 'Cross-org', 'lease', 'tenant', (select v from _ctx where k='r1')) $$,
  '23503', null, 'org B cannot attach an org A requirement');
reset role;

select * from finish();
rollback;
