-- Rollback 0018 (pipeline views, change_status for requirements/deals/commissions, demo pipeline seed,
-- reusable covering-index function). Roll back before 0017. Only safe while data is synthetic.
drop view if exists public.v_upcoming_milestones, public.v_active_requirements, public.v_commission_forecast,
  public.v_commission_receivables, public.v_deal_pipeline, public.v_open_deals,
  public.requirement_documents, public.deal_documents;
drop function if exists private.seed_demo_pipeline(uuid, uuid, uuid);
drop function if exists private.create_fk_covering_indexes();

-- Covering indexes that 0018 created on Phase 2 tables and columns (the rest go with their tables in 0017/0016).
do $$
declare r record;
begin
  for r in
    select i.schemaname, i.indexname from pg_catalog.pg_indexes i
    where i.schemaname = 'public' and i.indexname like '%\_cidx'
      and (i.tablename in ('client_requirements','requirement_locations','requirement_property_types','requirement_preferences',
                           'requirement_status_history','deal_stage_defaults','deals','deal_stage_history','deal_participants',
                           'deal_properties','deal_terms','letters_of_intent','deal_milestones','deal_expenses','commissions',
                           'commission_status_history','commission_splits','commission_payments')
           or i.indexdef ~ '\((requirement_id|deal_id|org_id, requirement_id|org_id, deal_id|org_id, converted_requirement_id|org_id, converted_deal_id)\)')
  loop
    execute format('drop index %I.%I', r.schemaname, r.indexname);
  end loop;
end
$$;

-- change_status as it was in 0013
create or replace function public.change_status(p_entity text, p_id uuid, p_status text, p_reason text default null)
returns text
language plpgsql security invoker set search_path = ''
as $$
declare
  v_table text;
  v_col   text;
  v_type  text;
  v_rows  int;
begin
  case p_entity
    when 'lead'     then v_table := 'leads';           v_col := 'status';              v_type := 'public.lead_status';
    when 'listing'  then v_table := 'listings';        v_col := 'status';              v_type := 'public.listing_status';
    when 'space'    then v_table := 'property_spaces'; v_col := 'availability_status'; v_type := 'public.space_status';
    when 'property' then v_table := 'properties';      v_col := 'status';              v_type := 'public.property_status';
    else raise exception 'unknown entity %', p_entity using errcode = '22023';
  end case;
  perform set_config('app.status_reason', coalesce(p_reason, ''), true);
  execute format('update public.%I set %I = $1::%s where id = $2', v_table, v_col, v_type) using p_status, p_id;
  get diagnostics v_rows = row_count;
  perform set_config('app.status_reason', '', true);
  if v_rows = 0 then
    raise exception '% % not found or not editable by you', p_entity, p_id using errcode = 'P0002';
  end if;
  return p_status;
end
$$;
comment on function public.change_status(text, uuid, text, text) is 'Capability: lead.change_status, listing.change_status, space.change_status, property.change_status';
revoke all on function public.change_status(text, uuid, text, text) from public, anon;
grant execute on function public.change_status(text, uuid, text, text) to authenticated;
