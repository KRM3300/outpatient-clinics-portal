-- مواعيد لم تُحجز، المرحلة 2 (20 ديسمبر 2026): مناصب يعيّنها المدير، تنبيه داخل المنصة، واستقبال من المراجعين بمفتاح يفتحه المدير.
-- المناصب: decider = المشرف الفني بالعيادات، cl_supervisor = مشرف/ة كير لينك، manager = نائب مدير العيادات.
-- التنبيه الأول لكل طلب جديد: المشرف الفني ومشرف/ة كير لينك معاً، والمشرف الفني يقدر يقرر مباشرة بدون انتظار الفرز.
-- الفرز والحجز: من عنده صلاحية «الخدمات الإلكترونية» أو مشرف/ة كير لينك. لا توجد صلاحيات fu_* في قائمة الصلاحيات؛ المنصب يكفي.
create table public.opd_fu_posts (
  role text not null references public.opd_fu_contacts(role),
  user_id uuid not null references auth.users(id),
  active boolean not null default true,
  updated_by uuid default auth.uid(), updated_at timestamptz not null default now(),
  primary key (role, user_id)
);
alter table public.opd_fu_posts enable row level security;
revoke all on public.opd_fu_posts from anon, authenticated;
alter table public.opd_fu_settings add column intake boolean not null default false;
alter table public.opd_fu_cases add column notified_at timestamptz;
create index on public.opd_fu_cases (nid, created_at);

create function public.opd_fu_is(r text) returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.opd_fu_posts p join public.opd_appt_members m on m.user_id = p.user_id and m.status = 'approved'
                 where p.role = r and p.user_id = auth.uid() and p.active)
$$;
create or replace function public.opd_fu_ok(p text) returns boolean language sql stable security definer set search_path = public as $$
  select public.opd_kpi_is_admin() or ((select live from public.opd_fu_settings where id = 1) and case p
    when 'fu_decide' then public.opd_fu_is('decider')
    when 'fu_triage' then public.opd_has_perm('eservices') or public.opd_fu_is('cl_supervisor') or public.opd_fu_is('decider')
    when 'fu_follow' then public.opd_fu_is('cl_supervisor') or public.opd_fu_is('manager')
    else public.opd_has_perm('eservices') or public.opd_fu_is('cl_supervisor') end)
$$;
create function public.opd_fu_hours_of(c public.opd_fu_cases) returns numeric language sql stable security definer set search_path = public as $$
  select public.opd_fu_hours(greatest(c.created_at, c.show_on::timestamp at time zone 'Asia/Riyadh'), coalesce(c.closed_at, now()))
$$;
create function public.opd_fu_names(r text) returns jsonb language sql stable security definer set search_path = public as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', p.user_id, 'name', m.full_name) order by m.full_name), '[]'::jsonb)
  from public.opd_fu_posts p join public.opd_appt_members m on m.user_id = p.user_id and m.status = 'approved' where p.role = r and p.active
$$;

create or replace function public.opd_fu_list() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.opd_fu_settings; t date := (now() at time zone 'Asia/Riyadh')::date;
begin
  if not public.opd_fu_any() then raise exception 'Not authorized'; end if;
  select * into s from public.opd_fu_settings where id = 1;
  return jsonb_build_object(
    'me', jsonb_build_object('admin', public.opd_kpi_is_admin(), 'triage', public.opd_fu_ok('fu_triage'), 'decide', public.opd_fu_can_decide(), 'book', public.opd_fu_ok('fu_book'),
      'post', case when public.opd_fu_is('decider') then 'decider' when public.opd_fu_is('cl_supervisor') then 'cl_supervisor' when public.opd_fu_is('manager') then 'manager' end),
    'settings', to_jsonb(s), 'decider_on_leave', public.opd_fu_away(),
    'contacts', (select jsonb_agg(jsonb_build_object('role', c.role, 'users', public.opd_fu_names(c.role), 'leave_from', c.leave_from, 'leave_to', c.leave_to)) from public.opd_fu_contacts c),
    'cases', (select coalesce(jsonb_agg(to_jsonb(c) - 'claimed_by' - 'created_by' || jsonb_build_object(
        'waiting', c.show_on > t, 'claimer', m.full_name, 'mine', coalesce(c.claimed_by = auth.uid(), false),
        'hours', round(h.v), 'level', case when c.state in ('done','closed') or c.show_on > t then 0 else least(3, floor(h.v / s.step_hours)) end,
        'events', (select coalesce(jsonb_agg(jsonb_build_object('at', e.at, 'action', e.action, 'note', e.note, 'by', em.full_name) order by e.id), '[]'::jsonb)
                   from public.opd_fu_events e left join public.opd_appt_members em on em.user_id = e.actor where e.case_id = c.id)
      ) order by h.v desc, c.id), '[]'::jsonb)
      from public.opd_fu_cases c left join public.opd_appt_members m on m.user_id = c.claimed_by
      cross join lateral (select public.opd_fu_hours_of(c) v) h
      where (c.state not in ('done','closed') or c.closed_at > now() - interval '90 days') and (not c.sample or not s.live)));
