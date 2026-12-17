-- Rollback 0019: back to one FOR ALL write policy on deal_stage_defaults.
drop policy if exists deal_stage_defaults_insert on public.deal_stage_defaults;
drop policy if exists deal_stage_defaults_update on public.deal_stage_defaults;
drop policy if exists deal_stage_defaults_delete on public.deal_stage_defaults;
create policy deal_stage_defaults_write on public.deal_stage_defaults for all to authenticated
  using ((select private.is_admin(org_id))) with check ((select private.is_admin(org_id)));
