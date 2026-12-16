-- 0005 Private storage buckets and org-scoped storage policies
-- Phase 0 / Foundation
-- Path convention: <org_id>/<entity>/<entity_id>/<file>
-- Rollback: supabase/rollback/0005_down.sql

insert into storage.buckets (id, name, public, file_size_limit)
values
  ('documents', 'documents', false, 52428800),   -- 50 MB: leases, LOIs, agreements, flyers
  ('media',     'media',     false, 26214400)    -- 25 MB: property photos
on conflict (id) do nothing;

create policy brokerage_objects_select on storage.objects for select to authenticated
  using (bucket_id in ('documents', 'media')
         and (select private.is_member(private.try_uuid((storage.foldername(name))[1]))));

create policy brokerage_objects_insert on storage.objects for insert to authenticated
  with check (bucket_id in ('documents', 'media')
              and (select private.can_write(private.try_uuid((storage.foldername(name))[1]))));

create policy brokerage_objects_update on storage.objects for update to authenticated
  using (bucket_id in ('documents', 'media')
         and (select private.can_write(private.try_uuid((storage.foldername(name))[1]))))
  with check (bucket_id in ('documents', 'media')
              and (select private.can_write(private.try_uuid((storage.foldername(name))[1]))));

create policy brokerage_objects_delete on storage.objects for delete to authenticated
  using (bucket_id in ('documents', 'media')
         and (select private.has_role(private.try_uuid((storage.foldername(name))[1]),
                                      array['owner','admin','broker']::public.org_role[])));
