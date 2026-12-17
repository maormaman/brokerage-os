-- Phase 0 tests: org isolation, role matrix, soft delete, audit, storage, guards.
-- Runs inside one transaction and rolls back; all users and orgs are synthetic.
-- Run with `supabase test db`, or via scripts/mcp_test_wrap.py for the Supabase MCP.
begin;
select plan(46);
grant all on table __tcache__ to authenticated, anon;
grant all on sequence __tcache___id_seq to authenticated, anon;

create temp table _ctx (k text primary key, v uuid);
grant all on _ctx to authenticated, anon;

-- Synthetic users ----------------------------------------------------------
insert into auth.users (id, email, aud, role, instance_id) values
  ('00000000-0000-4000-a000-000000000001', 'owner.a@example.test',     'authenticated', 'authenticated', '00000000-0000-0000-0000-000000000000'),
  ('00000000-0000-4000-a000-000000000002', 'agent.a@example.test',     'authenticated', 'authenticated', '00000000-0000-0000-0000-000000000000'),
  ('00000000-0000-4000-a000-000000000003', 'assistant.a@example.test', 'authenticated', 'authenticated', '00000000-0000-0000-0000-000000000000'),
  ('00000000-0000-4000-a000-000000000004', 'readonly.a@example.test',  'authenticated', 'authenticated', '00000000-0000-0000-0000-000000000000'),
  ('00000000-0000-4000-a000-000000000005', 'admin.a@example.test',     'authenticated', 'authenticated', '00000000-0000-0000-0000-000000000000'),
  ('00000000-0000-4000-b000-000000000001', 'owner.b@example.test',     'authenticated', 'authenticated', '00000000-0000-0000-0000-000000000000');

select is((select count(*)::int from public.profiles where id::text like '00000000-0000-4000-a%' or id::text like '00000000-0000-4000-b%'), 6, 'sign-up trigger creates a profile per user');

