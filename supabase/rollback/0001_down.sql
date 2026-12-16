-- Rollback 0001 (extensions are left installed if other objects depend on them)
drop schema if exists audit;
drop schema if exists private;
drop extension if exists pgtap;
drop extension if exists btree_gist;
drop extension if exists unaccent;
drop extension if exists pg_trgm;
drop extension if exists postgis;
-- citext is kept if any column still uses it
