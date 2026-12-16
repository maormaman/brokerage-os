-- 0013 Link tables, read views and Phase 1 RPCs
-- Rollback: supabase/rollback/0013_down.sql

------------------------------------------------------------------------
-- Link tables: one typed FK per entity, exactly one set.
-- requirement_id and deal_id are added in Phase 2.
------------------------------------------------------------------------
create or replace function private.create_link_table(p_name text, p_parent text, p_parent_col text)
returns void
language plpgsql set search_path = ''
as $$
begin
  execute format($f$
    create table public.%1$I (
      id          uuid primary key default gen_random_uuid(),
      org_id      uuid not null,
      %3$I        uuid not null,
      contact_id  uuid,
      company_id  uuid,
      lead_id     uuid,
      property_id uuid,
      space_id    uuid,
      listing_id  uuid,
      created_at  timestamptz not null default now(),
      created_by  uuid references auth.users (id) on delete set null default auth.uid(),
      constraint %1$s_exactly_one check (num_nonnulls(contact_id, company_id, lead_id, property_id, space_id, listing_id) = 1),
      constraint %1$s_unique unique nulls not distinct (%3$I, contact_id, company_id, lead_id, property_id, space_id, listing_id),
      foreign key (org_id, %3$I)       references public.%2$I (org_id, id) on delete cascade,
      foreign key (org_id, contact_id)  references public.contacts (org_id, id) on delete cascade,
      foreign key (org_id, company_id)  references public.companies (org_id, id) on delete cascade,
      foreign key (org_id, lead_id)     references public.leads (org_id, id) on delete cascade,
      foreign key (org_id, property_id) references public.properties (org_id, id) on delete cascade,
      foreign key (org_id, space_id)    references public.property_spaces (org_id, id) on delete cascade,
      foreign key (org_id, listing_id)  references public.listings (org_id, id) on delete cascade
    )$f$, p_name, p_parent, p_parent_col);
  execute format('create index %I on public.%I (contact_id) where contact_id is not null',   p_name || '_contact_idx',  p_name);
  execute format('create index %I on public.%I (company_id) where company_id is not null',   p_name || '_company_idx',  p_name);
  execute format('create index %I on public.%I (lead_id) where lead_id is not null',         p_name || '_lead_idx',     p_name);
  execute format('create index %I on public.%I (property_id) where property_id is not null', p_name || '_property_idx', p_name);
  execute format('create index %I on public.%I (space_id) where space_id is not null',       p_name || '_space_idx',    p_name);
  execute format('create index %I on public.%I (listing_id) where listing_id is not null',   p_name || '_listing_idx',  p_name);
  perform private.apply_rls(format('public.%I', p_name)::regclass, 'link');
end
$$;

select private.create_link_table('activity_links', 'activities', 'activity_id');
select private.create_link_table('note_links',     'notes',      'note_id');
select private.create_link_table('task_links',     'tasks',      'task_id');
select private.create_link_table('document_links', 'documents',  'document_id');

-- Logging a call, meeting or email against a contact updates last_contacted_at.
create or replace function private.tg_activity_touches_contact()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_at timestamptz;
begin
  if new.contact_id is null then
    return new;
  end if;
  select a.occurred_at into v_at from public.activities a
  where a.id = new.activity_id and a.activity_type in ('call','meeting','email','text_message','site_visit','showing');
  if v_at is not null then
    update public.contacts set last_contacted_at = v_at
    where id = new.contact_id and (last_contacted_at is null or last_contacted_at < v_at);
  end if;
  return new;
end
$$;
create trigger activity_links_touch_contact after insert on public.activity_links
  for each row execute function private.tg_activity_touches_contact();

------------------------------------------------------------------------
-- Views (security_invoker: RLS of the caller applies)
------------------------------------------------------------------------
create view public.contact_notes with (security_invoker = on) as
  select l.contact_id, n.* from public.note_links l join public.notes n on n.id = l.note_id
  where l.contact_id is not null and n.deleted_at is null;

create view public.contact_activities with (security_invoker = on) as
  select l.contact_id, a.* from public.activity_links l join public.activities a on a.id = l.activity_id
  where l.contact_id is not null and a.deleted_at is null;

create view public.property_documents with (security_invoker = on) as
  select l.property_id, d.* from public.document_links l join public.documents d on d.id = l.document_id
  where l.property_id is not null and d.deleted_at is null and d.doc_type <> 'image';

