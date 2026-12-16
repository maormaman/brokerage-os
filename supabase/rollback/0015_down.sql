-- Rollback 0015: drop the covering FK indexes it created (all named *_cidx).
do $$
declare r record;
begin
  for r in select schemaname, indexname from pg_catalog.pg_indexes where schemaname = 'public' and indexname like '%\_cidx' loop
    execute format('drop index %I.%I', r.schemaname, r.indexname);
  end loop;
end
$$;
