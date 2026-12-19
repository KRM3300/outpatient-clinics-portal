-- مواعيد لم تُحجز (/follow-up/) — تجربة للمدير (live = false): تحويل أو متابعة قالها الطبيب وما انحجزت، أو «احجز بعد مدة».
-- «موعد انحذف بالغلط» (deleted) يروح مباشرة لموظف الحجز بدون قرار طبي، وvisit_date فيه = تاريخ الموعد المحذوف إن عرفه.
-- المسار: كير لينك يفرز ← المشرف الفني يقرر ← موظف الخدمات الإلكترونية يحجز. RLS مقفل والوصول بالدوال فقط.
-- التصعيد: كل 24 ساعة عمل (الجمعة والسبت لا تُحسب): مشرف كير لينك، ثم مدير الواجهة، ثم المدير.
create table public.opd_fu_settings (
  id int primary key default 1 check (id = 1),
  live boolean not null default false,
  step_hours int not null default 24 check (step_hours between 1 and 240),
  accept_days int not null default 30 check (accept_days between 1 and 365),
  early_days int not null default 30 check (early_days between 0 and 180),
  updated_at timestamptz not null default now()
);
insert into public.opd_fu_settings (id) values (1);
create table public.opd_fu_contacts (
  role text primary key check (role in ('decider','cl_supervisor','manager')),
  name text not null default '' check (char_length(name) <= 120),
  phone text not null default '' check (phone ~ '^(05[0-9]{8})?$'),
  leave_from date, leave_to date,
  check (leave_to is null or leave_from is null or leave_to >= leave_from)
);
insert into public.opd_fu_contacts (role) values ('decider'),('cl_supervisor'),('manager');
create table public.opd_fu_cases (
  id bigint generated always as identity (start with 1001) primary key,
  kind text not null check (kind in ('referral','followup','later','deleted')),
  patient_name text not null check (char_length(btrim(patient_name)) between 5 and 120),
  nid text not null check (nid ~ '^[0-9]{10}$'),
  mobile text not null check (mobile ~ '^05[0-9]{8}$'),
  clinic text not null check (char_length(btrim(clinic)) between 2 and 80),
  doctor text check (char_length(doctor) <= 80),
  to_clinic text check (char_length(to_clinic) <= 80),
  visit_date date,
  months int check (months between 1 and 12),
  patient_note text check (char_length(patient_note) <= 500),
  source text not null default 'staff' check (source in ('bot','eservices','staff')),
  state text not null default 'triage' check (state in ('triage','decide','book','done','closed')),
  show_on date not null default (now() at time zone 'Asia/Riyadh')::date,
  claimed_by uuid, claimed_at timestamptz,
  decision text check (decision in ('book','refer','visit','none')),
  decision_note text check (char_length(decision_note) <= 500),
  result_note text check (char_length(result_note) <= 500),
  sample boolean not null default false,
  created_by uuid default auth.uid(),
  created_at timestamptz not null default now(),
  closed_at timestamptz
);
create index on public.opd_fu_cases (state, show_on);
create table public.opd_fu_events (
  id bigint generated always as identity primary key,
  case_id bigint not null references public.opd_fu_cases(id),
  at timestamptz not null default now(), actor uuid default auth.uid(), action text not null, note text
);
create index on public.opd_fu_events (case_id);
alter table public.opd_fu_settings enable row level security;
alter table public.opd_fu_contacts enable row level security;
alter table public.opd_fu_cases enable row level security;
alter table public.opd_fu_events enable row level security;
revoke all on public.opd_fu_settings, public.opd_fu_contacts, public.opd_fu_cases, public.opd_fu_events from anon, authenticated;

-- وقت التجربة: المدير فقط. بعد التفعيل: حسب الصلاحية
create function public.opd_fu_ok(p text) returns boolean language sql stable security definer set search_path = public as $$
  select public.opd_kpi_is_admin() or ((select live from public.opd_fu_settings where id = 1) and public.opd_has_perm(p))
$$;
-- إجازة المشرف الفني: القرار لمشرف كير لينك ثم مدير الواجهة (صلاحية fu_follow)
create function public.opd_fu_away() returns boolean language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.opd_fu_contacts where role = 'decider' and (now() at time zone 'Asia/Riyadh')::date between leave_from and coalesce(leave_to, leave_from))
$$;
create function public.opd_fu_can_decide() returns boolean language sql stable security definer set search_path = public as $$
  select public.opd_fu_ok('fu_decide') or (public.opd_fu_away() and public.opd_fu_ok('fu_follow'))
$$;
create function public.opd_fu_any() returns boolean language sql stable security definer set search_path = public as $$
  select public.opd_fu_ok('fu_triage') or public.opd_fu_ok('fu_decide') or public.opd_fu_ok('fu_book') or public.opd_fu_ok('fu_follow')
