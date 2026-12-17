-- Rollback 0017 (deals, terms, LOIs, milestones, expenses, commissions, splits, payments).
-- Roll back 0018 first. Deletes every deal and commission and the link rows that point at deals or
-- requirements. Only safe while data is synthetic.

-- Link tables back to the 0013 shape (requirement_id and deal_id were both added here)
do $$
declare
  t text;
  k text;
begin
  foreach t in array array['activity_links','note_links','task_links','document_links'] loop
    k := case t when 'activity_links' then 'activity_id' when 'note_links' then 'note_id'
                when 'task_links' then 'task_id' else 'document_id' end;
    execute format('delete from public.%I where requirement_id is not null or deal_id is not null', t);
    execute format('alter table public.%I drop constraint %I, drop constraint %I', t, t || '_exactly_one', t || '_unique');
    execute format('alter table public.%I drop column requirement_id, drop column deal_id', t);
    execute format('alter table public.%I add constraint %I check (num_nonnulls(contact_id, company_id, lead_id, property_id, space_id, listing_id) = 1)', t, t || '_exactly_one');
    execute format('alter table public.%I add constraint %I unique nulls not distinct (%I, contact_id, company_id, lead_id, property_id, space_id, listing_id)', t, t || '_unique', k);
  end loop;
end
$$;

alter table public.leads drop constraint if exists leads_converted_deal_fk;

drop table if exists public.commission_payments, public.commission_splits, public.commission_status_history,
  public.commissions, public.deal_expenses, public.deal_milestones, public.letters_of_intent, public.deal_terms,
  public.deal_properties, public.deal_participants, public.deal_stage_history, public.deals,
  public.deal_stage_defaults cascade;

delete from private.status_transitions where lifecycle in ('deal','commission');

drop function if exists private.tg_deal_executed();
drop function if exists private.tg_deal_stage_rules();
drop function if exists private.tg_commission_payment_status();
drop function if exists private.tg_commission_split_rules();
drop function if exists private.tg_commission_amount();
drop function if exists private.tg_deal_terms_version();
drop function if exists private.tg_deal_property_space();
drop function if exists private.default_stage_probability(uuid, public.deal_stage);

drop type if exists public.commission_status, public.deal_representation, public.deal_type, public.deal_stage;
