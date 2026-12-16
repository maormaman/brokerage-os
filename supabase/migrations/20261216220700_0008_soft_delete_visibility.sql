-- 0008 Soft-delete visibility: the author keeps seeing their own soft-deleted rows.
-- Found by the Phase 0 tests: an agent's soft delete of their own record failed with
-- "new row violates row-level security policy" because, after the update, the row was no
-- longer visible to them. Trash remains hidden from everyone else except owner/admin/broker.
-- Rollback: re-create the select policies from 0004.

create or replace function private.can_see_row(p_org uuid, p_deleted_at timestamptz, p_created_by uuid)
returns boolean
language sql stable security definer set search_path = ''
as $$
  select p_org in (select private.user_org_ids())
     and (p_deleted_at is null
          or p_created_by = (select auth.uid())
          or private.can_see_deleted(p_org))
$$;
revoke execute on function private.can_see_row(uuid, timestamptz, uuid) from public, anon;
grant execute on function private.can_see_row(uuid, timestamptz, uuid) to authenticated;

drop policy addresses_select on public.addresses;
create policy addresses_select on public.addresses for select to authenticated
  using ((select private.can_see_row(org_id, deleted_at, created_by)));

drop policy documents_select on public.documents;
create policy documents_select on public.documents for select to authenticated
  using ((select private.can_see_row(org_id, deleted_at, created_by))
         and (sensitivity <> 'restricted' or created_by = (select auth.uid())
              or (select private.has_role(org_id, array['owner','admin','broker']::public.org_role[]))));

drop policy activities_select on public.activities;
create policy activities_select on public.activities for select to authenticated
  using ((select private.can_see_row(org_id, deleted_at, created_by)));

drop policy notes_select on public.notes;
create policy notes_select on public.notes for select to authenticated
  using ((select private.can_see_row(org_id, deleted_at, created_by))
         and (visibility = 'org' or created_by = (select auth.uid())));

drop policy tasks_select on public.tasks;
create policy tasks_select on public.tasks for select to authenticated
  using ((select private.can_see_row(org_id, deleted_at, created_by)));