$$;
-- ساعات العمل المنقضية بتوقيت الرياض بدون الجمعة والسبت
create function public.opd_fu_hours(p_from timestamptz, p_to timestamptz) returns numeric language sql immutable set search_path = public as $$
  select coalesce(sum(extract(epoch from least(d + interval '1 day', p_to at time zone 'Asia/Riyadh') - greatest(d, p_from at time zone 'Asia/Riyadh')) / 3600), 0)
  from generate_series(date_trunc('day', p_from at time zone 'Asia/Riyadh'), p_to at time zone 'Asia/Riyadh', interval '1 day') d
  where extract(dow from d) not in (5, 6) and p_to > p_from
$$;
create function public.opd_fu_list() returns jsonb language plpgsql stable security definer set search_path = public as $$
declare s public.opd_fu_settings; t date := (now() at time zone 'Asia/Riyadh')::date;
begin
  if not public.opd_fu_any() then raise exception 'Not authorized'; end if;
  select * into s from public.opd_fu_settings where id = 1;
  return jsonb_build_object(
    'me', jsonb_build_object('admin', public.opd_kpi_is_admin(), 'triage', public.opd_fu_ok('fu_triage'), 'decide', public.opd_fu_can_decide(), 'book', public.opd_fu_ok('fu_book')),
    'settings', to_jsonb(s), 'decider_on_leave', public.opd_fu_away(),
    'contacts', case when public.opd_kpi_is_admin() then (select jsonb_agg(to_jsonb(c)) from public.opd_fu_contacts c)
                else (select jsonb_agg(jsonb_build_object('role', c.role, 'name', c.name)) from public.opd_fu_contacts c) end,
    'cases', (select coalesce(jsonb_agg(to_jsonb(c) - 'claimed_by' - 'created_by' || jsonb_build_object(
        'waiting', c.show_on > t, 'claimer', m.full_name, 'mine', c.claimed_by = auth.uid(),
        'hours', round(h.v), 'level', case when c.state in ('done','closed') or c.show_on > t then 0 else least(3, floor(h.v / s.step_hours)) end,
        'events', (select coalesce(jsonb_agg(jsonb_build_object('at', e.at, 'action', e.action, 'note', e.note, 'by', em.full_name) order by e.id), '[]'::jsonb)
                   from public.opd_fu_events e left join public.opd_appt_members em on em.user_id = e.actor where e.case_id = c.id)
      ) order by h.v desc, c.id), '[]'::jsonb)
      from public.opd_fu_cases c left join public.opd_appt_members m on m.user_id = c.claimed_by
      cross join lateral (select public.opd_fu_hours(greatest(c.created_at, c.show_on::timestamp at time zone 'Asia/Riyadh'), coalesce(c.closed_at, now())) v) h
      where (c.state not in ('done','closed') or c.closed_at > now() - interval '90 days') and (not c.sample or not s.live)));
end $$;

create function public.opd_fu_add(p jsonb) returns bigint language plpgsql security definer set search_path = public as $$
declare v bigint; s public.opd_fu_settings; t date := (now() at time zone 'Asia/Riyadh')::date; vd date := nullif(p->>'visit_date','')::date; mo int := nullif(p->>'months','')::int; sh date := t;
begin
  if not public.opd_fu_ok('fu_triage') then raise exception 'Not authorized'; end if;
  select * into s from public.opd_fu_settings where id = 1;
  if p->>'kind' = 'deleted' then null;
  elsif vd is null then raise exception 'تاريخ الزيارة مطلوب';
  elsif vd > t then raise exception 'تاريخ الزيارة لازم يكون اليوم أو قبله'; end if;

  if p->>'kind' = 'later' then
    if mo is null then raise exception 'اختر المدة اللي حددها الطبيب'; end if;
    sh := greatest(t, (vd + make_interval(months => mo))::date - s.early_days);
  elsif p->>'kind' <> 'deleted' and t - vd > s.accept_days then raise exception 'مر على الزيارة أكثر من % يوم', s.accept_days; end if;
  if p->>'kind' = 'referral' and coalesce(btrim(p->>'to_clinic'),'') = '' then raise exception 'اكتب العيادة المحوّل لها'; end if;
  if exists (select 1 from public.opd_fu_cases c where c.nid = p->>'nid' and c.clinic = btrim(p->>'clinic') and c.kind = p->>'kind' and c.state not in ('done','closed')) then
    raise exception 'فيه حالة مفتوحة لنفس المريض والعيادة'; end if;
  insert into public.opd_fu_cases (kind, patient_name, nid, mobile, clinic, doctor, to_clinic, visit_date, months, patient_note, show_on, sample, state)
  values (p->>'kind', btrim(p->>'patient_name'), p->>'nid', p->>'mobile', btrim(p->>'clinic'), nullif(btrim(p->>'doctor'),''), nullif(btrim(p->>'to_clinic'),''), vd, mo, nullif(btrim(p->>'patient_note'),''), sh, not s.live, case when p->>'kind' = 'deleted' then 'book' else 'triage' end)
  returning id into v;
  insert into public.opd_fu_events (case_id, action) values (v, 'رُفعت الحالة');
  insert into public.opd_audit_log (action, detail) values ('fu_add', jsonb_build_object('case', v));
  return v;
