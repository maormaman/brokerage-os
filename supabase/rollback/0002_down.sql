-- Rollback 0002
drop trigger if exists on_auth_user_created on auth.users;
drop function if exists public.create_organization(text, text, text);
drop table if exists public.org_settings, public.profiles, public.organization_members, public.organizations cascade;
drop function if exists private.handle_new_user(), private.tg_outbound_mode_guard(), private.tg_touch_updated_at(),
  private.tg_member_guard(), private.tg_soft_delete_guard(), private.tg_org_immutable(), private.tg_stamp(),
  private.try_uuid(text), private.shares_org(uuid), private.can_see_deleted(uuid), private.can_soft_delete(uuid, uuid),
  private.can_edit(uuid, uuid, uuid), private.can_write(uuid), private.is_admin(uuid), private.has_role(uuid, public.org_role[]),
  private.is_member(uuid), private.user_org_ids();
drop type if exists public.outbound_mode, public.member_status, public.org_role;
