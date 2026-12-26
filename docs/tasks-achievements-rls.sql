-- منجزات المدير: مهام source_ref تبدأ بـ ach- لا يقرأها إلا المكلف/المنشئ/المدير
drop policy if exists tasks_read on public.opd_tasks;
create policy tasks_read on public.opd_tasks for select using (
  opd_is_approved() and (
    (coalesce(source_ref,'') not like 'ach-%' and (
      assignee = auth.uid() or created_by = auth.uid() or handed_by = auth.uid() or owner = auth.uid()
      or opd_has_perm('tasks_manage'::text) or opd_task_watching_(id)))
    or (coalesce(source_ref,'') like 'ach-%' and (assignee = auth.uid() or created_by = auth.uid() or public.opd_kpi_is_admin()))
  )
);
