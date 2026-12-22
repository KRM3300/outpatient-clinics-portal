-- التعاميم (17 ديسمبر 2026): المدير ينشر، والموظف يشوف التعميم الجديد بطاقة أعلى الرئيسية مع «اطلعت»،
-- وبعدها يبقى في «التعاميم» بعدد غير المقروء. الفئة حسب المسمى الوظيفي (opd_appt_members.job_title).
create table if not exists public.opd_circulars (
  id bigint generated always as identity primary key,
  title text not null check (length(btrim(title)) between 3 and 150),
  body text not null check (length(btrim(body)) between 3 and 6000),
  audience text[] not null default '{all}',
  active boolean not null default true,
  expires_on date,
  created_by uuid default auth.uid(),
  created_by_name text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create table if not exists public.opd_circular_reads (
  circular_id bigint not null references public.opd_circulars(id) on delete cascade,
  user_id uuid not null,
  read_at timestamptz not null default now(),
  primary key (circular_id, user_id)
);
alter table public.opd_circulars enable row level security;
alter table public.opd_circular_reads enable row level security;
revoke all on public.opd_circulars, public.opd_circular_reads from anon, authenticated;

-- مجموعة الموظف من مسماه
create or replace function public.opd_circ_group(p_job text)
returns text language sql immutable set search_path to '' as $$
  select case
    when p_job = 'carelink' then 'carelink'
    when p_job = 'doctor' then 'doctors'
    when p_job = 'ops' then 'ops'
    when p_job in ('reception', 'scheduler', 'supervisor', 'opd_director', 'nurse', 'trainee') then 'opd'
    else 'others' end;
$$;

create or replace function public.opd_circ_for_me(c public.opd_circulars)
returns boolean language sql stable security definer set search_path to '' as $$
  select public.opd_kpi_is_admin() or exists (
    select 1 from public.opd_appt_members m where m.user_id = auth.uid() and m.status = 'approved'
      and ('all' = any(c.audience) or public.opd_circ_group(m.job_title) = any(c.audience)));
$$;
revoke all on function public.opd_circ_for_me(public.opd_circulars) from public, anon, authenticated;

-- تعاميمي: الساري المفعّل لفئتي، مع هل قرأته
create or replace function public.opd_circulars_mine()
returns jsonb language sql stable security definer set search_path to '' as $$
  select coalesce(jsonb_agg(jsonb_build_object('id', c.id, 'title', c.title, 'body', c.body, 'at', c.created_at, 'by', c.created_by_name,
      'read', r.read_at is not null, 'read_at', r.read_at) order by (r.read_at is null) desc, c.created_at desc), '[]'::jsonb)
  from public.opd_circulars c
  left join public.opd_circular_reads r on r.circular_id = c.id and r.user_id = auth.uid()
  where auth.uid() is not null and c.active and (c.expires_on is null or c.expires_on >= (now() at time zone 'Asia/Riyadh')::date)
    and public.opd_circ_for_me(c);
$$;

create or replace function public.opd_circulars_unread()
returns integer language sql stable security definer set search_path to '' as $$
  select count(*)::int from public.opd_circulars c
  where auth.uid() is not null and c.active and (c.expires_on is null or c.expires_on >= (now() at time zone 'Asia/Riyadh')::date)
    and public.opd_circ_for_me(c)
    and not exists (select 1 from public.opd_circular_reads r where r.circular_id = c.id and r.user_id = auth.uid());
$$;

create or replace function public.opd_circular_ack(p_id bigint)
returns void language plpgsql security definer set search_path to '' as $$
declare c public.opd_circulars;
begin
  select * into c from public.opd_circulars where id = p_id and active;
  if not found or not public.opd_circ_for_me(c) then raise exception 'التعميم غير موجود'; end if;
  insert into public.opd_circular_reads (circular_id, user_id) values (p_id, auth.uid()) on conflict do nothing;
end $$;

-- المدير: نشر أو تعديل أو إيقاف
create or replace function public.opd_circular_save(p_id bigint, p_title text, p_body text, p_audience text[], p_active boolean, p_expires date)
returns bigint language plpgsql security definer set search_path to '' as $$
declare v_id bigint; v_aud text[];
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  select coalesce(array_agg(distinct a), '{}') into v_aud from unnest(coalesce(p_audience, '{}')) a where a in ('all', 'opd', 'carelink', 'doctors', 'ops', 'others');
  if cardinality(v_aud) = 0 then raise exception 'اختر الفئة'; end if;
  if 'all' = any(v_aud) then v_aud := '{all}'; end if;
  if length(btrim(coalesce(p_title, ''))) < 3 then raise exception 'اكتب عنوان التعميم'; end if;
  if length(btrim(coalesce(p_body, ''))) < 3 then raise exception 'اكتب نص التعميم'; end if;
  if p_id is null then
    insert into public.opd_circulars (title, body, audience, active, expires_on, created_by_name)
    values (btrim(p_title), btrim(p_body), v_aud, coalesce(p_active, true), p_expires, public.opd_my_full_name()) returning id into v_id;
  else
    update public.opd_circulars set title = btrim(p_title), body = btrim(p_body), audience = v_aud, active = coalesce(p_active, true),
      expires_on = p_expires, updated_at = now() where id = p_id returning id into v_id;
    if v_id is null then raise exception 'التعميم غير موجود'; end if;
  end if;
  return v_id;
end $$;

-- المدير: كل التعاميم مع من اطلع ومن ما اطلع
create or replace function public.opd_circulars_admin()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', c.id, 'title', c.title, 'body', c.body, 'audience', c.audience, 'active', c.active,
      'expires_on', c.expires_on, 'at', c.created_at, 'by', c.created_by_name,
      'read', (select coalesce(jsonb_agg(jsonb_build_object('name', m.full_name, 'at', r.read_at) order by r.read_at), '[]'::jsonb)
               from public.opd_circular_reads r join public.opd_appt_members m on m.user_id = r.user_id where r.circular_id = c.id),
      'unread', (select coalesce(jsonb_agg(m.full_name order by m.full_name), '[]'::jsonb) from public.opd_appt_members m
               where m.status = 'approved' and ('all' = any(c.audience) or public.opd_circ_group(m.job_title) = any(c.audience))
                 and not exists (select 1 from public.opd_circular_reads r where r.circular_id = c.id and r.user_id = m.user_id)))
    order by c.created_at desc) from public.opd_circulars c), '[]'::jsonb);
