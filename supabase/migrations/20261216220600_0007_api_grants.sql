-- 0007 Explicit Data API grants
-- Found by the Phase 0 tests: this project does not auto-grant table privileges to the
-- `authenticated` role, so every table's API access is granted explicitly here.
-- No DELETE is granted on soft-deleted tables: hard delete is impossible through the API.
-- `anon` gets nothing. Rollback: revoke the same privileges.

grant select, update                 on public.organizations        to authenticated;
grant select, insert, update, delete on public.organization_members to authenticated;
grant select, update                 on public.profiles             to authenticated;
grant select, update                 on public.org_settings         to authenticated;

grant select, insert, update on public.addresses  to authenticated;
grant select, insert, update on public.documents  to authenticated;
grant select, insert, update on public.activities to authenticated;
grant select, insert, update on public.notes      to authenticated;
grant select, insert, update on public.tasks      to authenticated;

grant select, insert, update, delete on all tables in schema public to service_role;
grant select, insert on audit.log to service_role;

revoke all on all tables in schema public from anon;
