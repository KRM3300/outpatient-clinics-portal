-- [2026-12-25] طلبات التعديل لمواعيد مقدّمة: مهمة تنبيه لمدير العيادات ولمشرف الفترة، وتنقفل لما ينقفل الطلب.
-- تستدعيها دالة shiftwatch كل 15 دقيقة. العيادة وآخر يوم فقط، بدون أي بيانات مريض.
create or replace function public.opd_adv_sync(p_rows jsonb, p_es jsonb default '[]'::jsonb)
returns jsonb language plpgsql security definer set search_path to '' as $$
declare mgr uuid; n_new int; n_done int;
begin
  if coalesce(auth.role(), '') <> 'service_role' then raise exception 'Not authorized'; end if;
  select creator into mgr from public.opd_ovd_task_settings where id = 1;
  if mgr is null then return jsonb_build_object('skipped', true); end if;

  with e as (
    select x->>'ref' ref, coalesce(nullif(x->>'clinic', ''), 'عيادة') clinic, x->>'due' due
    from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) x where coalesce(x->>'ref', '') <> ''
  ), who as (
    select e.*, 'adv:M:' k, mgr uid from e
    union all
    select e.*, 'adv:S:', p.supervisor from e
    join public.opd_shift_plan_(p_es) p on p.source || '|' || p.ref = 'es|' || e.ref
    where p.supervisor is not null and p.supervisor <> mgr
  )
  insert into public.opd_tasks (title, details, priority, status, assignee, created_by, source, source_ref)
  select left('طلب تعديل لموعد مقدّم – ' || clinic, 200),
         'مريض قدّمنا موعده ورفع طلب تعديل. آخر يوم ' || coalesce(due, '—') || '. الطلب أول قائمة «تعديل الموعد» في الخدمات الإلكترونية. '
           || case when k = 'adv:M:' then 'المعالجة عليك.' else 'للعلم والمتابعة، والمعالجة من مدير العيادات.' end
           || ' المهمة تنقفل لما ينقفل الطلب.',
         'high', 'new', uid, mgr, 'other', left(k || ref, 120)
  from who
  where not exists (select 1 from public.opd_tasks t where t.source_ref = left(k || ref, 120));
  get diagnostics n_new = row_count;

  update public.opd_tasks t set status = 'done'
  where t.source = 'other' and t.source_ref like 'adv:_:%' and t.status <> 'done'
    and not exists (select 1 from jsonb_array_elements(coalesce(p_rows, '[]'::jsonb)) x
                    where t.source_ref in (left('adv:M:' || (x->>'ref'), 120), left('adv:S:' || (x->>'ref'), 120)));
  get diagnostics n_done = row_count;
  return jsonb_build_object('new', n_new, 'closed', n_done);
end $$;
revoke all on function public.opd_adv_sync(jsonb, jsonb) from public, anon, authenticated;
grant execute on function public.opd_adv_sync(jsonb, jsonb) to service_role;

-- سجل التدقيق يقبل «overdue_back» (إرجاع الموعد السابق بطلب المريض)
do $$
declare d text := pg_get_functiondef('public.opd_overdue_audit(text,jsonb)'::regprocedure);
begin
  if position('overdue_back' in d) = 0 then
    execute replace(d, '''overdue_done'', ''overdue_fail'')', '''overdue_done'', ''overdue_fail'', ''overdue_back'')');
  end if;
end $$;
