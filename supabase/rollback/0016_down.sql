-- Rollback 0016 (client requirements). Roll back 0017 and 0018 first. Only safe while data is synthetic.
alter table public.leads drop constraint if exists leads_converted_requirement_fk;

drop table if exists public.requirement_status_history, public.requirement_preferences,
  public.requirement_property_types, public.requirement_locations, public.client_requirements cascade;

delete from private.status_transitions where lifecycle = 'requirement';
drop function if exists private.tg_requirement_status_rules();
drop type if exists public.financial_qualification, public.requirement_transaction, public.requirement_status;