end $$;

-- التنبيه داخل المنصة: عدد ما ينتظر صاحب الحساب (مراحله + ما تصعّد له). بدون أي بيانات مرضى.
create function public.opd_fu_alerts() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.opd_fu_settings; t date := (now() at time zone 'Asia/Riyadh')::date; tr boolean; de boolean; bo boolean; lv int; r jsonb;
begin
  if not public.opd_fu_any() then return jsonb_build_object('access', false, 'n', 0); end if;
  select * into s from public.opd_fu_settings where id = 1;
  tr := s.live and (public.opd_fu_is('cl_supervisor') or (public.opd_fu_is('decider') and not public.opd_fu_away())); de := s.live and public.opd_fu_can_decide(); bo := s.live and public.opd_fu_ok('fu_book');
  if public.opd_kpi_is_admin() then de := public.opd_fu_is('decider'); bo := public.opd_fu_is('cl_supervisor'); end if;
  lv := least(case when public.opd_fu_is('cl_supervisor') then 1 else 9 end, case when public.opd_fu_is('manager') then 2 else 9 end, case when public.opd_kpi_is_admin() then 3 else 9 end);
  select jsonb_build_object('access', true, 'n', count(*) filter (where a or b or d or e), 'triage', count(*) filter (where a), 'decide', count(*) filter (where b), 'book', count(*) filter (where d), 'late', count(*) filter (where e), 'last', max(x.id))
  into r from (select c.id, tr and c.state = 'triage' a, de and c.state = 'decide' b, bo and c.state = 'book' d, floor(public.opd_fu_hours_of(c) / s.step_hours) >= lv e
    from public.opd_fu_cases c where c.state not in ('done','closed') and c.show_on <= t and not c.sample) x;
  return r;
end $$;

-- استقبال المراجعين (صفحة الخدمات الإلكترونية والمساعد) بدون حساب: يعمل فقط إذا فتحه المدير
create function public.opd_fu_open() returns boolean language sql stable security definer set search_path = public as $$
  select live and intake from public.opd_fu_settings where id = 1
$$;
create function public.opd_fu_submit(p jsonb) returns jsonb language plpgsql security definer set search_path = public as $$
declare v bigint; s public.opd_fu_settings; t date := (now() at time zone 'Asia/Riyadh')::date; vd date; mo int; k text := p->>'kind'; sh date := t;
  nm text := btrim(regexp_replace(coalesce(p->>'patient_name',''), '\s+', ' ', 'g')); idn text := p->>'nid'; mb text := p->>'mobile'; cl text := btrim(coalesce(p->>'clinic','')); tc text := nullif(btrim(coalesce(p->>'to_clinic','')),'');
