-- تفويض المشرفين بالمهام (12 ديسمبر 2026) — السياسة الإصدار 2، البند 7.1 و7.3 بتحديث 12-12-2026.
-- يعتمد المدير لكل مشرف فريقه (هيكلة). المشرف المفوَّض يسند مهام ومهام دورية لفريقه فقط، ويتابعها.
-- كل مهمة يسندها المدير أو المشرف المفوَّض لغيره بموعد استحقاق تُحتسب في التقييم افتراضياً، والمدير وحده يستثني.
-- قابل لإعادة التشغيل. ما يتغيّر: سياسات opd_tasks (إضافة شرط الفريق)، opd_tasks_guard، سياسات opd_task_series.

create table if not exists public.opd_task_delegates (
  lead_user uuid not null,          -- المشرف المفوَّض
  member_user uuid not null,        -- موظف من فريقه
  approved_by uuid not null,
  created_at timestamptz not null default now(),
  primary key (lead_user, member_user),
  check (lead_user <> member_user)
);
alter table public.opd_task_delegates enable row level security;
revoke all on public.opd_task_delegates from public, anon, authenticated;
grant select, insert, delete on public.opd_task_delegates to authenticated;
drop policy if exists delegates_admin on public.opd_task_delegates;
create policy delegates_admin on public.opd_task_delegates for all to authenticated
  using (public.opd_kpi_is_admin()) with check (public.opd_kpi_is_admin() and approved_by = auth.uid());
drop policy if exists delegates_read_own on public.opd_task_delegates;
create policy delegates_read_own on public.opd_task_delegates for select to authenticated
  using (lead_user = auth.uid() or member_user = auth.uid());

-- هل المستخدم الحالي يقدر يسند لهذا الموظف؟ (نفسه، أو المدير/صاحب tasks_manage، أو مشرفه المفوَّض)
create or replace function public.opd_task_can_assign(p_member uuid) returns boolean
language sql stable security definer set search_path = public as $fn$
  select p_member = auth.uid()
      or public.opd_has_perm('tasks_manage')
      or exists (select 1 from public.opd_task_delegates d
                 join public.opd_appt_members m on m.user_id = d.member_user and m.status = 'approved'
                 where d.lead_user = auth.uid() and d.member_user = p_member);
$fn$;
-- هل المستخدم الحالي مدير أو مشرف مفوَّض على هذا الموظف؟ (لاحتساب المهمة في التقييم)
create or replace function public.opd_task_is_lead(p_member uuid) returns boolean
language sql stable security definer set search_path = public as $fn$
  select p_member is distinct from auth.uid() and (
         public.opd_kpi_is_admin() or public.opd_has_perm('tasks_manage')
      or exists (select 1 from public.opd_task_delegates d where d.lead_user = auth.uid() and d.member_user = p_member));
$fn$;
-- فريقي: قائمة من أقدر أسند لهم (للشاشة)
create or replace function public.opd_task_my_team() returns table(user_id uuid, full_name text)
language sql stable security definer set search_path = public as $fn$
  select m.user_id, m.full_name from public.opd_task_delegates d
  join public.opd_appt_members m on m.user_id = d.member_user and m.status = 'approved'
  where d.lead_user = auth.uid() order by m.full_name;
$fn$;
revoke all on function public.opd_task_can_assign(uuid), public.opd_task_is_lead(uuid), public.opd_task_my_team() from public, anon;
grant execute on function public.opd_task_can_assign(uuid), public.opd_task_is_lead(uuid), public.opd_task_my_team() to authenticated;

-- سياسات المهام: الإسناد لنفسه أو لفريقه المفوَّض أو بصلاحية tasks_manage
drop policy if exists tasks_insert on public.opd_tasks;
create policy tasks_insert on public.opd_tasks for insert to authenticated
  with check (public.opd_is_approved() and created_by = auth.uid() and public.opd_task_can_assign(assignee));

-- التريغر: نفس السابق + الإسناد/إعادة الإسناد للفريق فقط + الاحتساب الافتراضي للمهام المسندة بموعد
create or replace function public.opd_tasks_guard() returns trigger
language plpgsql security definer set search_path = public as $fn$
declare v_admin boolean := public.opd_kpi_is_admin(); u uuid := auth.uid();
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
      -- البند 7.3: المهمة اللي يسندها المشرف المفوَّض لغيره بموعد تُحتسب، والمهمة الشخصية لا
      new.counts_in_eval := new.due is not null and public.opd_task_is_lead(new.assignee);
    else
      if new.counts_in_eval is distinct from old.counts_in_eval then raise exception 'علامة «تُحتسب في التقييم» للمدير فقط'; end if;
      -- إضافة موعد لاحقاً، أو إسنادها لعضو في الفريق، يجعلها مُحتسبة (لا يُزال الاحتساب إلا بالمدير)
      if not old.counts_in_eval and new.due is not null and new.created_by = u and public.opd_task_is_lead(new.assignee) then
        new.counts_in_eval := true;
      end if;
    end if;
  end if;
  new.updated_at := now();
  if new.status = 'done' and (tg_op = 'INSERT' or old.status is distinct from 'done') then
    new.done_at := now();
    new.completed_by := u;
  end if;
  if new.status <> 'done' then new.done_at := null; new.completed_by := null; end if;
  if tg_op = 'UPDATE' and new.status = 'done' and old.status = 'done' then new.completed_by := old.completed_by; end if;
  return new;
end $fn$;

-- الجداول الدورية: المدير، أو المشرف المفوَّض لفريقه فقط (والاحتساب لا يزيله إلا المدير)
drop policy if exists series_admin on public.opd_task_series;
drop policy if exists series_read on public.opd_task_series;
drop policy if exists series_write on public.opd_task_series;
create policy series_read on public.opd_task_series for select to authenticated
  using (public.opd_kpi_is_admin() or created_by = auth.uid());
create policy series_write on public.opd_task_series for all to authenticated
  using (public.opd_kpi_is_admin() or created_by = auth.uid())
  with check (public.opd_kpi_is_admin()
              or (created_by = auth.uid() and exists (select 1 from public.opd_task_delegates d where d.lead_user = auth.uid() and d.member_user = assignee)));
drop policy if exists series_skips_admin on public.opd_task_series_skips;
create policy series_skips_admin on public.opd_task_series_skips for select to authenticated
  using (public.opd_kpi_is_admin() or exists (select 1 from public.opd_task_series s where s.id = series_id and s.created_by = auth.uid()));

create or replace function public.opd_task_series_check() returns trigger
language plpgsql security definer set search_path = public as $fn$
begin
  if not exists (select 1 from public.opd_appt_members m where m.user_id = new.assignee and m.status = 'approved') then
    raise exception 'المهمة الدورية تُسند لموظف واحد بالاسم بحساب معتمد في المنصة';
  end if;
  if auth.uid() is not null and not public.opd_kpi_is_admin() then
    if tg_op = 'INSERT' then new.counts_in_eval := true;
    elsif new.counts_in_eval is distinct from old.counts_in_eval then raise exception 'استثناء المهمة من الاحتساب للمدير فقط';
    end if;
  end if;
  new.updated_at := now();
  return new;
end $fn$;

-- تشغيل يدوي: المدير أو المشرف المفوَّض (نفس دالة التوليد لكل الجداول)
create or replace function public.opd_task_series_run_now() returns jsonb
language plpgsql security definer set search_path = public as $fn$
begin
  if not (public.opd_kpi_is_admin() or exists (select 1 from public.opd_task_delegates where lead_user = auth.uid())) then
    raise exception 'Not authorized';
  end if;
  return public.opd_task_series_run();
end $fn$;
