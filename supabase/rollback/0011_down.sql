-- Rollback 0011 (inventory). Roll back 0012-0015 first. Only safe while data is synthetic.
drop table if exists public.neighboring_businesses, public.property_tax_records, public.property_transactions,
  public.property_valuations, public.property_features, public.property_tenants, public.space_status_history,
  public.property_spaces, public.property_managers, public.property_ownership, public.property_parcels, public.parcels,
  public.property_status_history, public.properties, public.shopping_centers cascade;
drop function if exists private.tg_property_location();
drop function if exists private.tg_space_leased_requires_tenant();
delete from private.status_transitions where lifecycle in ('property', 'space');
drop type if exists public.lease_structure, public.rent_basis, public.property_status, public.space_status;
