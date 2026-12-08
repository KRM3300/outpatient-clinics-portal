-- بوابة المتدرب — 8 ديسمبر 2026
-- فترة التدريب (يختارها المتدرب ويعتمدها المدير)، مقدمة وأسئلة شائعة أول دخول، مقترحات، حضور وانصراف مع التحقق من الموقع،
-- وتقييم المتدرب (المدير فقط). إضافات فقط: جداول ودوال جديدة، بدون تعديل جداول قائمة.
-- الموقع: لا يُحفظ الموقع نفسه، فقط «داخل المستشفى / خارجه» والمسافة التقريبية بالمتر.

create table if not exists public.opd_trainee_terms (
  user_id uuid primary key references auth.users(id) on delete cascade,
  start_date date not null,
  end_date date not null,
  approved boolean not null default false,
  approved_by uuid,
  approved_at timestamptz,
  intro_ack_at timestamptz,
  suspended_at timestamptz,
  updated_at timestamptz not null default now(),
  check (end_date >= start_date and end_date - start_date <= 366)
);

-- محتوى المقدمة والأسئلة الشائعة (يعدّله المدير)
create table if not exists public.opd_trainee_content (
  id int primary key default 1 check (id = 1),
  intro text not null default '',
  faq jsonb not null default '[]'::jsonb check (jsonb_typeof(faq) = 'array'),
  updated_at timestamptz not null default now()
);

create table if not exists public.opd_trainee_suggestions (
  id bigserial primary key,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  body text not null check (char_length(btrim(body)) between 5 and 1500),
  admin_seen boolean not null default false,
  admin_reply text check (admin_reply is null or char_length(admin_reply) <= 500),
  created_at timestamptz not null default now()
);

create table if not exists public.opd_trainee_attendance (
  id bigserial primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('in', 'out')),
  at timestamptz not null default now(),
  inside boolean,              -- null = ما سمح بالموقع
  distance_m int,
  day date not null default (now() at time zone 'Asia/Riyadh')::date
);
create index if not exists opd_trainee_attendance_user_day on public.opd_trainee_attendance(user_id, day);

create table if not exists public.opd_trainee_evals (
  user_id uuid primary key references auth.users(id) on delete cascade,
  scores jsonb not null check (jsonb_typeof(scores) = 'object'),
  strengths text check (strengths is null or char_length(strengths) <= 1000),
  improve text check (improve is null or char_length(improve) <= 1000),
  recommendation text check (recommendation is null or char_length(recommendation) <= 500),
  evaluated_by uuid,
  evaluated_at timestamptz not null default now()
);

alter table public.opd_trainee_terms enable row level security;
alter table public.opd_trainee_content enable row level security;
alter table public.opd_trainee_suggestions enable row level security;
alter table public.opd_trainee_attendance enable row level security;
alter table public.opd_trainee_evals enable row level security;
revoke all on public.opd_trainee_terms, public.opd_trainee_content, public.opd_trainee_suggestions,
  public.opd_trainee_attendance, public.opd_trainee_evals from anon;
grant select on public.opd_trainee_terms, public.opd_trainee_attendance to authenticated;
grant select on public.opd_trainee_content to authenticated;
grant select, insert on public.opd_trainee_suggestions to authenticated;
grant usage on sequence public.opd_trainee_suggestions_id_seq to authenticated;
grant select on public.opd_trainee_evals to authenticated;

drop policy if exists trainee_terms_read on public.opd_trainee_terms;
create policy trainee_terms_read on public.opd_trainee_terms for select to authenticated
  using (user_id = auth.uid() or public.opd_kpi_is_admin());
drop policy if exists trainee_content_read on public.opd_trainee_content;
create policy trainee_content_read on public.opd_trainee_content for select to authenticated using (true);
drop policy if exists trainee_sugg_read on public.opd_trainee_suggestions;
create policy trainee_sugg_read on public.opd_trainee_suggestions for select to authenticated
  using (user_id = auth.uid() or public.opd_kpi_is_admin());
drop policy if exists trainee_sugg_insert on public.opd_trainee_suggestions;
create policy trainee_sugg_insert on public.opd_trainee_suggestions for insert to authenticated
  with check (user_id = auth.uid() and exists (select 1 from public.opd_appt_members m
    where m.user_id = auth.uid() and m.status = 'approved' and m.job_title = 'trainee'));
