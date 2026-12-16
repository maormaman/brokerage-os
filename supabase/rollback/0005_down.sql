-- Rollback 0005. Refuses to run if any object exists in the buckets (protects real files).
do $$ begin
  if exists (select 1 from storage.objects where bucket_id in ('documents','media')) then
    raise exception 'buckets are not empty; remove files deliberately before rolling back';
  end if;
end $$;
drop policy if exists brokerage_objects_select on storage.objects;
drop policy if exists brokerage_objects_insert on storage.objects;
drop policy if exists brokerage_objects_update on storage.objects;
drop policy if exists brokerage_objects_delete on storage.objects;
delete from storage.buckets where id in ('documents','media');
