-- Rollback 0009 (framework, lookups, markets). Roll back 0010-0015 first. Only safe while data is synthetic.
drop table if exists public.submarkets, public.markets, public.tags, public.lead_sources cascade;
drop table if exists public.retail_categories, public.property_types, public.contact_role_types cascade;
drop function if exists private.tg_status_transition();
drop table if exists private.status_transitions;
drop function if exists private.apply_rls(regclass, text, text);