begin
  select * into s from public.opd_fu_settings where id = 1;
  if not (s.live and s.intake) then raise exception 'الخدمة غير متاحة حالياً'; end if;
  if k is null or k not in ('referral','followup','later') then raise exception 'اختر نوع الطلب'; end if;
  if nm !~ '^\S+ \S+ \S+' or nm ~ '[0-9<>]' or char_length(nm) > 120 then raise exception 'اكتب الاسم ثلاثياً على الأقل'; end if;
  if coalesce(idn,'') !~ '^[12][0-9]{9}$' then raise exception 'رقم الهوية غير صحيح'; end if;
  if coalesce(mb,'') !~ '^05[0-9]{8}$' then raise exception 'رقم الجوال غير صحيح'; end if;
  if char_length(cl) not between 2 and 80 then raise exception 'اختر العيادة'; end if;
  if char_length(coalesce(p->>'doctor','')) > 80 or char_length(coalesce(tc,'')) > 80 or char_length(coalesce(p->>'patient_note','')) > 500 then raise exception 'النص طويل'; end if;
  if coalesce(p->>'visit_date','') !~ '^\d{4}-\d{2}-\d{2}$' then raise exception 'اكتب تاريخ زيارتك للطبيب'; end if;
  begin vd := (p->>'visit_date')::date; exception when others then raise exception 'تاريخ الزيارة غير صحيح'; end;
  if vd > t then raise exception 'تاريخ الزيارة لازم يكون اليوم أو قبله'; end if;
  if k = 'referral' and tc is null then raise exception 'اكتب العيادة اللي حوّلك لها الطبيب'; end if;
  if k = 'later' then
    if coalesce(p->>'months','') !~ '^([1-9]|1[0-2])$' then raise exception 'اختر المدة اللي حددها الطبيب'; end if;
    mo := (p->>'months')::int;
    if vd < t - 400 then raise exception 'تاريخ الزيارة قديم'; end if;
    sh := greatest(t, (vd + make_interval(months => mo))::date - s.early_days);
  elsif t - vd > s.accept_days then raise exception 'مر على زيارتك أكثر من % يوم. قدّم طلب تجديد الموعد من نفس الصفحة', s.accept_days; end if;
  perform pg_advisory_xact_lock(hashtext('opd_fu_submit'));
  -- نفس المريض ونفس الجوال والعيادة: نرجّع رقم الطلب المفتوح بدل تكراره
  select c.id into v from public.opd_fu_cases c where c.nid = idn and c.mobile = mb and c.clinic = cl and c.kind = k and c.state not in ('done','closed') and not c.sample limit 1;
  if v is not null then return jsonb_build_object('ref', v, 'duplicate', true); end if;
  if (select count(*) from public.opd_fu_cases c where (c.nid = idn or c.mobile = mb) and c.source <> 'staff' and c.created_at > now() - interval '1 day') >= 5
     or (select count(*) from public.opd_fu_cases c where c.source <> 'staff' and c.created_at > now() - interval '1 hour') >= 60 then raise exception 'وصلتم الحد المسموح من الطلبات، حاولوا لاحقاً'; end if;
  insert into public.opd_fu_cases (kind, patient_name, nid, mobile, clinic, doctor, to_clinic, visit_date, months, patient_note, show_on, source, created_by)
  values (k, nm, idn, mb, cl, nullif(btrim(p->>'doctor'),''), case when k = 'referral' then tc end, vd, mo, nullif(btrim(p->>'patient_note'),''), sh, case when p->>'source' = 'bot' then 'bot' else 'eservices' end, null)
  returning opd_fu_cases.id into v;
  insert into public.opd_fu_events (case_id, actor, action) values (v, null, case when p->>'source' = 'bot' then 'رفعها المراجع عن طريق المساعد' else 'رفعها المراجع من الخدمات الإلكترونية' end);
  return jsonb_build_object('ref', v, 'duplicate', false);
end $$;

create or replace function public.opd_fu_act(p_id bigint, p_action text, p_note text default null, p_decision text default null) returns text
language plpgsql security definer set search_path = public as $$
declare c public.opd_fu_cases; need text; n text := nullif(btrim(p_note),''); lbl text; st text;
begin
  select * into c from public.opd_fu_cases where id = p_id for update;
  if not found then raise exception 'الحالة غير موجودة'; end if;
  if p_action = 'note' then
    if not public.opd_fu_any() then raise exception 'Not authorized'; end if;
    if n is null then raise exception 'اكتب الملاحظة'; end if;
    insert into public.opd_fu_events (case_id, action, note) values (p_id, 'ملاحظة متابعة', n);
    return c.state;
  elsif p_action = 'notified' then
    if not public.opd_fu_ok('fu_book') then raise exception 'Not authorized'; end if;
    if c.state <> 'done' then raise exception 'الحالة ما انتهت'; end if;
    update public.opd_fu_cases set notified_at = now() where id = p_id;
    insert into public.opd_fu_events (case_id, action) values (p_id, 'تم إبلاغ المريض');
    return c.state;
  end if;
  need := case c.state when 'triage' then 'fu_triage' when 'decide' then 'fu_decide' when 'book' then 'fu_book' end;
  if need is null then raise exception 'الحالة منتهية'; end if;
  if not (case when need = 'fu_decide' or p_action = 'decide' then public.opd_fu_can_decide() else public.opd_fu_ok(need) end) then raise exception 'Not authorized'; end if;
  if p_action = 'release' then
    if c.claimed_by is distinct from auth.uid() and not public.opd_kpi_is_admin() then raise exception 'الحالة عند موظف آخر'; end if;
    update public.opd_fu_cases set claimed_by = null, claimed_at = null where id = p_id; lbl := 'ترك الحالة'; st := c.state;
  else
    if c.claimed_by is not null and c.claimed_by <> auth.uid() and c.claimed_at > now() - interval '30 minutes' then raise exception 'الحالة مستلمة من موظف آخر'; end if;
    if p_action = 'claim' then update public.opd_fu_cases set claimed_by = auth.uid(), claimed_at = now() where id = p_id; lbl := 'استلم الحالة'; st := c.state;
    elsif p_action = 'to_doctor' and c.state = 'triage' then st := 'decide'; lbl := 'تأكدت البيانات وتحولت للمشرف الفني';
    elsif p_action = 'found' and c.state = 'triage' then
      if n is null then raise exception 'اكتب تاريخ الموعد الموجود'; end if; st := 'done'; lbl := 'الموعد موجود';
    elsif p_action = 'duplicate' and c.state = 'triage' then st := 'closed'; lbl := 'طلب مكرر';
    elsif p_action = 'decide' and c.state in ('triage','decide') then
      if p_decision is null or p_decision not in ('book','refer','visit','none') then raise exception 'اختر القرار'; end if;
      if p_decision in ('refer','none') and n is null then raise exception 'اكتب العيادة أو السبب'; end if;
      st := case when p_decision in ('book','refer') then 'book' else 'done' end;
      lbl := case p_decision when 'book' then 'القرار: يُحجز موعد متابعة' when 'refer' then 'القرار: يُحوّل' when 'visit' then 'القرار: يحتاج مراجعة الطبيب' else 'القرار: ما يحتاج موعد' end;
      update public.opd_fu_cases set decision = p_decision, decision_note = n where id = p_id;
    elsif p_action = 'booked' and c.state = 'book' then
      if n is null then raise exception 'اكتب تاريخ الموعد ووقته'; end if; st := 'done'; lbl := 'تم الحجز';
    elsif p_action = 'back' and c.state in ('decide','book') then
      if n is null then raise exception 'اكتب سبب الإرجاع'; end if; st := case when c.state = 'book' then 'decide' else 'triage' end; lbl := 'أُرجعت للمرحلة السابقة';
    else raise exception 'إجراء غير متاح'; end if;
    if p_action <> 'claim' then
      update public.opd_fu_cases set state = st, claimed_by = null, claimed_at = null, closed_at = case when st in ('done','closed') then now() end,
        result_note = case when st in ('done','closed') then n else result_note end where id = p_id;
    end if;
  end if;
  insert into public.opd_fu_events (case_id, action, note) values (p_id, lbl, n);
  insert into public.opd_audit_log (action, detail) values ('fu_' || p_action, jsonb_build_object('case', p_id));
  return st;