create view public.property_images with (security_invoker = on) as
  select l.property_id, d.* from public.document_links l join public.documents d on d.id = l.document_id
  where l.property_id is not null and d.deleted_at is null and d.doc_type = 'image';

create view public.listing_documents with (security_invoker = on) as
  select l.listing_id, d.* from public.document_links l join public.documents d on d.id = l.document_id
  where l.listing_id is not null and d.deleted_at is null;

create view public.v_available_spaces with (security_invoker = on) as
  select s.id as space_id, s.org_id, s.property_id, p.name as property_name, a.line1, a.city, a.state, a.postal_code,
         p.location, p.submarket_id, s.suite, s.available_sf, s.min_divisible_sf, s.max_contiguous_sf, s.frontage_ft,
         s.ceiling_height_ft, s.availability_status, s.available_on, s.restaurant_ready, s.grease_trap, s.venting,
         s.outdoor_seating, s.drive_thru, s.end_cap, s.permitted_uses, s.last_verified_at, s.confidence,
         (s.last_verified_at is null or s.last_verified_at < now() - interval '90 days') as needs_verification,
         l.id as listing_id, l.status as listing_status, l.asking_rent, l.rent_basis, l.lease_structure, l.nnn_amount, l.opex_basis
  from public.property_spaces s
  join public.properties p on p.id = s.property_id and p.deleted_at is null
  join public.addresses a on a.id = p.address_id
  left join lateral (
    select l.* from public.listing_spaces ls join public.listings l on l.id = ls.listing_id
    where ls.space_id = s.id and l.deleted_at is null and l.status in ('active','marketing','under_negotiation','under_loi')
    order by l.created_at desc limit 1
  ) l on true
  where s.deleted_at is null and s.availability_status in ('available','coming_available','under_negotiation','under_loi');

create view public.v_active_listings with (security_invoker = on) as
  select l.id, l.org_id, l.title, l.transaction_type, l.status, l.asking_price, l.asking_rent, l.rent_basis, l.lease_structure,
         l.starts_on, l.expires_on, (l.expires_on - current_date) as days_to_expiry, l.assigned_to,
         p.id as property_id, p.name as property_name, a.line1, a.city,
         (select count(*) from public.listing_spaces ls where ls.listing_id = l.id) as space_count,
         (select coalesce(sum(s.available_sf), 0) from public.listing_spaces ls join public.property_spaces s on s.id = ls.space_id where ls.listing_id = l.id) as total_available_sf,
         (select count(*) from public.listing_inquiries i where i.listing_id = l.id) as inquiries,
         (select count(*) from public.listing_showings sh where sh.listing_id = l.id and sh.status = 'completed') as showings_completed
  from public.listings l
  join public.properties p on p.id = l.property_id
  join public.addresses a on a.id = p.address_id
  where l.deleted_at is null and l.status in ('active','marketing','under_negotiation','under_loi','under_contract');

create view public.v_expiring_listings with (security_invoker = on) as
  select l.id as listing_id, l.org_id, l.title, l.status, l.expires_on as listing_expires_on,
         ag.expires_on as agreement_expires_on,
         least(l.expires_on, ag.expires_on) as next_expiry,
         least(l.expires_on, ag.expires_on) - current_date as days_left, l.assigned_to
  from public.listings l
  left join lateral (
    select a.expires_on from public.listing_agreements a where a.listing_id = l.id and a.status = 'signed'
    order by a.expires_on desc nulls last limit 1
  ) ag on true
  where l.deleted_at is null and l.status in ('active','marketing','under_negotiation','under_loi','under_contract')
    and least(l.expires_on, ag.expires_on) <= current_date + 60;

create view public.v_stale_inventory with (security_invoker = on) as
  select s.id as space_id, s.org_id, s.property_id, s.suite, s.availability_status, s.last_verified_at,
         coalesce(current_date - s.last_verified_at::date, null) as days_since_verified
  from public.property_spaces s
  where s.deleted_at is null and s.availability_status in ('available','coming_available')
    and (s.last_verified_at is null or s.last_verified_at < now() - interval '30 days');

create view public.v_lead_pipeline with (security_invoker = on) as
  select org_id, status, lead_type, count(*) as leads,
         count(*) filter (where next_action_at < now()) as overdue_next_actions
  from public.leads where deleted_at is null
  group by org_id, status, lead_type;

