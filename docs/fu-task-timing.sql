-- [2026-12-27] قرار خالد: مهمة «مواعيد لم تُحجز» ما تنفتح قبل يوم ظهور الحالة للفرز (show_on)،
-- والفحص الدوري (opd_shift_run كل 15 دقيقة) ينشئها في يومها. والمهمة ما تنحط «منجزة» يدوياً: تنتهي من الحالة نفسها.

-- 1) ما تنشأ المهمة للحالة المنتظرة
create or replace function public.opd_fu_task_after() returns trigger language plpgsql security definer set search_path to 'public' as $function$
declare adm uuid := '32b73b9b-ec97-42d2-be51-7d37c865dccc'; tid uuid; tst text; nm text; onm text; hrs numeric; ref text := 'fu-' || new.id;
begin
  if new.sample then return null; end if;
  perform set_config('opd.series_sys', '1', true);
  select id, status into tid, tst from public.opd_tasks where source = 'followup' and source_ref = ref limit 1;
  if new.state in ('done','closed','book') then
    if tid is not null and tst <> 'done' then
      update public.opd_tasks set status = 'done' where id = tid;
      insert into public.opd_task_comments (task_id, author, body) values (tid, adm,
        case when new.state = 'book' then 'اعتُمدت وتحولت للخدمات الإلكترونية لحجز موعد جديد.' else 'انقفلت الحالة في «مواعيد لم تُحجز».' end);
    end if;
  elsif new.assignee is not null then
    if tid is null then
      -- [2026-12-27] الحالة اللي ما جا يومها ما تنفتح لها مهمة الحين (opd_fu_task_open_due ينشئها في يومها)
      if coalesce(new.show_on, (now() at time zone 'Asia/Riyadh')::date) <= (now() at time zone 'Asia/Riyadh')::date then
        insert into public.opd_tasks (title, details, priority, status, assignee, created_by, due, source, source_ref)
        values (left('مواعيد لم تُحجز – ' || public.opd_fu_kind_label(new.kind) || ' – ' || coalesce(new.clinic,'') || ' – طلب ' || new.id, 200),
                public.opd_fu_task_details_(new), 'normal', 'new', new.assignee, adm, null, 'followup', ref);
      end if;
    elsif tg_op = 'UPDATE' and (new.assignee is distinct from old.assignee or (tst = 'done' and old.state = 'book')) then
      select full_name into nm from public.opd_appt_members where user_id = new.assignee;
      select full_name into onm from public.opd_appt_members where user_id = old.assignee;
      update public.opd_tasks set assignee = new.assignee, status = case when status = 'done' then 'new' else status end, details = public.opd_fu_task_details_(new) where id = tid;
      if new.assignee is distinct from old.assignee and new.esc_level > coalesce(old.esc_level, 0) then
        select step_hours into hrs from public.opd_fu_settings where id = 1;
        insert into public.opd_task_comments (task_id, author, body) values (tid, adm,
          'تصعّدت من ' || coalesce(onm, '—') || ' إلى ' || coalesce(nm, 'موظف آخر') || ': مضى ' || coalesce(hrs, 24) || ' ساعة عمل بدون اعتماد.');
        if old.assignee is not null then
          insert into public.opd_task_watchers (task_id, user_id, added_by) values (tid, old.assignee, adm) on conflict do nothing;
        end if;
      else
        insert into public.opd_task_comments (task_id, author, body) values (tid, adm,
          case when new.assignee is distinct from old.assignee then 'أُسندت' || coalesce(' من ' || onm, '') || ' إلى ' || coalesce(nm, 'موظف آخر') || '.' else 'رجعت للاعتماد.' end);
      end if;
    end if;
  end if;
  perform set_config('opd.series_sys', '', true);
  return null;
end $function$;

