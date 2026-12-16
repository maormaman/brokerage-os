-- Rollback 0004 (drops shared records; only safe while data is synthetic)
drop table if exists public.tasks, public.notes, public.activities, public.documents, public.addresses cascade;
drop function if exists private.tg_task_completion();
drop function if exists private.tg_assignee_is_member();
drop type if exists public.verification_status, public.doc_sensitivity, public.note_visibility, public.task_priority, public.task_status, public.activity_type;
