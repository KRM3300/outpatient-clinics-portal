-- ملف التخصص — 31 ديسمبر 2026 (migration spec_file)
-- مرجع لكل تخصص: الأطباء، العيادات، سجل تعديلات الجداول، البدلاء، الصلاحيات. بدون بيانات مرضى.
-- الصفحة /specialty/ ، الصلاحية spec_file (والمدير). التعبئة الأولى نُفذت مباشرة في القاعدة ولا تُحفظ هنا.

-- 1) الصلاحية: أُضيفت 'spec_file' لقيد opd_user_perms_perm_check (القائمة الكاملة في القاعدة).

-- 2) الجداول
create table if not exists public.opd_spec (
  key text primary key, name_ar text not null, sheet_clinics text[] not null default '{}', sort int not null default 100);
create table if not exists public.opd_spec_clinics (
  id bigserial primary key, spec text not null references public.opd_spec(key) on update cascade,
  name text not null, vida_id text, kind text not null default 'specialty' check (kind in ('triage','specialty','continuous','exempt')),
  counts text, templates text, note text, sort int not null default 100, updated_at timestamptz not null default now());
create table if not exists public.opd_spec_doctors (
  id bigserial primary key, spec text not null references public.opd_spec(key) on update cascade,
  name text not null, full_name text, emp text, vida_id text, note text, active boolean not null default true,
  updated_at timestamptz not null default now(), unique (spec, full_name));
create table if not exists public.opd_spec_log (
  id bigserial primary key, spec text not null references public.opd_spec(key) on update cascade,
  action text not null check (action in ('open','close','move','edit')),
  status text not null default 'planned' check (status in ('planned','done','cancelled')),
  doctor text, clinic text, dates text, body text not null,
  created_at timestamptz not null default now(), created_by uuid default auth.uid(), actor_name text,
  done_at timestamptz, done_by uuid);
create index if not exists opd_spec_log_spec on public.opd_spec_log (spec, created_at desc);
create table if not exists public.opd_spec_subs (
  id bigserial primary key, spec text not null references public.opd_spec(key) on update cascade,
  clinic text not null, sub_name text not null, sub_emp text, for_name text not null, for_emp text,
  weekday int not null check (weekday between 0 and 4), period int not null check (period between 0 and 2),
  from_date date not null, to_date date not null, leave_from date, leave_to date,
  status text not null default 'active' check (status in ('active','ended')), note text,
  created_at timestamptz not null default now(), created_by uuid default auth.uid(),
  check (to_date >= from_date), check (coalesce(sub_emp,'#') <> coalesce(for_emp,'*')));
create table if not exists public.opd_spec_perms (
  id bigserial primary key, spec text not null references public.opd_spec(key) on update cascade,
  clinic text not null, booking text, carelink text, urgent text, note text, updated_at timestamptz not null default now());

-- 3) منع بديلين لنفس العيادة واليوم والفترة في أيام متداخلة
create or replace function public.opd_spec_subs_guard() returns trigger language plpgsql set search_path = public as $$
begin
  if new.status = 'active' and exists (select 1 from public.opd_spec_subs s where s.id <> coalesce(new.id,-1) and s.status = 'active'
      and s.spec = new.spec and s.clinic = new.clinic and s.weekday = new.weekday and s.period = new.period
      and daterange(s.from_date, s.to_date, '[]') && daterange(new.from_date, new.to_date, '[]')) then
    raise exception 'يوجد بديل مسجل لنفس العيادة في اليوم والفترة نفسيهما خلال هذه المدة. عدّل التغطية السابقة أو أنهها أولاً.';
  end if;
  return new;
end $$;
create trigger opd_spec_subs_guard before insert or update on public.opd_spec_subs for each row execute function public.opd_spec_subs_guard();

-- 4) المنفّذ ووقته
create or replace function public.opd_spec_log_stamp() returns trigger language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'INSERT' then
    new.created_by := coalesce(auth.uid(), new.created_by);
    new.actor_name := coalesce((select name from public.opd_team where user_id = new.created_by), new.actor_name);
    new.created_at := now();
  end if;
  if new.status = 'done' and (tg_op = 'INSERT' or old.status <> 'done') then
    new.done_at := now(); new.done_by := coalesce(auth.uid(), new.created_by);
  end if;
  return new;
end $$;
create trigger opd_spec_log_stamp before insert or update on public.opd_spec_log for each row execute function public.opd_spec_log_stamp();

-- 5) RLS لكل جدول من الستة: sf_read/sf_ins/sf_upd بشرط opd_has_perm('spec_file')، وsf_del بشرط opd_kpi_is_admin()