end $$;

revoke all on function public.opd_circ_group(text) from public, anon;
revoke all on function public.opd_circulars_mine() from public, anon;
revoke all on function public.opd_circulars_unread() from public, anon;
revoke all on function public.opd_circular_ack(bigint) from public, anon;
revoke all on function public.opd_circular_save(bigint, text, text, text[], boolean, date) from public, anon;
revoke all on function public.opd_circulars_admin() from public, anon;
grant execute on function public.opd_circulars_mine(), public.opd_circulars_unread(), public.opd_circular_ack(bigint),
  public.opd_circular_save(bigint, text, text, text[], boolean, date), public.opd_circulars_admin() to authenticated;

-- تنبيه المدير (22 ديسمبر 2026): تعميم ساري مضى عليه 24 ساعة، بأسماء من لم يطلع (بدون الناشر)
create or replace function public.opd_circulars_late()
returns jsonb language plpgsql stable security definer set search_path to '' as $$
begin
  if not public.opd_kpi_is_admin() then return '[]'::jsonb; end if;
  return coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'title', x.title, 'at', x.created_at, 'names', x.names) order by x.created_at desc)
    from (select c.id, c.title, c.created_at, jsonb_agg(m.full_name order by m.full_name) as names
      from public.opd_circulars c join public.opd_appt_members m on m.status = 'approved'
        and ('all' = any(c.audience) or public.opd_circ_group(m.job_title) = any(c.audience))
      where c.active and (c.expires_on is null or c.expires_on >= (now() at time zone 'Asia/Riyadh')::date)
        and c.created_at < now() - interval '24 hours' and m.user_id is distinct from c.created_by
        and not exists (select 1 from public.opd_circular_reads r where r.circular_id = c.id and r.user_id = m.user_id)
      group by c.id, c.title, c.created_at) x), '[]'::jsonb);
end $$;
revoke all on function public.opd_circulars_late() from public, anon;
grant execute on function public.opd_circulars_late() to authenticated;