-- Owner A creates org A ------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000001","role":"authenticated"}', true);
set local role authenticated;
insert into _ctx select 'orgA', (public.create_organization('Test Brokerage A', 'test-org-a')).id;
select is((select count(*)::int from public.organizations), 1, 'owner A sees exactly one organization');
select is((select outbound_mode::text from public.org_settings), 'disabled', 'outbound mode defaults to disabled');
select lives_ok($$
  insert into public.organization_members (org_id, user_id, role) values
    ((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000002', 'agent'),
    ((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000003', 'assistant'),
    ((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000004', 'read_only'),
    ((select v from _ctx where k='orgA'), '00000000-0000-4000-a000-000000000005', 'admin')
$$, 'owner can add members');
select lives_ok($$
  insert into public.tasks (org_id, title, created_by) values ((select v from _ctx where k='orgA'), 'Call landlord about suite 104', '00000000-0000-4000-b000-000000000001')
$$, 'owner creates a task');
select is((select created_by from public.tasks where title = 'Call landlord about suite 104'), '00000000-0000-4000-a000-000000000001'::uuid, 'created_by cannot be spoofed');
select lives_ok($$ insert into public.notes (org_id, body) values ((select v from _ctx where k='orgA'), 'Landlord prefers email') $$, 'owner creates a note');
select lives_ok($$ insert into public.activities (org_id, activity_type, subject) values ((select v from _ctx where k='orgA'), 'call', 'Intro call') $$, 'owner logs an activity');
select lives_ok($$ insert into public.addresses (org_id, line1, city, state, postal_code) values ((select v from _ctx where k='orgA'), '100 Test Plaza', 'Brooklyn', 'NY', '11201') $$, 'owner creates an address');
select throws_ok($$ insert into public.documents (org_id, bucket, storage_path, file_name) values ((select v from _ctx where k='orgA'), 'documents', 'not-my-org/lease.pdf', 'lease.pdf') $$, '23514', null, 'document path must start with the org folder');
select lives_ok($$ insert into storage.objects (bucket_id, name, owner_id) values ('documents', (select v from _ctx where k='orgA')::text || '/test/lease.pdf', '00000000-0000-4000-a000-000000000001') $$, 'owner uploads into own org folder');
select throws_ok($$ update public.organization_members set role = 'agent' where user_id = '00000000-0000-4000-a000-000000000001' $$, '23514', null, 'last owner cannot be demoted');
select lives_ok($$ insert into public.tasks (org_id, title, assigned_to) values ((select v from _ctx where k='orgA'), 'Assigned to agent', '00000000-0000-4000-a000-000000000002') $$, 'owner assigns a task to an agent');
select throws_ok($$ insert into public.tasks (org_id, title, assigned_to) values ((select v from _ctx where k='orgA'), 'Bad assignee', '00000000-0000-4000-b000-000000000001') $$, '23503', null, 'cannot assign to a non-member');
reset role;

-- Owner B creates org B and probes org A -------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-b000-000000000001","role":"authenticated"}', true);
set local role authenticated;
insert into _ctx select 'orgB', (public.create_organization('Test Brokerage B', 'test-org-b')).id;
select is((select count(*)::int from public.organizations), 1, 'owner B sees only org B');
select is((select count(*)::int from public.tasks), 0, 'owner B sees no org A tasks');
select is((select count(*)::int from public.notes), 0, 'owner B sees no org A notes');
select is((select count(*)::int from public.organization_members where org_id = (select v from _ctx where k='orgA')), 0, 'owner B sees no org A members');
select is((select count(*)::int from public.profiles where id = '00000000-0000-4000-a000-000000000001'), 0, 'owner B cannot read org A profiles');
select throws_ok($$ insert into public.tasks (org_id, title) values ((select v from _ctx where k='orgA'), 'Injected') $$, '42501', null, 'owner B cannot insert into org A');
select results_eq($$ with u as (update public.tasks set title = 'hijacked' where org_id = (select v from _ctx where k='orgA') returning 1) select count(*)::int from u $$, $$ values (0) $$, 'owner B cannot update org A tasks');
select is((select count(*)::int from storage.objects where bucket_id = 'documents'), 0, 'owner B cannot list org A files');
select throws_ok($$ insert into storage.objects (bucket_id, name) values ('documents', (select v from _ctx where k='orgA')::text || '/x/evil.pdf') $$, '42501', null, 'owner B cannot upload into org A folder');
select throws_ok($$ select * from public.get_audit_trail((select v from _ctx where k='orgA')) $$, '42501', null, 'owner B cannot read org A audit trail');
reset role;

-- Read-only user in A ----------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000004","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.tasks), 2, 'read-only sees org tasks');
select throws_ok($$ insert into public.tasks (org_id, title) values ((select v from _ctx where k='orgA'), 'nope') $$, '42501', null, 'read-only cannot create');
select results_eq($$ with u as (update public.tasks set title = 'nope' returning 1) select count(*)::int from u $$, $$ values (0) $$, 'read-only cannot edit');
reset role;

-- Agent in A -------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000002","role":"authenticated"}', true);
set local role authenticated;
select lives_ok($$ insert into public.tasks (org_id, title) values ((select v from _ctx where k='orgA'), 'Agent own task') $$, 'agent creates own task');
select results_eq($$ with u as (update public.tasks set priority = 'high' where title = 'Call landlord about suite 104' returning 1) select count(*)::int from u $$, $$ values (0) $$, 'agent cannot edit owner''s unassigned task');
select results_eq($$ with u as (update public.tasks set priority = 'high' where title = 'Assigned to agent' returning 1) select count(*)::int from u $$, $$ values (1) $$, 'agent can edit a task assigned to them');
select lives_ok($$ update public.tasks set deleted_at = now() where title = 'Agent own task' $$, 'agent soft-deletes own task');
select is((select count(*)::int from public.tasks where title = 'Agent own task' and deleted_at is not null), 1, 'author still sees own soft-deleted task (trash)');
select lives_ok($$ insert into public.notes (org_id, body, visibility) values ((select v from _ctx where k='orgA'), 'Agent private note', 'private') $$, 'agent writes a private note');
select results_eq($$ with u as (update public.org_settings set outbound_mode = 'sandbox' returning 1) select count(*)::int from u $$, $$ values (0) $$, 'agent cannot change org settings');
reset role;

-- Assistant in A ---------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000003","role":"authenticated"}', true);
set local role authenticated;
select results_eq($$ with u as (update public.tasks set description = 'prep comps' where title = 'Call landlord about suite 104' returning 1) select count(*)::int from u $$, $$ values (1) $$, 'assistant can edit any org task');
select throws_ok($$ update public.tasks set deleted_at = now() where title = 'Call landlord about suite 104' $$, '42501', null, 'assistant cannot soft-delete');
select is((select count(*)::int from public.tasks where title = 'Agent own task'), 0, 'soft-deleted task hidden from other members');
reset role;

-- Admin in A -------------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000005","role":"authenticated"}', true);
set local role authenticated;
select throws_ok($$ update public.organization_members set role = 'owner' where user_id = '00000000-0000-4000-a000-000000000002' $$, '42501', null, 'admin cannot grant owner');
select throws_ok($$ update public.org_settings set outbound_mode = 'live' $$, '42501', null, 'admin cannot enable live outbound');
reset role;

-- Owner A again ----------------------------------------------------------------
select set_config('request.jwt.claims', '{"sub":"00000000-0000-4000-a000-000000000001","role":"authenticated"}', true);
set local role authenticated;
select is((select count(*)::int from public.tasks where title = 'Agent own task'), 1, 'owner sees soft-deleted rows (trash)');
select is((select count(*)::int from public.notes where body = 'Agent private note'), 0, 'private note hidden from other members');
select throws_ok($$ delete from public.tasks $$, '42501', null, 'hard delete is blocked for everyone through the API');
select throws_ok($$ update public.tasks set org_id = (select v from _ctx where k='orgB') where title = 'Assigned to agent' $$, '42501', null, 'org_id cannot be moved to another org');
select ok((select count(*) from public.get_audit_trail((select v from _ctx where k='orgA'))) > 0, 'owner reads org A audit trail');
select throws_ok($$ select count(*) from audit.log $$, '42501', null, 'audit schema is not directly readable');
reset role;

-- Anonymous --------------------------------------------------------------------
set local role anon;
select throws_ok($$ select count(*) from public.tasks $$, '42501', null, 'anonymous users have no table access');
reset role;

select * from finish();
rollback;