end $$;

create or replace function public.opd_fu_save_settings(p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare x jsonb; u uuid;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  update public.opd_fu_settings set step_hours = (p->>'step_hours')::int, accept_days = (p->>'accept_days')::int, early_days = (p->>'early_days')::int, updated_at = now() where id = 1;
  for x in select * from jsonb_array_elements(p->'contacts') loop
    update public.opd_fu_contacts set leave_from = nullif(x->>'leave_from','')::date, leave_to = nullif(x->>'leave_to','')::date where role = x->>'role';
    update public.opd_fu_posts set active = false, updated_by = auth.uid(), updated_at = now() where role = x->>'role' and active and not (x->'users' ? user_id::text);
    for u in select value::uuid from jsonb_array_elements_text(x->'users') loop
      if not exists (select 1 from public.opd_appt_members m where m.user_id = u and m.status = 'approved') then raise exception 'الحساب غير معتمد'; end if;
      insert into public.opd_fu_posts (role, user_id) values (x->>'role', u)
      on conflict (role, user_id) do update set active = true, updated_by = auth.uid(), updated_at = now() where not opd_fu_posts.active;
    end loop;
  end loop;
  if public.opd_fu_open() and (public.opd_fu_names('decider') = '[]'::jsonb or public.opd_fu_names('cl_supervisor') = '[]'::jsonb) then raise exception 'الخدمة مفتوحة للمراجعين: لازم يبقى مشرف فني ومشرف كير لينك'; end if;
  insert into public.opd_audit_log (action, detail) values ('fu_settings', jsonb_build_object('contacts', p->'contacts'));
end $$;
-- فتح الخدمة للمراجعين أو إيقاف الطلبات الجديدة (الحالات المفتوحة تبقى عند الموظفين)
create function public.opd_fu_set_open(p boolean) returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if p and (public.opd_fu_names('decider') = '[]'::jsonb or public.opd_fu_names('cl_supervisor') = '[]'::jsonb) then raise exception 'حط المشرف الفني ومشرف كير لينك أول، ثم افتحها'; end if;
  update public.opd_fu_settings set live = live or p, intake = p, updated_at = now() where id = 1;
  insert into public.opd_audit_log (action, detail) values ('fu_open', jsonb_build_object('open', p));
end $$;
revoke all on function public.opd_fu_is(text), public.opd_fu_hours_of(public.opd_fu_cases), public.opd_fu_names(text), public.opd_fu_alerts(), public.opd_fu_open(), public.opd_fu_submit(jsonb), public.opd_fu_set_open(boolean) from public, anon, authenticated;
grant execute on function public.opd_fu_alerts(), public.opd_fu_set_open(boolean) to authenticated;
grant execute on function public.opd_fu_open(), public.opd_fu_submit(jsonb) to anon, authenticated;
