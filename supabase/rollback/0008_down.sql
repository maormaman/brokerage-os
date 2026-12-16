-- Rollback 0008: restore the 0004 select policies and drop can_see_row.
drop policy if exists addresses_select on public.addresses;
create policy addresses_select on public.addresses for select to authenticated
  using (org_id in (select private.user_org_ids()) and (deleted_at is null or (select private.can_see_deleted(org_id))));
drop policy if exists documents_select on public.documents;
create policy documents_select on public.documents for select to authenticated
  using (org_id in (select private.user_org_ids())
         and (deleted_at is null or (select private.can_see_deleted(org_id)))
         and (sensitivity <> 'restricted' or created_by = (select auth.uid())
              or (select private.has_role(org_id, array['owner','admin','broker']::public.org_role[]))));
drop policy if exists activities_select on public.activities;
create policy activities_select on public.activities for select to authenticated
  using (org_id in (select private.user_org_ids()) and (deleted_at is null or (select private.can_see_deleted(org_id))));
drop policy if exists notes_select on public.notes;
create policy notes_select on public.notes for select to authenticated
  using (org_id in (select private.user_org_ids())
         and (visibility = 'org' or created_by = (select auth.uid()))
         and (deleted_at is null or (select private.can_see_deleted(org_id))));
drop policy if exists tasks_select on public.tasks;
create policy tasks_select on public.tasks for select to authenticated
  using (org_id in (select private.user_org_ids()) and (deleted_at is null or (select private.can_see_deleted(org_id))));
drop function if exists private.can_see_row(uuid, timestamptz, uuid);
