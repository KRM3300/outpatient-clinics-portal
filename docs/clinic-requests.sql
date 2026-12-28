-- صفحة «طلبات تشغيل العيادات» الموحدة (24 ديسمبر 2026): إغلاق عيادة وتعديل إجازة (من الشيت) + فتح جدول وتعديله (من المنصة)
-- cor_view: اطلاع فقط. cor_alert: تنبيه داخل المنصة عند طلب جديد. القرار للمدير وحده (opd_sc_act لم تتغير).
-- الإجازات لا تُنسخ في القاعدة: تُحفظ أعداد فقط للتنبيه، والقائمة تُقرأ عبر الدالة doctorleave.
do $$
declare d text; k text;
begin
  foreach k in array array['cor_view','cor_alert'] loop
    select pg_get_constraintdef(c.oid) into d from pg_constraint c where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
    if position('''' || k || '''' in d) = 0 then
      execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
      execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check ' || replace(d, ']', ', ''' || k || '''::text]');
    end if;
  end loop;
end $$;

create table public.opd_cor_stats (id int primary key default 1 check (id = 1), leaves int not null default 0, appts int not null default 0, max_row int not null default 0, tried_at timestamptz, ok_at timestamptz);
insert into public.opd_cor_stats default values;
create table public.opd_cor_seen (user_id uuid primary key, leaves int not null default 0, appts int not null default 0, max_row int not null default 0, sc_id bigint not null default 0, at timestamptz not null default now());
alter table public.opd_cor_stats enable row level security;
alter table public.opd_cor_seen enable row level security;
revoke all on public.opd_cor_stats, public.opd_cor_seen from public, anon, authenticated;

create function public.opd_cor_claim() returns boolean language plpgsql security definer set search_path = '' as $$
begin
  update public.opd_cor_stats set tried_at = now() where id = 1 and (tried_at is null or tried_at < now() - interval '9 minutes');
  return found;
end $$;
create function public.opd_cor_put(p_leaves int, p_appts int, p_max_row int) returns void language sql security definer set search_path = '' as $$
  update public.opd_cor_stats set leaves = p_leaves, appts = p_appts, max_row = p_max_row, tried_at = now(), ok_at = now() where id = 1;
$$;

-- عدد الجديد منذ آخر فتح للصفحة (للرئيسية)
create function public.opd_cor_new() returns int language sql stable security definer set search_path = '' as $$
  select case when not public.opd_has_perm('cor_view') or s.ok_at is null then 0
    when n.user_id is null then 0
    else greatest(s.leaves - n.leaves, 0) + greatest(s.appts - n.appts, 0) + (select count(*)::int from public.opd_sc_requests r where r.auto_of is null and r.id > n.sc_id) end
  from public.opd_cor_stats s left join public.opd_cor_seen n on n.user_id = auth.uid() where s.id = 1;
$$;
-- يرجع حدود آخر زيارة (لعلامة «جديد») ثم يسجل الزيارة الحالية
create function public.opd_cor_seen_mark() returns jsonb language plpgsql security definer set search_path = '' as $$
declare o public.opd_cor_seen; s public.opd_cor_stats;
begin
  if not public.opd_has_perm('cor_view') then raise exception 'Not authorized'; end if;
  select * into o from public.opd_cor_seen where user_id = auth.uid();
  select * into s from public.opd_cor_stats where id = 1;
  insert into public.opd_cor_seen (user_id, leaves, appts, max_row, sc_id) values (auth.uid(), s.leaves, s.appts, s.max_row, (select coalesce(max(id), 0) from public.opd_sc_requests))
  on conflict (user_id) do update set leaves = excluded.leaves, appts = excluded.appts, max_row = excluded.max_row, sc_id = excluded.sc_id, at = now();
  return case when o.user_id is null then null else jsonb_build_object('row', o.max_row, 'sc', o.sc_id) end;
end $$;
-- طلبات الجداول للاطلاع
create function public.opd_cor_sched() returns jsonb language plpgsql security definer set search_path = '' as $$
begin
  if not public.opd_has_perm('cor_view') then raise exception 'Not authorized'; end if;
  if public.opd_kpi_is_admin() then perform public.opd_sc_expire_(); end if;
  return jsonb_build_object('admin', public.opd_kpi_is_admin(), 'requests', (select coalesce(jsonb_agg(to_jsonb(r) - 'decided_by' || jsonb_build_object(
      'events', (select coalesce(jsonb_agg(jsonb_build_object('at', v.at, 'action', v.action, 'note', v.note, 'by', m.full_name) order by v.id), '[]')
                 from public.opd_sc_events v left join public.opd_appt_members m on m.user_id = v.actor where v.req_id = r.id)) order by r.id desc), '[]')
    from public.opd_sc_requests r));
end $$;

-- التنبيه الصوتي القائم (opd_my_ping): أعداد تزيد فقط مع طلب جديد. cor_sync علامة للصفحة لتحديث أعداد الإجازات.
create function public.opd_cor_ping_() returns jsonb language sql stable security definer set search_path = '' as $$
  select jsonb_build_object('cor_leaves', s.leaves, 'cor_appts', s.appts, 'cor_sched', (select count(*) from public.opd_sc_requests where auto_of is null))
    || case when s.tried_at is null or s.tried_at < now() - interval '10 minutes' then '{"cor_sync":true}'::jsonb else '{}'::jsonb end
  from public.opd_cor_stats s where s.id = 1;
$$;
do $do$
declare f text := pg_get_functiondef('public.opd_my_ping()'::regprocedure); a text[]; subs text[][] := array[
  ['and not (select all_users from public.opd_ping_settings where id = 1) then return null; end if;', 'and not (select all_users from public.opd_ping_settings where id = 1) then
    if public.opd_has_perm(''cor_alert'') and public.opd_has_perm(''cor_view'') then return public.opd_cor_ping_(); end if;
    return null;
  end if;'],
  ['  return r;' || chr(10) || 'end', '  if public.opd_has_perm(''cor_alert'') and public.opd_has_perm(''cor_view'') then r := r || public.opd_cor_ping_(); end if;' || chr(10) || '  return r;' || chr(10) || 'end']];
begin
  foreach a slice 1 in array subs loop
    if length(f) - length(replace(f, a[1], '')) <> length(a[1]) then raise exception 'patch: %', a[1]; end if;
    f := replace(f, a[1], a[2]);
  end loop;
  execute f;
end $do$;

revoke all on function public.opd_cor_claim(), public.opd_cor_put(int,int,int), public.opd_cor_new(), public.opd_cor_seen_mark(), public.opd_cor_sched(), public.opd_cor_ping_() from public, anon, authenticated;
grant execute on function public.opd_cor_claim(), public.opd_cor_put(int,int,int) to service_role;
grant execute on function public.opd_cor_new(), public.opd_cor_seen_mark(), public.opd_cor_sched() to authenticated;

-- 28-12-2026: تعليم الطلبات اللي تغيّرت حالتها لـ«يوجد مواعيد» بعد آخر زيارة
alter table public.opd_cor_seen add column if not exists appt_rows int[];
-- opd_cor_seen_mark_v2(p_appt_rows int[]): مثل opd_cor_seen_mark ويحفظ appt_rows ويرجّع القديمة (انظر migration cor_seen_status_changes)
