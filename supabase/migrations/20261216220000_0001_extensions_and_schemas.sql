-- 0001 Extensions and schemas
-- Phase 0 / Foundation
-- Rollback: supabase/rollback/0001_down.sql

-- Extensions live in the `extensions` schema (Supabase convention).
create extension if not exists postgis    with schema extensions;
create extension if not exists pg_trgm    with schema extensions;
create extension if not exists unaccent   with schema extensions;
create extension if not exists citext     with schema extensions;
create extension if not exists btree_gist with schema extensions;
create extension if not exists pgtap      with schema extensions;

-- `private`: helper functions, job internals, provider config. Not exposed by the Data API.
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;
-- Policies call private helpers as the querying role, so authenticated needs USAGE
-- (functions are granted one by one; tables in private are never granted).
grant usage on schema private to authenticated, service_role;
-- Postgres grants EXECUTE to PUBLIC on new functions; each migration revokes it in `private`
-- and grants only the helpers that RLS policies need.

-- `audit`: append-only change log. Not exposed by the Data API.
create schema if not exists audit;
revoke all on schema audit from public, anon, authenticated;
grant usage on schema audit to service_role;

comment on schema private is 'Brokerage OS internals: security helpers, triggers, job internals. Never exposed through the Data API.';
comment on schema audit   is 'Brokerage OS append-only audit trail.';