drop policy if exists trainee_att_read on public.opd_trainee_attendance;
create policy trainee_att_read on public.opd_trainee_attendance for select to authenticated
  using (user_id = auth.uid() or public.opd_kpi_is_admin());
-- التقييم للمدير فقط (المتدرب ما يشوفه)
drop policy if exists trainee_eval_read on public.opd_trainee_evals;
create policy trainee_eval_read on public.opd_trainee_evals for select to authenticated using (public.opd_kpi_is_admin());

-- ===== المتدرب =====
-- فترة التدريب: المتدرب يحددها (قبل الاعتماد فقط)، والمدير يعدّلها ويعتمدها
create or replace function public.opd_trainee_set_period(p_start date, p_end date)
returns void language plpgsql security definer set search_path = public as $$
declare t public.opd_trainee_terms;
begin
  if auth.uid() is null then raise exception 'يجب تسجيل الدخول'; end if;
  if not exists (select 1 from public.opd_appt_members where user_id = auth.uid() and job_title = 'trainee') then
    raise exception 'فترة التدريب للمتدربين فقط'; end if;
  if p_start is null or p_end is null or p_end < p_start then raise exception 'تاريخ النهاية لازم يكون بعد البداية'; end if;
  if p_end - p_start > 366 then raise exception 'فترة التدريب أطول من سنة'; end if;
  select * into t from public.opd_trainee_terms where user_id = auth.uid();
  if found and t.approved then raise exception 'الفترة معتمدة، أي تعديل يكون من المدير'; end if;
  insert into public.opd_trainee_terms (user_id, start_date, end_date) values (auth.uid(), p_start, p_end)
  on conflict (user_id) do update set start_date = excluded.start_date, end_date = excluded.end_date, updated_at = now();
end $$;
grant execute on function public.opd_trainee_set_period(date, date) to authenticated;

create or replace function public.opd_trainee_ack()
returns void language sql security definer set search_path = public as $$
  update public.opd_trainee_terms set intro_ack_at = coalesce(intro_ack_at, now()) where user_id = auth.uid();
$$;
grant execute on function public.opd_trainee_ack() to authenticated;

-- حالة المتدرب للصفحة الرئيسية: هل يحتاج يشوف المقدمة
create or replace function public.opd_trainee_me()
returns jsonb language sql stable security definer set search_path = public as $$
  select jsonb_build_object(
    'trainee', coalesce(m.job_title = 'trainee', false),
    'start', t.start_date, 'end', t.end_date, 'approved', coalesce(t.approved, false),
    'ack', t.intro_ack_at is not null)
  from (select auth.uid() as uid) u
  left join public.opd_appt_members m on m.user_id = u.uid
  left join public.opd_trainee_terms t on t.user_id = u.uid
$$;
grant execute on function public.opd_trainee_me() to authenticated;

-- الحضور والانصراف: الوقت من الخادم، والموقع يُحسب هنا ولا يُحفظ (مستشفى الرس العام، نصف قطر 400 م)
create or replace function public.opd_trainee_punch(p_kind text, p_lat double precision default null, p_lng double precision default null)
returns jsonb language plpgsql security definer set search_path = public as $$
declare d int; ins boolean; t public.opd_trainee_terms; today date := (now() at time zone 'Asia/Riyadh')::date;
begin
  if p_kind not in ('in', 'out') then raise exception 'إجراء غير معروف'; end if;
  if not exists (select 1 from public.opd_appt_members where user_id = auth.uid() and status = 'approved' and job_title = 'trainee') then
    raise exception 'التسجيل للمتدربين المعتمدين فقط'; end if;
  select * into t from public.opd_trainee_terms where user_id = auth.uid();
  if not found or not t.approved then raise exception 'فترة التدريب ما اعتمدت للحين'; end if;
  if today < t.start_date or today > t.end_date then raise exception 'اليوم خارج فترة التدريب'; end if;
  if exists (select 1 from public.opd_trainee_attendance where user_id = auth.uid() and day = today and kind = p_kind) then
    raise exception '%', case p_kind when 'in' then 'سجلت حضورك اليوم' else 'سجلت انصرافك اليوم' end; end if;
  if p_kind = 'out' and not exists (select 1 from public.opd_trainee_attendance where user_id = auth.uid() and day = today and kind = 'in') then
    raise exception 'سجل الحضور أول'; end if;
  if p_lat is not null and p_lng is not null then
    d := round(6371000 * 2 * asin(sqrt(power(sin(radians(p_lat - 25.8827324) / 2), 2)
         + cos(radians(25.8827324)) * cos(radians(p_lat)) * power(sin(radians(p_lng - 43.4838773) / 2), 2))));
    ins := d <= 400;
  end if;
  insert into public.opd_trainee_attendance (user_id, kind, inside, distance_m) values (auth.uid(), p_kind, ins, d);
  return jsonb_build_object('inside', ins, 'distance', d);