create view public.v_overdue_follow_ups with (security_invoker = on) as
  select 'contact'::text as kind, c.id, c.org_id, c.full_name as label, c.next_follow_up_at as due_at, c.assigned_to
  from public.contacts c where c.deleted_at is null and c.next_follow_up_at < now() and not c.do_not_contact
  union all
  select 'lead', l.id, l.org_id, l.title, l.next_action_at, l.assigned_to
  from public.leads l where l.deleted_at is null and l.next_action_at < now()
    and l.status not in ('converted','unqualified','lost','do_not_contact')
  union all
  select 'task', t.id, t.org_id, t.title, t.due_at, t.assigned_to
  from public.tasks t where t.deleted_at is null and t.due_at < now() and t.status in ('open','in_progress');

create view public.v_upcoming_showings with (security_invoker = on) as
  select sh.id, sh.org_id, sh.scheduled_at, sh.duration_min, sh.status, sh.assigned_to,
         l.id as listing_id, l.title as listing_title, s.suite, c.full_name as contact_name, co.legal_name as company_name
  from public.listing_showings sh
  join public.listings l on l.id = sh.listing_id
  left join public.property_spaces s on s.id = sh.space_id
  left join public.contacts c on c.id = sh.contact_id
  left join public.companies co on co.id = sh.company_id
  where sh.status = 'scheduled' and sh.scheduled_at >= now();

grant select on public.contact_notes, public.contact_activities, public.property_documents, public.property_images,
  public.listing_documents, public.v_available_spaces, public.v_active_listings, public.v_expiring_listings,
  public.v_stale_inventory, public.v_lead_pipeline, public.v_overdue_follow_ups, public.v_upcoming_showings
  to authenticated;
revoke all on public.contact_notes, public.contact_activities, public.property_documents, public.property_images,
  public.listing_documents, public.v_available_spaces, public.v_active_listings, public.v_expiring_listings,
  public.v_stale_inventory, public.v_lead_pipeline, public.v_overdue_follow_ups, public.v_upcoming_showings
  from anon;

