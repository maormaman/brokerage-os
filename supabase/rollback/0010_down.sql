-- Rollback 0010 (CRM). Roll back 0011-0015 first. Only safe while data is synthetic.
drop table if exists public.duplicate_candidates, public.contact_list_members, public.contact_lists, public.contact_tags,
  public.contact_preferences, public.lead_status_history, public.leads, public.contact_relationships, public.contact_roles,
  public.company_contacts, public.contact_phones, public.contact_emails, public.contacts, public.companies cascade;
drop function if exists private.tg_contact_duplicates();
drop function if exists private.tg_contact_point_duplicates();
drop function if exists private.tg_lead_converted_at();
drop function if exists private.tg_lead_dnc_to_contact();
delete from private.status_transitions where lifecycle = 'lead';
drop type if exists public.lead_status, public.lead_type, public.contact_channel;
