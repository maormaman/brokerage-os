-- Rollback 0007: remove the explicit API grants (tables become unreachable through the API again).
revoke select, update on public.organizations from authenticated;
revoke select, insert, update, delete on public.organization_members from authenticated;
revoke select, update on public.profiles, public.org_settings from authenticated;
revoke select, insert, update on public.addresses, public.documents, public.activities, public.notes, public.tasks from authenticated;
revoke select, insert on audit.log from service_role;
