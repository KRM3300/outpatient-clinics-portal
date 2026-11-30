-- تقوية الأمان — المرحلة الأولى (1 ديسمبر 2026)
-- 1) دوال الفريق (الأسماء، الأسبوع، الشهر) كانت تُقرأ بدون تسجيل دخول: صارت لحساب معتمد فقط.
--    الطريقة: الدالة الأصلية تُحفظ باسم *_core (مقفلة)، والاسم الأصلي يصير غلافاً يتحقق ثم يستدعيها.
do $do$
declare r record; res text; args text; call_args text;
begin
  for r in select p.oid, p.proname from pg_proc p join pg_namespace n on n.oid = p.pronamespace
           where n.nspname = 'public' and p.proname in ('opd_team_names', 'opd_team_week', 'opd_team_month') loop
    if exists (select 1 from pg_proc where proname = r.proname || '_core') then continue; end if;
    res := pg_get_function_result(r.oid);
    args := pg_get_function_arguments(r.oid);
    select coalesce(string_agg(a, ', '), '') into call_args
      from (select split_part(trim(x), ' ', 1) a from unnest(string_to_array(nullif(pg_get_function_identity_arguments(r.oid), ''), ',')) x) s;
    execute format('alter function public.%I(%s) rename to %I', r.proname, pg_get_function_identity_arguments(r.oid), r.proname || '_core');
    execute format('revoke all on function public.%I(%s) from public, anon, authenticated', r.proname || '_core', pg_get_function_identity_arguments(r.oid));
    execute format($f$create function public.%I(%s) returns %s language plpgsql stable security definer set search_path = public as $b$
      begin
        if not exists (select 1 from public.opd_appt_members m where m.user_id = auth.uid() and m.status = 'approved') then
          raise exception 'سجّل دخولك بحساب معتمد';
        end if;
        return %s public.%I(%s);
      end $b$$f$,
      r.proname, args, res,
      case when res like 'SETOF %' or res like 'TABLE(%' then 'query select * from' else '' end,
      r.proname || '_core', call_args);
    execute format('revoke all on function public.%I(%s) from public, anon', r.proname, pg_get_function_identity_arguments(r.oid));
    execute format('grant execute on function public.%I(%s) to authenticated', r.proname, pg_get_function_identity_arguments(r.oid));
  end loop;
end $do$;

-- 2) صلاحيات زائدة (TRUNCATE / TRIGGER / REFERENCES) لا تحتاجها الواجهة
revoke truncate, trigger, references on all tables in schema public from anon, authenticated;
alter default privileges in schema public revoke truncate, trigger, references on tables from anon, authenticated;

-- 3) جداول النسخ المؤقتة من تعديل الإجازات (28 نوفمبر)
drop table if exists public.opd_team_bak_20261128, public.opd_team_leaves_bak_20261128, public.opd_fn_bak_20261128;
