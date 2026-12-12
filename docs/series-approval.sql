-- اعتماد المهام الدورية قبل الاحتساب (12 ديسمبر 2026) — السياسة الإصدار 2، البند 7.1.
-- المسار: مسودة (تنشأ مهامها ولا تُحتسب) ← اطلاع الموظف («اطلعت» أو ملاحظة) ← تعديل إذا لزم ← اعتماد المدير.
-- الاحتساب يبدأ من تاريخ الاعتماد. أي تعديل جوهري من المشرف على جدول معتمد يرجعه مسودة ويعيد الاطلاع.
-- قابل لإعادة التشغيل.

alter table public.opd_task_series add column if not exists status text not null default 'draft';
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'opd_task_series_status_check') then
    alter table public.opd_task_series add constraint opd_task_series_status_check check (status in ('draft', 'approved'));
  end if;
end $$;
alter table public.opd_task_series add column if not exists ack_at timestamptz;
alter table public.opd_task_series add column if not exists ack_note text;
alter table public.opd_task_series add column if not exists approved_at timestamptz;
alter table public.opd_task_series add column if not exists approved_by uuid;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'opd_task_series_ack_note_len') then
    alter table public.opd_task_series add constraint opd_task_series_ack_note_len check (ack_note is null or char_length(ack_note) <= 500);
  end if;
end $$;

-- الموظف يشوف جداوله الدورية (للاطلاع)
drop policy if exists series_read on public.opd_task_series;
create policy series_read on public.opd_task_series for select to authenticated
  using (public.opd_kpi_is_admin() or created_by = auth.uid() or assignee = auth.uid());

create or replace function public.opd_task_series_check() returns trigger
language plpgsql security definer set search_path = public as $fn$
declare
  v_sys boolean := coalesce(current_setting('opd.series_sys', true), '') = '1';   -- من دوال الاطلاع والاعتماد
  v_admin boolean := public.opd_kpi_is_admin();
  v_user boolean := auth.uid() is not null and not v_admin and not v_sys;
begin
  if not exists (select 1 from public.opd_appt_members m where m.user_id = new.assignee and m.status = 'approved') then
    raise exception 'المهمة الدورية تُسند لموظف واحد بالاسم بحساب معتمد في المنصة';
  end if;
  if tg_op = 'INSERT' then
    if v_user then new.counts_in_eval := true; end if;
    if not v_admin then new.status := 'draft'; new.approved_at := null; new.approved_by := null; end if;
    if not v_sys then new.ack_at := null; new.ack_note := null; end if;
  else
    if v_user then
      if new.counts_in_eval is distinct from old.counts_in_eval then raise exception 'استثناء المهمة من الاحتساب للمدير فقط'; end if;
      if new.status is distinct from old.status or new.approved_at is distinct from old.approved_at or new.approved_by is distinct from old.approved_by
         or new.ack_at is distinct from old.ack_at or new.ack_note is distinct from old.ack_note then
        raise exception 'الاعتماد للمدير، وتأكيد الاطلاع للموظف نفسه';
      end if;
    end if;
    -- تعديل جوهري يرجع الجدول مسودة ويعيد الاطلاع (إلا تعديل المدير لا يلغي اعتماده)
    if not v_sys and (new.title, coalesce(new.details, ''), new.assignee, new.recurrence, new.weekdays, coalesce(new.month_day, 0), coalesce(new.due_time, '00:00'),
        new.due_day_offset, new.starts_on, coalesce(new.ends_on, '2999-01-01'), new.priority)
       is distinct from (old.title, coalesce(old.details, ''), old.assignee, old.recurrence, old.weekdays, coalesce(old.month_day, 0), coalesce(old.due_time, '00:00'),
        old.due_day_offset, old.starts_on, coalesce(old.ends_on, '2999-01-01'), old.priority) then
      new.ack_at := null; new.ack_note := null;
      if not v_admin then new.status := 'draft'; new.approved_at := null; new.approved_by := null; end if;
    end if;
  end if;
  new.updated_at := now();
  return new;
end $fn$;

-- الموظف: «اطلعت» مع ملاحظة اختيارية
create or replace function public.opd_task_series_ack(p_id uuid, p_note text) returns void
language plpgsql security definer set search_path = public as $fn$
begin
  if not exists (select 1 from public.opd_task_series where id = p_id and assignee = auth.uid()) then raise exception 'Not authorized'; end if;
  perform set_config('opd.series_sys', '1', true);
  update public.opd_task_series set ack_at = now(), ack_note = nullif(btrim(coalesce(p_note, '')), '') where id = p_id;
  perform set_config('opd.series_sys', '', true);
end $fn$;

-- المدير: اعتماد (يبدأ الاحتساب من الآن) أو إرجاع للمسودة
create or replace function public.opd_task_series_approve(p_id uuid, p_approve boolean) returns void
language plpgsql security definer set search_path = public as $fn$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  perform set_config('opd.series_sys', '1', true);
  update public.opd_task_series
     set status = case when p_approve then 'approved' else 'draft' end,
         approved_at = case when p_approve then now() end,
         approved_by = case when p_approve then auth.uid() end
   where id = p_id;
  perform set_config('opd.series_sys', '', true);
