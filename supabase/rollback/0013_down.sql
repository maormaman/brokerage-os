-- Rollback 0013 (link tables, views, RPCs). Roll back 0014-0015 first. Only safe while data is synthetic.
drop function if exists public.search_contacts(uuid, text, text, integer, integer);
drop function if exists public.search_available_spaces(uuid, double precision, double precision, integer, numeric, numeric, text, public.space_status[], boolean, integer, integer);
drop function if exists public.change_status(text, uuid, text, text);
drop view if exists public.v_upcoming_showings, public.v_overdue_follow_ups, public.v_lead_pipeline, public.v_stale_inventory,
  public.v_expiring_listings, public.v_active_listings, public.v_available_spaces, public.listing_documents,
  public.property_images, public.property_documents, public.contact_activities, public.contact_notes;
drop table if exists public.document_links, public.task_links, public.note_links, public.activity_links cascade;
drop function if exists private.tg_activity_touches_contact();
drop function if exists private.create_link_table(text, text, text);
