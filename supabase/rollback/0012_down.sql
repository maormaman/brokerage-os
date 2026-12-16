-- Rollback 0012 (listings). Roll back 0013-0015 first. Only safe while data is synthetic.
alter table if exists public.leads drop constraint if exists leads_converted_listing_fk;
drop table if exists public.listing_performance, public.listing_showings, public.listing_inquiries,
  public.listing_pricing_history, public.listing_status_history, public.listing_agreements,
  public.listing_agents, public.listing_spaces, public.listings cascade;
drop function if exists private.tg_listing_space_same_property();
drop function if exists private.tg_user_is_member();
drop function if exists private.tg_listing_pricing_history();
drop function if exists private.tg_listing_status_rules();
delete from private.status_transitions where lifecycle = 'listing';
drop type if exists public.commission_basis, public.listing_exclusivity, public.listing_transaction_type, public.listing_status;
