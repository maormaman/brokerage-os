-- 0006 Fix: allow the first owner of a brand-new organization.
-- Found by the Phase 0 tests: create_organization() was blocked by the
-- "only an owner can grant the owner role" guard because the org had no owner yet.
-- Rollback: re-apply tg_member_guard from 0002.

create or replace function private.tg_member_guard()
returns trigger
language plpgsql security definer set search_path = ''
as $$
declare
  v_uid uuid := (select auth.uid());
  v_org uuid := coalesce(new.org_id, old.org_id);
  v_owners int;
  v_bootstrap boolean := false;
begin
  -- Bootstrap: the very first member of an organization may be its owner.
  if tg_op = 'INSERT' then
    v_bootstrap := not exists (select 1 from public.organization_members where org_id = new.org_id);
  end if;

  -- Only an owner may grant or revoke the owner role.
  if v_uid is not null and not v_bootstrap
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
revoke execute on function private.tg_member_guard() from public, anon, authenticated;
