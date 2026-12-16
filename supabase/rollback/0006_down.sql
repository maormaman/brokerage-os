-- Rollback 0006: restore the member guard from 0002 (no owner bootstrap for empty orgs).
-- After this, public.create_organization fails for new orgs; roll back 0002 as well or re-apply 0006.
create or replace function private.tg_member_guard()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_org uuid := coalesce(new.org_id, old.org_id);
  v_owners int;
begin
  -- Only an owner may grant or revoke the owner role.
  if v_uid is not null
     and ((tg_op in ('INSERT','UPDATE') and new.role = 'owner')
          or (tg_op in ('UPDATE','DELETE') and old.role = 'owner'))
     and not private.has_role(v_org, array['owner']::public.org_role[]) then
    raise exception 'only an owner can grant or change the owner role' using errcode = '42501';
  end if;

  if tg_op = 'UPDATE' and new.org_id is distinct from old.org_id then
    raise exception 'org_id cannot be changed' using errcode = '42501';
  end if;

  -- An organization must keep at least one active owner.
  if tg_op in ('UPDATE','DELETE') and old.role = 'owner' and old.status = 'active' then
    select count(*) into v_owners
    from public.organization_members
    where org_id = old.org_id and role = 'owner' and status = 'active' and id <> old.id;
    if v_owners = 0 and (tg_op = 'DELETE' or new.role <> 'owner' or new.status <> 'active') then
      raise exception 'an organization must keep at least one active owner' using errcode = '23514';
    end if;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;
  return new;
end
$$;