-- 2) إنشاء مهام الحالات اللي جا يومها (يُستدعى من الفحص الدوري)
create or replace function public.opd_fu_task_open_due() returns int language plpgsql security definer set search_path to 'public' as $function$
declare adm uuid := '32b73b9b-ec97-42d2-be51-7d37c865dccc'; c record; n int := 0; t date := (now() at time zone 'Asia/Riyadh')::date;
begin
  perform set_config('opd.series_sys', '1', true);
  for c in select * from public.opd_fu_cases x
           where not x.sample and x.state in ('triage','decide') and x.assignee is not null and coalesce(x.show_on, t) <= t
             and not exists (select 1 from public.opd_tasks k where k.source = 'followup' and k.source_ref = 'fu-' || x.id) loop
    insert into public.opd_tasks (title, details, priority, status, assignee, created_by, due, source, source_ref)
    values (left('مواعيد لم تُحجز – ' || public.opd_fu_kind_label(c.kind) || ' – ' || coalesce(c.clinic,'') || ' – طلب ' || c.id, 200),
            public.opd_fu_task_details_(c), 'normal', 'new', c.assignee, adm, null, 'followup', 'fu-' || c.id);
    n := n + 1;
  end loop;
  perform set_config('opd.series_sys', '', true);
  return n;
end $function$;
revoke all on function public.opd_fu_task_open_due() from public, anon, authenticated;

-- 3) مهمة «مواعيد لم تُحجز» ما تنحط «منجزة» يدوياً (النظام فقط عبر opd.series_sys)
create or replace function public.opd_tasks_fu_done_guard() returns trigger language plpgsql security definer set search_path to '' as $function$
begin
  if new.source = 'followup' and new.status = 'done' and old.status is distinct from 'done'
     and coalesce(current_setting('opd.series_sys', true), '') <> '1' then
    raise exception 'أنهِ الحالة من صفحة «مواعيد لم تُحجز»، والمهمة تنقفل تلقائياً';
  end if;
  return new;
end $function$;
create trigger opd_tasks_fu_done_guard before update of status on public.opd_tasks for each row execute function public.opd_tasks_fu_done_guard();

-- 4) المهام المفتوحة لحالات ما جا يومها: تنقفل الحين بمرجع مؤجَّل، وتنفتح مهمة جديدة يوم ظهورها
do $$ declare r record; begin
  perform set_config('opd.series_sys', '1', true);
  for r in select k.id, x.id cid, x.show_on from public.opd_tasks k join public.opd_fu_cases x on k.source_ref = 'fu-' || x.id
           where k.source = 'followup' and k.status <> 'done' and x.show_on > (now() at time zone 'Asia/Riyadh')::date loop
    update public.opd_tasks set status = 'done', source_ref = 'fu-' || r.cid || '-wait', counts_in_eval = false where id = r.id;
    insert into public.opd_task_comments (task_id, author, body) values (r.id, '32b73b9b-ec97-42d2-be51-7d37c865dccc',
      'انقفلت مؤقتاً: الحالة تطلع للفرز يوم ' || to_char(r.show_on, 'YYYY-MM-DD') || '، وتنفتح لها مهمة جديدة في يومها.');
  end loop;
  perform set_config('opd.series_sys', '', true);
end $$;

-- 5) الفحص الدوري يستدعي إنشاء مهام اليوم
do $$ declare d text;
begin
  d := pg_get_functiondef('public.opd_shift_run'::regproc);
  if position('opd_fu_task_open_due' in d) = 0 then
    d := replace(d, '-- [2026-12-27] رجوع المهمة للمشرف وتصعيدها',
      '-- [2026-12-27] رجوع المهمة للمشرف وتصعيدها' || chr(10) ||
      '  begin perform public.opd_fu_task_open_due(); exception when others then raise warning ''fu_task_open_due: %'', sqlerrm; end; -- [2026-12-27] مهام «مواعيد لم تُحجز» في يوم ظهورها');
    if position('opd_fu_task_open_due' in d) = 0 then raise exception 'anchor not found'; end if;
    execute d;
  end if;
end $$;
