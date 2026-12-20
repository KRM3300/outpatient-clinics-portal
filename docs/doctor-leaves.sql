-- إجازات الأطباء في المنصة (18 ديسمبر 2026) — المرحلة 1: اطلاع فقط. إضافة فقط.
-- البيانات تبقى في شيت OPD Schedule (تبويب Doctors' Leaves for Clinic Closure). المنصة تكلّم سكربت
-- «OPD Doctors Leave Requests» عبر دالة Supabase الوسيطة doctorleave. كود رئيس القسم لا يصل المنصة أبداً.
do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('''doctor_leaves_view''' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check '
            || replace(d, ']', ', ''doctor_leaves_view''::text]');
  end if;
end $$;

-- جدول الربط: رابط السكربت والمفتاح السري (لا يقرؤه إلا دالة doctorleave بمفتاح الخدمة).
-- المفتاح يعبّيه سكربت الإجازات (من محادثة الإجازات)، ولا يُكتب في المستودع.
create table if not exists public.opd_doctor_leave_link (
  id integer primary key default 1 check (id = 1),
  script_url text,
  secret text,
  updated_at timestamptz not null default now()
);
alter table public.opd_doctor_leave_link enable row level security;
revoke all on table public.opd_doctor_leave_link from public, anon, authenticated;
grant select, update on table public.opd_doctor_leave_link to service_role;
insert into public.opd_doctor_leave_link (id, script_url, secret)
values (1, 'https://script.google.com/macros/s/AKfycbzXhc4dYR8uTLGeviK7uMk4qjqq3M39XLJRLNRapCk_pju7vjgkisu5aV0Tz-MQtdxNYg/exec', null)
on conflict (id) do nothing;

-- تسجيل المفتاح من سكربت الإجازات مرة واحدة (مثل opd_eservices_register): يُقبل فقط إذا كان فاضياً
create or replace function public.opd_doctor_leave_register(p_secret text)
returns jsonb language plpgsql security definer set search_path = '' as $fn$
begin
  if p_secret is null or length(p_secret) < 20 or length(p_secret) > 200 then
    return jsonb_build_object('ok', false, 'error', 'bad_secret');
  end if;
  update public.opd_doctor_leave_link set secret = p_secret, updated_at = now() where id = 1 and (secret is null or secret = '');
  if not found then return jsonb_build_object('ok', false, 'error', 'already_set'); end if;
  return jsonb_build_object('ok', true);
end $fn$;
revoke all on function public.opd_doctor_leave_register(text) from public, authenticated;
grant execute on function public.opd_doctor_leave_register(text) to anon;
