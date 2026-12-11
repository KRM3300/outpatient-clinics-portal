-- ربط طلب الإجازة بسجل الموظف الموجود في الجدول (11 ديسمبر 2026)
-- المشكلة: سجلات الجدول بدون رقم وظيفي، فأول طلب إجازة من الدليل كان يفتح سجلاً جديداً بالاسم الكامل
-- (مثل «عايد سعدي صيفي الحربي» بدل «عايد سعدي الحربي»)، فيبقى اسمه في الجدول وإجازته على سجل ثاني.
-- الحل: إذا ما وُجد الرقم الوظيفي، يُبحث عن سجل جدول واحد فقط غير مربوط بحساب وبدون رقم وظيفي،
-- أول اسم وآخر اسم فيه مثل اسم الحساب، وكل كلمات اسمه موجودة في اسم الحساب. إذا تطابق سجل واحد يُربط به،
-- وإلا يُنشأ سجل جديد كما كان.

create or replace function public.opd_team_name_words(p text) returns text[]
language sql immutable set search_path = public as $$
  select array_remove(regexp_split_to_array(btrim(regexp_replace(replace(replace(coalesce(p, ''), 'عبد ال', 'عبدال'), 'ـ', ''), '\s*\(.*\)', '')), '\s+'), '')
$$;
revoke all on function public.opd_team_name_words(text) from public, anon, authenticated;

create or replace function public.opd_leave_staff_id_(m public.opd_appt_members) returns uuid
language plpgsql security definer set search_path = public as $$
declare v_id uuid; v_owner uuid; v_no text := nullif(public.opd_team_norm(m.employee_no), ''); v_name text := btrim(m.full_name);
        w text[] := public.opd_team_name_words(m.full_name); v_n int;
begin
  perform pg_advisory_xact_lock(hashtext('opd_leave_link|' || m.user_id::text));
  select id into v_id from public.opd_team where user_id = m.user_id;
  if found then return v_id; end if;
  if v_no is null or length(v_no) < 4 then raise exception 'أكمل رقمك الوظيفي أولاً.'; end if;
  select id, user_id into v_id, v_owner from public.opd_team where employee_no = v_no;
  if found then
    if v_owner is not null and v_owner <> m.user_id then
      raise exception 'رقمك الوظيفي مرتبط بحساب آخر. تواصل مع مدير العيادات الخارجية.';
    end if;
    update public.opd_team set user_id = m.user_id where id = v_id;
    return v_id;
  end if;
  -- سجل الجدول نفسه بالاسم المختصر (تطابق واحد فقط)
  if array_length(w, 1) >= 2 then
    select count(*), (array_agg(t.id))[1] into v_n, v_id
    from public.opd_team t, lateral (select public.opd_team_name_words(t.name) tw) x
    where t.user_id is null and t.employee_no is null and coalesce(t.active, true) and not coalesce(t.auto_created, false)
      and array_length(x.tw, 1) >= 2
      and x.tw[1] = w[1] and x.tw[array_length(x.tw, 1)] = w[array_length(w, 1)]
      and x.tw <@ w;
    if v_n = 1 then
      update public.opd_team set user_id = m.user_id, employee_no = v_no where id = v_id;
      return v_id;
    end if;
  end if;
  if exists (select 1 from public.opd_team where name = v_name) then v_name := v_name || ' (' || v_no || ')'; end if;
  insert into public.opd_team (name, employee_no, user_id, auto_created) values (v_name, v_no, m.user_id, true) returning id into v_id;
  return v_id;
end $$;
revoke all on function public.opd_leave_staff_id_(public.opd_appt_members) from public, anon, authenticated;

-- فحص: لكل سجل أنشأه الدليل، هل كان سيرتبط بسجل الجدول؟ (قراءة فقط)
-- select a.name, b.name from opd_team a join opd_team b on not b.auto_created and b.id <> a.id
--  and public.opd_team_name_words(b.name) <@ public.opd_team_name_words(a.name) where a.auto_created;
