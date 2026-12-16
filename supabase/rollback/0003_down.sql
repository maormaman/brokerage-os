-- Rollback 0003
drop trigger if exists organizations_audit on public.organizations;
drop trigger if exists organization_members_audit on public.organization_members;
drop trigger if exists org_settings_audit on public.org_settings;
drop function if exists public.get_audit_trail(uuid, text, uuid, int, timestamptz);
drop function if exists private.install_standard_triggers(regclass);
drop table if exists audit.log;
drop function if exists audit.tg_log_change();
drop function if exists audit.tg_block_mutation();
