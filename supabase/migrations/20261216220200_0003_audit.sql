-- 0003 Audit trail and standard-trigger installer
-- Phase 0 / Foundation
-- Rollback: supabase/rollback/0003_down.sql

create table audit.log (
  id             bigint generated always as identity primary key,
  org_id         uuid,
  table_schema   text not null,
  table_name     text not null,
  row_id         uuid,
  action         text not null check (action in ('INSERT','UPDATE','DELETE')),
  old_data       jsonb,
  new_data       jsonb,
  changed_fields text[],
  actor_id       uuid,
  actor_role     text,
  txid           bigint not null default txid_current(),
  at             timestamptz not null default now()
);
create index audit_log_org_at_idx  on audit.log (org_id, at desc);
create index audit_log_row_idx     on audit.log (table_name, row_id, at desc);
comment on table audit.log is 'Append-only change log for every domain table. Not exposed through the Data API.';

-- Append-only: block updates and deletes, even for table owners going through triggers.
create or replace function audit.tg_block_mutation()
returns trigger
language plpgsql set search_path = ''
as $$
begin
  raise exception 'audit.log is append-only' using errcode = '42501';
end
$$;
create trigger audit_log_no_update before update or delete on audit.log
  for each statement execute function audit.tg_block_mutation();

create or replace function audit.tg_log_change()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_old jsonb := case when tg_op in ('UPDATE','DELETE') then to_jsonb(old) end;
  v_new jsonb := case when tg_op in ('INSERT','UPDATE') then to_jsonb(new) end;
  v_changed text[];
  v_row jsonb := coalesce(v_new, v_old);
begin
  if tg_op = 'UPDATE' then
    select array_agg(k order by k) into v_changed
    from jsonb_object_keys(v_new) k
    where (v_new -> k) is distinct from (v_old -> k)
      and k not in ('updated_at', 'updated_by');
    if v_changed is null then
      return null; -- nothing meaningful changed
    end if;
  end if;

  insert into audit.log (org_id, table_schema, table_name, row_id, action, old_data, new_data, changed_fields, actor_id, actor_role)
  values (
    coalesce(private.try_uuid(v_row ->> 'org_id'), case when tg_table_name = 'organizations' then private.try_uuid(v_row ->> 'id') end),
    tg_table_schema, tg_table_name, private.try_uuid(v_row ->> 'id'), tg_op,
    v_old, v_new, v_changed,
    (select auth.uid()), coalesce(nullif(current_setting('request.jwt.claim.role', true), ''), current_user)
  );
  return null;
end
$$;

-- Installs the standard trigger set on a domain table:
--   stamp (created/updated by/at), org_id immutability, soft-delete guard (if deleted_at exists), audit.
create or replace function private.install_standard_triggers(p_table regclass)
returns void
language plpgsql set search_path = ''
as $$
declare
  v_name   text := (select c.relname from pg_catalog.pg_class c where c.oid = p_table);
  v_has    boolean;
begin
  execute format('create trigger %I before insert or update on %s for each row execute function private.tg_stamp()', v_name || '_stamp', p_table);

  select exists (select 1 from pg_catalog.pg_attribute where attrelid = p_table and attname = 'org_id' and not attisdropped) into v_has;
  if v_has then
    execute format('create trigger %I before update on %s for each row execute function private.tg_org_immutable()', v_name || '_org_immutable', p_table);
  end if;

  select exists (select 1 from pg_catalog.pg_attribute where attrelid = p_table and attname = 'deleted_at' and not attisdropped) into v_has;
  if v_has then
    execute format('create trigger %I before update on %s for each row execute function private.tg_soft_delete_guard()', v_name || '_soft_delete_guard', p_table);
  end if;

  execute format('create trigger %I after insert or update or delete on %s for each row execute function audit.tg_log_change()', v_name || '_audit', p_table);
end
$$;

-- Audit the tenancy tables created in 0002.
create trigger organizations_audit        after insert or update or delete on public.organizations        for each row execute function audit.tg_log_change();
create trigger organization_members_audit after insert or update or delete on public.organization_members for each row execute function audit.tg_log_change();
create trigger org_settings_audit         after insert or update or delete on public.org_settings         for each row execute function audit.tg_log_change();

-- Admin read access to the audit trail, scoped to their organization.
create or replace function public.get_audit_trail(p_org uuid, p_table text default null, p_row uuid default null, p_limit int default 100, p_before timestamptz default null)
returns setof audit.log
language plpgsql stable security definer set search_path = ''
as $$
begin
  if not private.is_admin(p_org) then
    raise exception 'only owners and administrators can read the audit trail' using errcode = '42501';
  end if;
  return query
    select l.* from audit.log l
    where l.org_id = p_org
      and (p_table is null or l.table_name = p_table)
      and (p_row is null or l.row_id = p_row)
      and (p_before is null or l.at < p_before)
    order by l.at desc
    limit least(greatest(p_limit, 1), 500);
end
$$;
revoke all on function public.get_audit_trail(uuid, text, uuid, int, timestamptz) from public, anon;
grant execute on function public.get_audit_trail(uuid, text, uuid, int, timestamptz) to authenticated;
comment on function public.get_audit_trail(uuid, text, uuid, int, timestamptz) is 'Paginated audit trail for owners/admins. Capability: audit.read';

revoke execute on all functions in schema audit from public, anon, authenticated;
revoke execute on all functions in schema private from public, anon, authenticated;
grant execute on function private.user_org_ids()                    to authenticated;
grant execute on function private.is_member(uuid)                   to authenticated;
grant execute on function private.has_role(uuid, public.org_role[]) to authenticated;
grant execute on function private.is_admin(uuid)                    to authenticated;
grant execute on function private.can_write(uuid)                   to authenticated;
grant execute on function private.can_edit(uuid, uuid, uuid)        to authenticated;
grant execute on function private.can_soft_delete(uuid, uuid)       to authenticated;
grant execute on function private.can_see_deleted(uuid)             to authenticated;
grant execute on function private.shares_org(uuid)                  to authenticated;
grant execute on function private.try_uuid(text)                    to authenticated;