------------------------------------------------------------------------
-- RPCs (SECURITY INVOKER: the caller's RLS applies)
------------------------------------------------------------------------
-- Change the status of a lead, listing, space or property with a reason recorded in history.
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

-- Available spaces by radius, size, use and status, nearest first.
create or replace function public.search_available_spaces(
  p_org        uuid,
  p_lat        double precision default null,
  p_lng        double precision default null,
  p_radius_m   integer default null,
  p_min_sf     numeric default null,
  p_max_sf     numeric default null,
  p_use        text default null,
  p_statuses   public.space_status[] default array['available','coming_available']::public.space_status[],
  p_restaurant boolean default null,
  p_limit      integer default 50,
  p_offset     integer default 0)
returns table (
  space_id uuid, property_id uuid, property_name text, address text, suite text, available_sf numeric,
  min_divisible_sf numeric, availability_status public.space_status, available_on date,
  asking_rent numeric, rent_basis public.rent_basis, listing_id uuid, distance_m double precision, needs_verification boolean)
language sql stable security invoker set search_path = ''
as $$
  select v.space_id, v.property_id, v.property_name,
         concat_ws(', ', v.line1, v.city, v.state) as address,
         v.suite, v.available_sf, v.min_divisible_sf, v.availability_status, v.available_on,
         v.asking_rent, v.rent_basis, v.listing_id,
         case when p_lat is null then null
              else extensions.st_distance(v.location, extensions.st_setsrid(extensions.st_makepoint(p_lng, p_lat), 4326)::extensions.geography) end as distance_m,
         v.needs_verification
  from public.v_available_spaces v
  where v.org_id = p_org
    and v.availability_status = any (p_statuses)
    and (p_radius_m is null or p_lat is null
         or extensions.st_dwithin(v.location, extensions.st_setsrid(extensions.st_makepoint(p_lng, p_lat), 4326)::extensions.geography, p_radius_m))
    and (p_min_sf is null or coalesce(v.max_contiguous_sf, v.available_sf) >= p_min_sf)
    and (p_max_sf is null or coalesce(v.min_divisible_sf, v.available_sf) <= p_max_sf)
    and (p_use is null or p_use = any (v.permitted_uses) or v.permitted_uses is null)
    and (p_restaurant is null or v.restaurant_ready is not distinct from p_restaurant)
  order by distance_m nulls last, v.available_sf
  limit least(greatest(p_limit, 1), 200) offset greatest(p_offset, 0)
$$;
comment on function public.search_available_spaces is 'Capability: inventory.search_available_spaces. Unknown permitted_uses are included, not excluded.';

-- Contacts by name, email, phone, company or role; fuzzy on names.
create or replace function public.search_contacts(
  p_org   uuid,
  p_query text default null,
  p_role  text default null,
  p_limit integer default 50,
  p_offset integer default 0)
returns table (contact_id uuid, full_name text, job_title text, primary_email text, primary_phone text,
               companies text, roles text[], last_contacted_at timestamptz, next_follow_up_at timestamptz, score real)
language sql stable security invoker set search_path = ''
as $$
  select c.id, c.full_name, c.job_title,
         (select e.email::text from public.contact_emails e where e.contact_id = c.id order by e.is_primary desc, e.created_at limit 1),
         (select p.e164 from public.contact_phones p where p.contact_id = c.id order by p.is_primary desc, p.created_at limit 1),
         (select string_agg(co.legal_name, ', ') from public.company_contacts cc join public.companies co on co.id = cc.company_id
           where cc.contact_id = c.id and cc.valid_to is null),
         (select array_agg(r.role_code order by r.role_code) from public.contact_roles r where r.contact_id = c.id and r.valid_to is null),
         c.last_contacted_at, c.next_follow_up_at,
         case when p_query is null then 1::real
              else greatest(extensions.similarity(lower(c.full_name), lower(p_query)),
                            case when exists (select 1 from public.contact_emails e where e.contact_id = c.id and e.email::text ilike '%' || p_query || '%') then 0.9::real else 0::real end,
                            case when exists (select 1 from public.company_contacts cc join public.companies co on co.id = cc.company_id
                                              where cc.contact_id = c.id and co.legal_name ilike '%' || p_query || '%') then 0.7::real else 0::real end,
                            case when c.search_tsv @@ plainto_tsquery('simple', p_query) then 0.6::real else 0::real end)
         end as score
  from public.contacts c
  where c.org_id = p_org and c.deleted_at is null
    and (p_role is null or exists (select 1 from public.contact_roles r where r.contact_id = c.id and r.role_code = p_role and r.valid_to is null))
    and (p_query is null
         or lower(c.full_name) operator(extensions.%) lower(p_query)
         or c.full_name ilike '%' || p_query || '%'
         or c.search_tsv @@ plainto_tsquery('simple', p_query)
         or exists (select 1 from public.contact_emails e where e.contact_id = c.id and e.email::text ilike '%' || p_query || '%')
         or exists (select 1 from public.contact_phones p where p.contact_id = c.id and p.e164 like '%' || regexp_replace(p_query, '[^0-9]', '', 'g') || '%' and length(regexp_replace(p_query, '[^0-9]', '', 'g')) >= 4)
         or exists (select 1 from public.company_contacts cc join public.companies co on co.id = cc.company_id
                    where cc.contact_id = c.id and co.legal_name ilike '%' || p_query || '%'))
  order by score desc, c.last_name, c.first_name
  limit least(greatest(p_limit, 1), 200) offset greatest(p_offset, 0)
$$;
comment on function public.search_contacts is 'Capability: crm.search_contacts';

revoke all on function public.change_status(text, uuid, text, text) from public, anon;
revoke all on function public.search_available_spaces(uuid, double precision, double precision, integer, numeric, numeric, text, public.space_status[], boolean, integer, integer) from public, anon;
revoke all on function public.search_contacts(uuid, text, text, integer, integer) from public, anon;
grant execute on function public.change_status(text, uuid, text, text) to authenticated;
grant execute on function public.search_available_spaces(uuid, double precision, double precision, integer, numeric, numeric, text, public.space_status[], boolean, integer, integer) to authenticated;
grant execute on function public.search_contacts(uuid, text, text, integer, integer) to authenticated;

revoke execute on all functions in schema private from public, anon, authenticated;
grant execute on function private.user_org_ids()                          to authenticated;
grant execute on function private.is_member(uuid)                         to authenticated;
grant execute on function private.has_role(uuid, public.org_role[])       to authenticated;
grant execute on function private.is_admin(uuid)                          to authenticated;
grant execute on function private.can_write(uuid)                         to authenticated;
grant execute on function private.can_edit(uuid, uuid, uuid)              to authenticated;
grant execute on function private.can_soft_delete(uuid, uuid)             to authenticated;
grant execute on function private.can_see_deleted(uuid)                   to authenticated;
grant execute on function private.can_see_row(uuid, timestamptz, uuid)    to authenticated;
grant execute on function private.shares_org(uuid)                        to authenticated;
grant execute on function private.try_uuid(text)                          to authenticated;