end $$;

-- الإجراءات: claim / release / to_doctor / found / duplicate / decide / booked / back
create function public.opd_fu_act(p_id bigint, p_action text, p_note text default null, p_decision text default null) returns text
language plpgsql security definer set search_path = public as $$
declare c public.opd_fu_cases; need text; n text := nullif(btrim(p_note),''); lbl text; st text;
begin
  select * into c from public.opd_fu_cases where id = p_id for update;
  if not found then raise exception 'الحالة غير موجودة'; end if;
  need := case c.state when 'triage' then 'fu_triage' when 'decide' then 'fu_decide' when 'book' then 'fu_book' end;
  if need is null then raise exception 'الحالة منتهية'; end if;
  if not (case when need = 'fu_decide' then public.opd_fu_can_decide() else public.opd_fu_ok(need) end) then raise exception 'Not authorized'; end if;
  if p_action = 'release' then
    if c.claimed_by is distinct from auth.uid() and not public.opd_kpi_is_admin() then raise exception 'الحالة عند موظف آخر'; end if;
    update public.opd_fu_cases set claimed_by = null, claimed_at = null where id = p_id; lbl := 'ترك الحالة'; st := c.state;
  else
    if c.claimed_by is not null and c.claimed_by <> auth.uid() and c.claimed_at > now() - interval '30 minutes' then raise exception 'الحالة مستلمة من موظف آخر'; end if;
    if p_action = 'claim' then update public.opd_fu_cases set claimed_by = auth.uid(), claimed_at = now() where id = p_id; lbl := 'استلم الحالة'; st := c.state;
    elsif p_action = 'to_doctor' and c.state = 'triage' then st := 'decide'; lbl := 'تأكدت البيانات وتحولت للطبيب';
    elsif p_action = 'found' and c.state = 'triage' then
      if n is null then raise exception 'اكتب تاريخ الموعد الموجود'; end if; st := 'done'; lbl := 'الموعد موجود';
    elsif p_action = 'duplicate' and c.state = 'triage' then st := 'closed'; lbl := 'طلب مكرر';
    elsif p_action = 'decide' and c.state = 'decide' then
      if p_decision not in ('book','refer','visit','none') then raise exception 'اختر القرار'; end if;
      if p_decision in ('refer','none') and n is null then raise exception 'اكتب العيادة أو السبب'; end if;
      st := case when p_decision in ('book','refer') then 'book' else 'done' end;
      lbl := case p_decision when 'book' then 'القرار: يُحجز موعد متابعة' when 'refer' then 'القرار: يُحوّل' when 'visit' then 'القرار: يحتاج مراجعة الطبيب' else 'القرار: ما يحتاج موعد' end;
      update public.opd_fu_cases set decision = p_decision, decision_note = n where id = p_id;
    elsif p_action = 'booked' and c.state = 'book' then
      if n is null then raise exception 'اكتب تاريخ الموعد ووقته'; end if; st := 'done'; lbl := 'تم الحجز';
    elsif p_action = 'back' and c.state in ('decide','book') then
      if n is null then raise exception 'اكتب سبب الإرجاع'; end if; st := case when c.state = 'book' and c.kind <> 'deleted' then 'decide' else 'triage' end; lbl := 'أُرجعت للمرحلة السابقة';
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

create function public.opd_fu_save_settings(p jsonb) returns void language plpgsql security definer set search_path = public as $$
declare x jsonb;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  update public.opd_fu_settings set step_hours = (p->>'step_hours')::int, accept_days = (p->>'accept_days')::int, early_days = (p->>'early_days')::int, updated_at = now() where id = 1;
  for x in select * from jsonb_array_elements(p->'contacts') loop
    update public.opd_fu_contacts set name = btrim(x->>'name'), phone = btrim(x->>'phone'), leave_from = nullif(x->>'leave_from','')::date, leave_to = nullif(x->>'leave_to','')::date where role = x->>'role';
  end loop;
  insert into public.opd_audit_log (action, detail) values ('fu_settings', jsonb_build_object('fields', 'contacts,times'));
end $$;
revoke all on function public.opd_fu_ok(text), public.opd_fu_away(), public.opd_fu_can_decide(), public.opd_fu_any(), public.opd_fu_hours(timestamptz,timestamptz), public.opd_fu_list(), public.opd_fu_add(jsonb),
  public.opd_fu_act(bigint,text,text,text), public.opd_fu_save_settings(jsonb) from public, anon, authenticated;
grant execute on function public.opd_fu_list(), public.opd_fu_add(jsonb), public.opd_fu_act(bigint,text,text,text), public.opd_fu_save_settings(jsonb) to authenticated;
