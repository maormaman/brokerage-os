-- 0015 Covering indexes for foreign keys (performance advisor 0001_unindexed_foreign_keys)
-- Rollback: supabase/rollback/0015_down.sql
--
-- Composite org-scoped FKs (org_id, x) need an index whose leading columns match, so that
-- cascades and joins from the parent side do not scan the child table. The created_by /
-- updated_by / deleted_by / changed_by / reviewed_by / invited_by columns are excluded on purpose:
-- auth.users rows are never deleted in normal operation and those columns are not join keys.
-- Every index created here is named <table>_<constraint>_cidx so the rollback can find them.

do $$
declare
  r record;
  v_cols text;
  v_name text;
begin
  for r in
    select c.conrelid::regclass as tbl, cl.relname, c.conname, c.conkey
    from pg_catalog.pg_constraint c
    join pg_catalog.pg_class cl on cl.oid = c.conrelid
    join pg_catalog.pg_namespace n on n.oid = cl.relnamespace
    where c.contype = 'f' and n.nspname = 'public'
      and c.conname !~ '_(created|updated|deleted|changed|reviewed|invited)_by_fkey$'
      and not exists (
        select 1 from pg_catalog.pg_index i
        where i.indrelid = c.conrelid
          and i.indpred is null
          and (i.indkey::int2[])[0:cardinality(c.conkey) - 1] @> c.conkey
          and (i.indkey::int2[])[0:cardinality(c.conkey) - 1] <@ c.conkey)
    order by 2, 3
  loop
    select string_agg(format('%I', a.attname), ', ' order by k.ord)
      into v_cols
    from unnest(r.conkey) with ordinality k(attnum, ord)
    join pg_catalog.pg_attribute a on a.attrelid = r.tbl and a.attnum = k.attnum;
    v_name := left(r.relname || '_' || r.conname, 58) || '_cidx';
    execute format('create index %I on %s (%s)', v_name, r.tbl, v_cols);
  end loop;
end
$$;