end $fn$;
revoke all on function public.opd_task_series_ack(uuid, text), public.opd_task_series_approve(uuid, boolean) from public, anon;
grant execute on function public.opd_task_series_ack(uuid, text), public.opd_task_series_approve(uuid, boolean) to authenticated;

-- التوليد: المهمة تُحتسب فقط إذا الجدول معتمد (والعلامة لم يزلها المدير)
create or replace function public.opd_task_series_run() returns jsonb
language plpgsql security definer set search_path = public as $fn$
declare
  v_today date := (now() at time zone 'Asia/Riyadh')::date;
  v_dow smallint := extract(dow from v_today)::smallint;
  s public.opd_task_series;
  n_new int := 0; n_skip int := 0; v_on_leave boolean; v_rows int;
begin
  perform set_config('opd.series_sys', '1', true);   -- إنشاء المهام باسم النظام حتى لو شغّلها مستخدم «تشغيل الآن»
  begin
    for s in select * from public.opd_task_series
             where active and starts_on <= v_today and (ends_on is null or ends_on >= v_today) loop
      if s.recurrence = 'monthly' then
        if extract(day from v_today)::int <> s.month_day then continue; end if;
      elsif not (v_dow = any(s.weekdays)) then
        continue;
      end if;
      if exists (select 1 from public.opd_tasks where series_id = s.id and due = v_today + s.due_day_offset)
         or exists (select 1 from public.opd_task_series_skips where series_id = s.id and day = v_today) then
        continue;
      end if;
      select exists (select 1 from public.opd_team t join public.opd_team_leaves l on l.staff_id = t.id
                     where t.user_id = s.assignee and l.status = 'approved'
                       and l.start_date <= v_today and l.end_date >= v_today) into v_on_leave;
      if v_on_leave then
        insert into public.opd_task_series_skips(series_id, day, reason) values (s.id, v_today, 'إجازة معتمدة') on conflict do nothing;
        n_skip := n_skip + 1;
        continue;
      end if;
      insert into public.opd_tasks (title, details, priority, assignee, created_by, due, due_time, source, recurrence, counts_in_eval, series_id)
      values (s.title, s.details, s.priority, s.assignee, s.created_by, v_today + s.due_day_offset, s.due_time, 'other', s.recurrence,
              s.counts_in_eval and s.status = 'approved', s.id)
      on conflict do nothing;
      get diagnostics v_rows = row_count;
      n_new := n_new + v_rows;
    end loop;
    update public.opd_task_series_runs set last_run = now(), last_created = n_new, last_skipped = n_skip, last_error = null where id = 1;
  exception when others then
    update public.opd_task_series_runs set last_run = now(), last_error = left(sqlerrm, 500) where id = 1;
  end;
  perform set_config('opd.series_sys', '', true);
  return jsonb_build_object('created', n_new, 'skipped', n_skip);
end $fn$;
revoke all on function public.opd_task_series_run() from public, anon, authenticated;

-- تريغر المهام: إنشاء النظام للمهام الدورية يُعامل كنظام (بدون قيود المستخدم)
create or replace function public.opd_tasks_guard() returns trigger
language plpgsql security definer set search_path = public as $fn$
declare
  u uuid := case when coalesce(current_setting('opd.series_sys', true), '') = '1' then null else auth.uid() end;
  v_admin boolean := u is not null and public.opd_kpi_is_admin();
begin
  if tg_op = 'UPDATE' then
    if new.created_by is distinct from old.created_by then raise exception 'لا يمكن تغيير منشئ المهمة'; end if;
    if new.assignee is distinct from old.assignee and u is not null then
      if not public.opd_has_perm('tasks_manage') and old.created_by <> u then
        raise exception 'إعادة التكليف للمشرف أو منشئ المهمة';
      end if;
      if not public.opd_task_can_assign(new.assignee) then raise exception 'تقدر تسند لنفسك أو لفريقك المعتمد فقط'; end if;
    end if;
    if new.series_id is distinct from old.series_id and u is not null and not v_admin then
      raise exception 'لا يمكن تغيير ربط المهمة بجدولها الدوري';
    end if;
  end if;
  if u is not null and not v_admin then
    if tg_op = 'INSERT' then
      if new.series_id is not null then raise exception 'مهام الجداول الدورية ينشئها النظام'; end if;
      new.counts_in_eval := new.due is not null and public.opd_task_is_lead(new.assignee);
    else
      if new.counts_in_eval is distinct from old.counts_in_eval then raise exception 'علامة «تُحتسب في التقييم» للمدير فقط'; end if;
      if not old.counts_in_eval and new.due is not null and new.created_by = u and new.series_id is null and public.opd_task_is_lead(new.assignee) then
        new.counts_in_eval := true;
      end if;
    end if;
  end if;
  new.updated_at := now();
  if new.status = 'done' and (tg_op = 'INSERT' or old.status is distinct from 'done') then
    new.done_at := now();
    new.completed_by := auth.uid();
  end if;
  if new.status <> 'done' then new.done_at := null; new.completed_by := null; end if;
  if tg_op = 'UPDATE' and new.status = 'done' and old.status = 'done' then new.completed_by := old.completed_by; end if;
  return new;
end $fn$;