end $$;
grant execute on function public.opd_trainee_punch(text, double precision, double precision) to authenticated;

-- ===== المدير =====
create or replace function public.opd_trainee_admin_list()
returns jsonb language plpgsql stable security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  return coalesce((select jsonb_agg(jsonb_build_object(
      'user_id', m.user_id, 'name', m.full_name, 'status', m.status, 'department', m.department, 'created_at', m.created_at,
      'start', t.start_date, 'end', t.end_date, 'approved', coalesce(t.approved, false), 'ack', t.intro_ack_at,
      'days', (select count(distinct a.day) from public.opd_trainee_attendance a where a.user_id = m.user_id and a.kind = 'in'),
      'flags', (select count(*) from public.opd_trainee_attendance a where a.user_id = m.user_id and coalesce(a.inside, false) = false),
      'sugg_new', (select count(*) from public.opd_trainee_suggestions s where s.user_id = m.user_id and not s.admin_seen),
      'evaluated', exists (select 1 from public.opd_trainee_evals e where e.user_id = m.user_id))
    order by m.status = 'approved' desc, t.end_date desc nulls last, m.full_name)
    from public.opd_appt_members m left join public.opd_trainee_terms t on t.user_id = m.user_id
    where m.job_title = 'trainee'), '[]'::jsonb);
end $$;
grant execute on function public.opd_trainee_admin_list() to authenticated;

create or replace function public.opd_trainee_admin_period(p_user uuid, p_start date, p_end date, p_approve boolean)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  if p_start is null or p_end is null or p_end < p_start then raise exception 'تاريخ النهاية لازم يكون بعد البداية'; end if;
  insert into public.opd_trainee_terms (user_id, start_date, end_date, approved, approved_by, approved_at)
  values (p_user, p_start, p_end, p_approve, case when p_approve then auth.uid() end, case when p_approve then now() end)
  on conflict (user_id) do update set start_date = excluded.start_date, end_date = excluded.end_date,
    approved = excluded.approved, approved_by = excluded.approved_by, approved_at = excluded.approved_at,
    suspended_at = null, updated_at = now();
  -- تمديد فترة حساب انتهى: يرجع الحساب معتمد
  if p_approve and p_end >= (now() at time zone 'Asia/Riyadh')::date then
    update public.opd_appt_members set status = 'approved'
    where user_id = p_user and status = 'suspended' and job_title = 'trainee';
  end if;
  insert into public.opd_audit_log (action, target, detail)
  values ('trainee_period', p_user, jsonb_build_object('start', p_start, 'end', p_end, 'approved', p_approve));
end $$;
grant execute on function public.opd_trainee_admin_period(uuid, date, date, boolean) to authenticated;

create or replace function public.opd_trainee_admin_content(p_intro text, p_faq jsonb)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  if char_length(coalesce(p_intro, '')) > 6000 then raise exception 'المقدمة طويلة'; end if;
  if jsonb_typeof(coalesce(p_faq, '[]'::jsonb)) <> 'array' or jsonb_array_length(coalesce(p_faq, '[]'::jsonb)) > 40 then raise exception 'الأسئلة أكثر من 40'; end if;
  insert into public.opd_trainee_content (id, intro, faq, updated_at) values (1, coalesce(p_intro, ''), coalesce(p_faq, '[]'::jsonb), now())
  on conflict (id) do update set intro = excluded.intro, faq = excluded.faq, updated_at = now();
end $$;
grant execute on function public.opd_trainee_admin_content(text, jsonb) to authenticated;

create or replace function public.opd_trainee_admin_seen(p_id bigint, p_reply text default null)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  update public.opd_trainee_suggestions set admin_seen = true,
    admin_reply = coalesce(nullif(btrim(coalesce(p_reply, '')), ''), admin_reply) where id = p_id;
end $$;
grant execute on function public.opd_trainee_admin_seen(bigint, text) to authenticated;

