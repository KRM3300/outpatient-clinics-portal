-- جدول العيادات الخارجية: رابط أطباء الطوارئ بتسجيل خفيف (9 ديسمبر 2026).
-- الجدول نفسه عام (opd_clinic_schedule_get كما هو). رابط الطوارئ يطلب الاسم والرقم الوظيفي أول مرة،
-- ويحفظ على الجهاز رمزاً عشوائياً؛ كل فتح يُسجَّل (الاسم والرقم والوقت). المدير يشوف القائمة ويوقف أي واحد.
-- لا بيانات مرضى ولا أرقام جوالات.

create table if not exists public.opd_sched_viewers (
  id bigint generated always as identity primary key,
  token uuid not null unique default gen_random_uuid(),
  name text not null check (char_length(name) between 3 and 80),
  emp_no text not null check (emp_no ~ '^[0-9]{4,10}$'),
  source text not null default 'er',
  blocked boolean not null default false,
  created_at timestamptz not null default now(),
  last_seen timestamptz,
  opens integer not null default 0
);
create index if not exists opd_sched_viewers_emp on public.opd_sched_viewers (emp_no);
alter table public.opd_sched_viewers enable row level security;
revoke all on public.opd_sched_viewers from anon, authenticated;

create table if not exists public.opd_sched_opens (
  id bigint generated always as identity primary key,
  viewer_id bigint not null references public.opd_sched_viewers(id) on delete cascade,
  at timestamptz not null default now()
);
create index if not exists opd_sched_opens_viewer on public.opd_sched_opens (viewer_id, at desc);
alter table public.opd_sched_opens enable row level security;
revoke all on public.opd_sched_opens from anon, authenticated;

-- التسجيل أول مرة: يرجّع رمز الجهاز. نفس الرقم الوظيفي يقدر يسجل من أكثر من جهاز.
-- حد بسيط ضد الإغراق: 30 تسجيل كحد أعلى في الساعة لكل المنصة.
create or replace function public.opd_sched_register(p_name text, p_empno text)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_name text := btrim(regexp_replace(coalesce(p_name, ''), '\s+', ' ', 'g'));
        v_emp text := translate(coalesce(p_empno, ''), '٠١٢٣٤٥٦٧٨٩۰۱۲۳۴۵۶۷۸۹', '01234567890123456789');
        v_row public.opd_sched_viewers;
begin
  v_emp := regexp_replace(v_emp, '\D', '', 'g');
  if char_length(v_name) < 3 or char_length(v_name) > 80 then return jsonb_build_object('ok', false, 'error', 'name'); end if;
  if v_emp !~ '^[0-9]{4,10}$' then return jsonb_build_object('ok', false, 'error', 'empno'); end if;
  if (select count(*) from public.opd_sched_viewers where created_at > now() - interval '1 hour') >= 30 then
    return jsonb_build_object('ok', false, 'error', 'busy');
  end if;
  if exists (select 1 from public.opd_sched_viewers where emp_no = v_emp and blocked) then
    return jsonb_build_object('ok', false, 'error', 'blocked');
  end if;
  insert into public.opd_sched_viewers (name, emp_no, last_seen, opens) values (v_name, v_emp, now(), 1) returning * into v_row;
  insert into public.opd_sched_opens (viewer_id) values (v_row.id);
  return jsonb_build_object('ok', true, 'token', v_row.token, 'name', v_row.name);
end $$;

-- كل فتح للرابط: يسجّل الفتح (مرة كل 10 دقائق كحد أقصى) ويرجّع هل الجهاز موقوف
create or replace function public.opd_sched_open(p_token uuid)
returns jsonb language plpgsql security definer set search_path = public as $$
declare v_row public.opd_sched_viewers;
begin
  select * into v_row from public.opd_sched_viewers where token = p_token;
  if not found then return jsonb_build_object('ok', false, 'error', 'unknown'); end if;
  if v_row.blocked or exists (select 1 from public.opd_sched_viewers where emp_no = v_row.emp_no and blocked) then
    return jsonb_build_object('ok', false, 'error', 'blocked');
  end if;
  if v_row.last_seen is null or v_row.last_seen < now() - interval '10 minutes' then
    update public.opd_sched_viewers set last_seen = now(), opens = opens + 1 where id = v_row.id;
    insert into public.opd_sched_opens (viewer_id) values (v_row.id);
  end if;
  return jsonb_build_object('ok', true, 'name', v_row.name);
end $$;

-- المدير: قائمة المسجلين (مجمّعة بالرقم الوظيفي)
create or replace function public.opd_sched_viewers_admin()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  return coalesce((
    select jsonb_agg(x order by x->>'last_seen' desc nulls last) from (
      select jsonb_build_object(
        'emp_no', v.emp_no,
        'name', (array_agg(v.name order by v.created_at desc))[1],
        'devices', count(*),
        'opens', sum(v.opens),
        'first', min(v.created_at),
        'last_seen', max(v.last_seen),
        'week', (select count(*) from public.opd_sched_opens o join public.opd_sched_viewers w on w.id = o.viewer_id
                 where w.emp_no = v.emp_no and o.at > now() - interval '7 days'),
        'blocked', bool_or(v.blocked)) x
      from public.opd_sched_viewers v group by v.emp_no) s), '[]'::jsonb);
end $$;

-- المدير: إيقاف أو إعادة تفعيل رقم وظيفي (كل أجهزته)
create or replace function public.opd_sched_viewer_block(p_empno text, p_blocked boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  update public.opd_sched_viewers set blocked = coalesce(p_blocked, true) where emp_no = p_empno;
end $$;

revoke all on function public.opd_sched_register(text, text) from public;
revoke all on function public.opd_sched_open(uuid) from public;
revoke all on function public.opd_sched_viewers_admin() from public;
revoke all on function public.opd_sched_viewer_block(text, boolean) from public;
grant execute on function public.opd_sched_register(text, text) to anon, authenticated;
grant execute on function public.opd_sched_open(uuid) to anon, authenticated;
grant execute on function public.opd_sched_viewers_admin() to authenticated;
grant execute on function public.opd_sched_viewer_block(text, boolean) to authenticated;
