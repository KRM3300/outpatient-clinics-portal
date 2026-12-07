-- التقارير الداخلية (7 ديسمبر 2026)
-- 1) إشعار المدير: عمود admin_seen، وعدد «تقارير داخلية جديدة» في صفحتي (للمدير فقط)، وتُعلَّم مقروءة عند فتح لوحة التقييم.
-- 2) نسخة في الدرايف: كل تقرير جديد يُرسل لسكربت الشيت (قسم PERF في OpsCoord.gs) عبر pg_net بنفس المفتاح السري
--    في opd_eservices_link، ويُضاف لملف «التقارير الداخلية – تقييم الأداء» في درايف صاحب السكربت (غير مشارك).
-- الاطلاع: جدول opd_perf_reports بدون أي صلاحية قراءة مباشرة؛ القراءة فقط عبر opd_perf_admin_data للمدير.

create extension if not exists pg_net with schema extensions;

alter table public.opd_perf_reports add column if not exists admin_seen boolean not null default false;
update public.opd_perf_reports set admin_seen = true where not admin_seen;

create or replace function public.opd_perf_copy_payload_(r public.opd_perf_reports)
returns jsonb language sql stable security definer set search_path = '' as $fn$
  select jsonb_build_object('id', r.id, 'date', r.report_date, 'staff', (select t.name from public.opd_team t where t.id = r.staff_id),
                            'kind', r.kind, 'items', to_jsonb(r.items), 'notes', r.notes, 'author', r.author_name);
$fn$;

create or replace function public.opd_perf_copy_send_(p_reports jsonb)
returns bigint language plpgsql security definer set search_path = '' as $fn$
declare v_url text; v_secret text; v_id bigint;
begin
  select script_url, secret into v_url, v_secret from public.opd_eservices_link where id = 1;
  if v_url is null or v_secret is null then return null; end if;
  select net.http_post(url := v_url,
                       body := jsonb_build_object('secret', v_secret, 'action', 'perfCopy', 'reports', p_reports),
                       headers := '{"Content-Type": "application/json"}'::jsonb,
                       timeout_milliseconds := 30000) into v_id;
  return v_id;
end $fn$;

create or replace function public.opd_perf_copy_trg_()
returns trigger language plpgsql security definer set search_path = '' as $fn$
begin
  begin
    perform public.opd_perf_copy_send_(jsonb_build_array(public.opd_perf_copy_payload_(new)));
  exception when others then null; -- النسخة لا توقف حفظ التقرير
  end;
  return new;
end $fn$;

drop trigger if exists trg_perf_copy on public.opd_perf_reports;
create trigger trg_perf_copy after insert on public.opd_perf_reports for each row execute function public.opd_perf_copy_trg_();

create or replace function public.opd_perf_mark_seen()
returns integer language plpgsql security definer set search_path = '' as $fn$
declare n integer;
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  update public.opd_perf_reports set admin_seen = true where not admin_seen;
  get diagnostics n = row_count;
  return n;
end $fn$;

revoke all on function public.opd_perf_copy_payload_(public.opd_perf_reports) from public, anon, authenticated;
revoke all on function public.opd_perf_copy_send_(jsonb) from public, anon, authenticated;
revoke all on function public.opd_perf_copy_trg_() from public, anon, authenticated;
revoke all on function public.opd_perf_mark_seen() from public, anon;
grant execute on function public.opd_perf_mark_seen() to authenticated;

-- صفحتي: عدد التقارير الداخلية الجديدة للمدير (يُضاف لمفاتيح المدير في opd_my_summary)
do $$ declare d text;
begin
  d := pg_get_functiondef('public.opd_my_summary'::regproc);
  if position('perf_new' in d) = 0 then
    d := replace(d, '''leaves_pending'', (select count(*) from public.opd_team_leaves where status = ''pending''))',
                    '''leaves_pending'', (select count(*) from public.opd_team_leaves where status = ''pending''),
      ''perf_new'', (select count(*) from public.opd_perf_reports where not admin_seen))');
    if position('perf_new' in d) = 0 then raise exception 'opd_my_summary pattern missing'; end if;
    execute d;
  end if;
end $$;

-- نسخة أولى لكل التقارير الموجودة (مرة وحدة)
select public.opd_perf_copy_send_((select jsonb_agg(public.opd_perf_copy_payload_(r) order by r.report_date) from public.opd_perf_reports r));
