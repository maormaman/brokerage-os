-- 0019 Split the deal_stage_defaults write policy by command, so SELECT has one permissive policy
--      (performance advisor: multiple_permissive_policies). Behaviour is unchanged.
-- Rollback: supabase/rollback/0019_down.sql
drop policy deal_stage_defaults_write on public.deal_stage_defaults;
create policy deal_stage_defaults_insert on public.deal_stage_defaults for insert to authenticated
  with check ((select private.is_admin(org_id)));
create policy deal_stage_defaults_update on public.deal_stage_defaults for update to authenticated
  using ((select private.is_admin(org_id))) with check ((select private.is_admin(org_id)));
create policy deal_stage_defaults_delete on public.deal_stage_defaults for delete to authenticated
  using ((select private.is_admin(org_id)));