create or replace function public.opd_trainee_admin_eval(p_user uuid, p_scores jsonb, p_strengths text, p_improve text, p_recommendation text)
returns void language plpgsql security definer set search_path = public as $$
begin
  if not public.opd_kpi_is_admin() then raise exception 'not_authorized'; end if;
  insert into public.opd_trainee_evals (user_id, scores, strengths, improve, recommendation, evaluated_by, evaluated_at)
  values (p_user, p_scores, nullif(btrim(p_strengths), ''), nullif(btrim(p_improve), ''), nullif(btrim(p_recommendation), ''), auth.uid(), now())
  on conflict (user_id) do update set scores = excluded.scores, strengths = excluded.strengths, improve = excluded.improve,
    recommendation = excluded.recommendation, evaluated_by = excluded.evaluated_by, evaluated_at = now();
  insert into public.opd_audit_log (action, target, detail) values ('trainee_eval', p_user, '{}'::jsonb);
end $$;
grant execute on function public.opd_trainee_admin_eval(uuid, jsonb, text, text, text) to authenticated;

-- انتهاء فترة التدريب: إيقاف الحساب تلقائياً (يومياً 12:05 ص بتوقيت الرياض)، والمدير يرجّعه بالتمديد
create or replace function public.opd_trainee_expire()
returns int language plpgsql security definer set search_path = public as $$
declare n int;
begin
  with x as (
    update public.opd_appt_members m set status = 'suspended'
    from public.opd_trainee_terms t
    where t.user_id = m.user_id and m.job_title = 'trainee' and m.status = 'approved'
      and t.end_date < (now() at time zone 'Asia/Riyadh')::date
    returning m.user_id)
  update public.opd_trainee_terms t set suspended_at = now() from x where t.user_id = x.user_id;
  get diagnostics n = row_count;
  return n;
end $$;
revoke all on function public.opd_trainee_expire() from public, anon, authenticated;
select cron.unschedule('opd-trainee-expire') where exists (select 1 from cron.job where jobname = 'opd-trainee-expire');
select cron.schedule('opd-trainee-expire', '5 21 * * *', $c$ select public.opd_trainee_expire() $c$);

-- المحتوى الأولي (المدير يعدّله من صفحة المتدرب)
insert into public.opd_trainee_content (id, intro, faq) values (1,
'حياك الله في العيادات الخارجية بمستشفى الرس العام.

العيادات الخارجية نقطة يلتقي فيها شغل أقسام كثيرة: العيادات التخصصية، والمختبر، والأشعة، والصيدلية، والعلاج الطبيعي، والتنسيق الطبي، والخدمة الشاملة، وغيرها. كل قسم له سياساته وإجراءاته، ودورنا نرتب بينهم ونستقبل المراجع ونوجهه للمكان الصح، عشان تكون تجربته واضحة وسهلة.

العمل عندنا يتطور باستمرار، وكثير من التحسينات بدأت من ملاحظة موظف أو متدرب. إذا شفت شي ممكن يصير أسهل أو أسرع أو أوضح للمراجع، اكتبه في «مقترحاتي». نقرأ كل مقترح.

سجّل حضورك أول ما توصل، وانصرافك قبل ما تطلع، من هذي الصفحة.',
'[{"q":"وش أول شي أسويه لما أوصل؟","a":"سجّل حضورك من هذي الصفحة، وبعدها روح لمشرف الفترة يوزعك على مكانك."},
  {"q":"من أسأل إذا ما عرفت أتصرف؟","a":"مشرف الفترة أول، وإذا ما كان موجود فأي موظف عيادات في نفس المكان. لا تعطي المراجع معلومة وأنت مو متأكد منها."},
  {"q":"المراجع يسأل عن خدمة تقدمها جهة ثانية (مختبر، أشعة، صيدلية، تقارير طبية)؟","a":"وجّهه للقسم المختص بلطف، ووضح له المكان. التقارير الطبية من الخدمة الشاملة، وتقارير الجهات الحكومية من اللياقة الطبية."},
  {"q":"المراجع يبي يجدد أو يعدّل أو يلغي موعد؟","a":"وجّهه لصفحة الخدمات الإلكترونية للعيادات الخارجية، أو لموظف العيادات في الاستقبال."},
  {"q":"عندي ملاحظة أو فكرة تحسين؟","a":"اكتبها في «مقترحاتي». حتى الملاحظة الصغيرة مهمة."},
  {"q":"هل أقدر أصور أو أنقل بيانات مراجع؟","a":"لا. بيانات المرضى سرية، وما تنقل ولا تصور ولا ترسل لأي جهة إلا عن طريق الأنظمة المعتمدة."}]'::jsonb)
on conflict (id) do nothing;
