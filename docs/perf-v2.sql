-- تقييم الأداء الإصدار 2 (12 ديسمبر 2026) — المرحلة 1. إضافة فقط وقابل لإعادة التشغيل.
-- المرجع: «مسودة - سياسة تقييم الأداء في العيادات الخارجية - الإصدار 2» (درايف العيادات > ILOS > 01_DRAFT).
-- ما يتغيّر في الموجود:
--   * opd_perf_reports: عمود cycle_year (محسوب من التاريخ) وأعمدة فاضية للمرحلة 3 (التقرير الآلي والإلغاء).
--   * opd_perf_report_submit: يمنع كتابة تقرير على النفس، ويقبل بنود الإصدار 2 من الجدول إلى جانب البنود القديمة.
-- كل شيء جديد يعمل في وضع التجربة (opd_perf_cycles.live = false): يظهر للمدير فقط. «تفعيل للجميع» يقلبه المدير.

-- ===== 1. الدورة =====
create table if not exists public.opd_perf_cycles (
  year integer primary key check (year between 2024 and 2100),
  starts_on date not null,
  ends_on date not null,
  base numeric(3,2) not null default 3,
  min_score numeric(3,2) not null default 1,
  max_score numeric(3,2) not null default 5,
  curve jsonb not null default '{"exceptional":10,"exceeded":15,"achieved":60,"partial":10,"below":5}',
  live boolean not null default false,          -- false = تجربة: النموذج الجديد للمدير فقط
  live_at timestamptz,
  closed_at timestamptz,
  created_at timestamptz not null default now()
);
insert into public.opd_perf_cycles (year, starts_on, ends_on) values (2027, '2026-12-01', '2027-11-30')
on conflict (year) do nothing;

-- ===== 2. الجدارات وأوزانها =====
create table if not exists public.opd_perf_competencies (
  cycle_year integer not null references public.opd_perf_cycles(year),
  model text not null check (model in ('staff', 'leader')),
  key text not null,
  name text not null,
  weight numeric(5,2) not null check (weight > 0),
  sort integer not null default 0,
  primary key (cycle_year, model, key)
);
insert into public.opd_perf_competencies (cycle_year, model, key, name, weight, sort) values
  (2027, 'staff', 'results', 'التركيز على النتائج والجودة', 34, 1),
  (2027, 'staff', 'team', 'العمل الجماعي والتواصل', 33, 2),
  (2027, 'staff', 'prof', 'الاحترافية', 33, 3),
  (2027, 'leader', 'innovation', 'الابتكار والمرونة', 12, 1),
  (2027, 'leader', 'results', 'التركيز على النتائج والجودة', 12, 2),
  (2027, 'leader', 'team', 'العمل الجماعي والتواصل', 12, 3),
  (2027, 'leader', 'prof', 'الاحترافية', 12, 4),
  (2027, 'leader', 'strategic', 'التركيز الاستراتيجي', 13, 5),
  (2027, 'leader', 'performance', 'الأداء هو المحرك', 13, 6),
  (2027, 'leader', 'leadership', 'القيادة المؤثرة', 13, 7),
  (2027, 'leader', 'fairness', 'المرونة العادلة', 13, 8)
on conflict (cycle_year, model, key) do nothing;

-- ===== 3. البنود =====
-- comp_staff: الجدارة في نموذج الموظفين. comp_leader: في نموذج القيادات (فاضي = نفس comp_staff).
-- sign: '+' إيجابي، '-' سلبي، '±' يصلح للنوعين (أخرى والبنود القديمة). value: القيمة لكل اختيار.
-- auto: يُحتسب آلياً (لا يظهر في نموذج الكتابة). attendance: بند حضور، لا يُحتسب في شهر إجازة 15 يوماً فأكثر.
-- legacy: بند من نموذج 2026، يبقى لاحتساب التقارير المكتوبة به ولا يظهر في النموذج الجديد.
create table if not exists public.opd_perf_items (
  id serial primary key,
  cycle_year integer not null references public.opd_perf_cycles(year),
  text text not null,
  comp_staff text,
  comp_leader text,
  sign text not null check (sign in ('+', '-', '±')),
  value numeric(4,2) not null default 0.25 check (value > 0 and value <= 2),
  applies_to text not null default 'all' check (applies_to in ('all', 'supervisor')),
  auto boolean not null default false,
  attendance boolean not null default false,
  legacy boolean not null default false,
  active boolean not null default true,
  sort integer not null default 0,
  unique (cycle_year, text)
);

insert into public.opd_perf_items (cycle_year, text, comp_staff, comp_leader, sign, value, applies_to, auto, attendance, legacy, sort) values
  -- 6.1 التركيز على النتائج والجودة
  (2027, 'إنجاز جميع مهامه الدورية في وقتها خلال الشهر', 'results', null, '+', 0.25, 'all', true, false, false, 101),
  (2027, 'مبادرة تحسين معتمدة', 'results', null, '+', 0.25, 'all', true, false, false, 102),
  (2027, 'تحقيق مستهدف فرصة تحسين بعد 60 يوماً', 'results', null, '+', 0.25, 'all', true, false, false, 103),
  (2027, 'كتابة إجراء أو شرح عمل مبسط معتمد ووضعه في منطقة العمل', 'results', null, '+', 0.25, 'all', true, false, false, 104),
  (2027, 'إشادة أو شكر موثق من مراجع', 'results', null, '+', 0.25, 'all', false, false, false, 105),
  (2027, 'شهر كامل بدون حالات مرتجعة بسبب خطأ منه', 'results', null, '+', 0.25, 'all', false, false, false, 106),
  (2027, 'حالة تجربة مريض أو خدمة إلكترونية مسندة له لم تُغلق خلال ورديته دون عذر', 'results', null, '-', 0.25, 'all', false, false, false, 111),
  (2027, 'خطأ موثق في الحجز أو إدخال البيانات ترتب عليه أثر على المراجع', 'results', null, '-', 0.25, 'all', false, false, false, 112),
  (2027, 'تقرير عدم التزام مثبت عليه بمعيار من معايير المنصة', 'results', null, '-', 0.25, 'all', false, false, false, 113),
  (2027, 'عدم الالتزام بتعميم أو توجيه بعد نشره في قروب العمل أو المنصة', 'results', null, '-', 0.25, 'all', false, false, false, 114),
  (2027, 'أخرى: التركيز على النتائج والجودة', 'results', null, '±', 0.25, 'all', false, false, false, 119),
  -- 6.2 العمل الجماعي والتواصل
  (2027, 'تغطية زميل أو عيادة أو وردية بدون اعتراض', 'team', null, '+', 0.25, 'all', false, false, false, 201),
  (2027, 'مهمة إضافية موثقة ومعتمدة', 'team', null, '+', 0.25, 'all', false, false, false, 202),
  (2027, 'تدريب موظف جديد أو متدرب', 'team', null, '+', 0.25, 'all', false, false, false, 203),
  (2027, 'محاضرة داخلية يقدمها للفريق', 'team', null, '+', 0.25, 'all', true, false, false, 204),
  (2027, 'دعم قسم آخر بطلب موثق', 'team', null, '+', 0.25, 'all', false, false, false, 205),
  (2027, 'أفضل تحسين في الربع', 'team', null, '+', 0.25, 'all', false, false, false, 206),
  (2027, 'رفض تغطية بدون عذر مقبول', 'team', null, '-', 0.25, 'all', false, false, false, 211),
  (2027, 'عدم تسليم الوردية أو عدم نقل معلومة ضرورية لزميل الوردية التالية', 'team', null, '-', 0.25, 'all', false, false, false, 212),
  (2027, 'عدم الرد على طلب دعم من زميل أو قسم آخر في وقت العمل', 'team', null, '-', 0.25, 'all', false, false, false, 213),
  (2027, 'تعامل غير لائق مع زميل موثق', 'team', null, '-', 0.25, 'all', false, false, false, 214),
  (2027, 'أخرى: العمل الجماعي والتواصل', 'team', null, '±', 0.25, 'all', false, false, false, 219),
  -- 6.3 الاحترافية
  (2027, 'بقاء وقت إضافي بمبادرة منه لإنهاء عمل، بتوثيق المشرف', 'prof', null, '+', 0.25, 'all', false, false, false, 301),
  (2027, 'شهر كامل بلا تأخير ولا استئذان ولا خروج مبكر', 'prof', null, '+', 0.25, 'all', true, false, false, 302),
  (2027, 'دورة أو محاضرة موثقة', 'prof', null, '+', 0.25, 'all', true, false, false, 303),
  (2027, 'تجديد الشهادات الإلزامية قبل انتهائها', 'prof', null, '+', 0.25, 'all', false, false, false, 304),
  (2027, 'إكمال خطة التطوير الفردية في موعدها', 'prof', null, '+', 0.25, 'all', true, false, false, 305),
  (2027, 'مهمة دورية متأخرة عن موعدها', 'prof', null, '-', 0.25, 'all', true, false, false, 311),
  (2027, 'تأخير مسجل', 'prof', null, '-', 0.25, 'all', false, true, false, 312),
  (2027, 'استئذان', 'prof', null, '-', 0.25, 'all', false, true, false, 313),
  (2027, 'خروج بدون إذن أو قبل نهاية الوردية أو بدون توقيع انصراف', 'prof', null, '-', 0.50, 'all', false, true, false, 314),
  (2027, 'سلوك غير لائق مع مراجع مثبت، أو انتهاء شهادة إلزامية دون تجديد', 'prof', null, '-', 0.25, 'all', false, false, false, 315),
  (2027, 'أخرى: الاحترافية', 'prof', null, '±', 0.25, 'all', false, false, false, 319),
  -- 6.4 المشرفون ومن لهم نموذج القيادات
  (2027, 'إغلاق جميع حالات ورديته خلالها لمدة شهر', 'results', 'performance', '+', 0.25, 'supervisor', true, false, false, 401),
  (2027, 'إعادة توزيع العمل وقت النقص دون تعطل الخدمة', 'team', 'fairness', '+', 0.25, 'supervisor', false, false, false, 402),
  (2027, 'تطوير فرد من الفريق بخطة موثقة', 'team', 'leadership', '+', 0.25, 'supervisor', false, false, false, 403),
  (2027, 'تحسن مؤشر ورديته بعد فرصة تحسين قادها', 'results', 'innovation', '+', 0.25, 'supervisor', false, false, false, 404),
  (2027, 'حالة متأخرة في ورديته لم يكتب عنها تقريراً على المسؤول', 'prof', 'performance', '-', 0.25, 'supervisor', false, false, false, 411),
  (2027, 'عدم كتابة أي تقرير داخلي عن فريقه لمدة 60 يوماً', 'prof', 'leadership', '-', 0.25, 'supervisor', true, false, false, 412),
  (2027, 'تصعيد متأخر لحالة تتطلب تدخل المدير', 'results', 'performance', '-', 0.25, 'supervisor', false, false, false, 413),
  (2027, 'أخرى: القيادة', null, 'leadership', '±', 0.25, 'supervisor', false, false, false, 419)
on conflict (cycle_year, text) do nothing;

-- البنود القديمة (نموذج 2026): لاحتساب ما يُكتب بها في الدورة الجديدة بالربط المعتمد
insert into public.opd_perf_items (cycle_year, text, comp_staff, comp_leader, sign, value, attendance, legacy, sort) values
  (2027, 'يتحمل مسؤولية أعماله وقراراته، ولا يلقي اللوم على الآخرين', 'prof', null, '±', 0.25, false, true, 901),
  (2027, 'يفهم دوره، وكيفية ارتباطه بالأهداف العامة لجهة عمله', 'prof', null, '±', 0.25, false, true, 902),
  (2027, 'يفصح عن ما يواجهه من تحديات بشفافية', 'prof', null, '±', 0.25, false, true, 903),
  (2027, 'يساهم في رفع كفاءة الإنفاق وإنجاز المهمة بإنتاجية أكبر بنفس الموارد أو أقل تكلفة', 'prof', null, '±', 0.25, false, true, 904),
  (2027, 'يشارك المعلومات بانفتاح وفق متطلبات العمل', 'team', null, '±', 0.25, false, true, 905),
  (2027, 'يسعى إلى الاستفادة من آراء الآخرين وبناء علاقات داعمة', 'team', null, '±', 0.25, false, true, 906),
  (2027, 'يستجيب لطلبات الدعم والمساندة من الوحدات التنظيمية', 'team', null, '±', 0.25, false, true, 907),
  (2027, 'يستخدم التواصل المكتوب الواضح والفعال', 'team', null, '±', 0.25, false, true, 908),
  (2027, 'يستخدم التواصل الشفهي الواضح والفعال', 'team', null, '±', 0.25, false, true, 909),
  (2027, 'ينصت للآخرين بعناية', 'team', null, '±', 0.25, false, true, 910),
  (2027, 'يستطيع القيام بمهام متعددة وتحديد أولوياتها', 'results', null, '±', 0.25, false, true, 911),
  (2027, 'يمكن الاعتماد عليه، وينفذ مهامه في وقتها بجودة عالية', 'results', null, '±', 0.25, false, true, 912),
  (2027, 'مبادر ويعمل بدون توجيه من رئيسه', 'results', null, '±', 0.25, false, true, 913),
  (2027, 'تأخر عن بداية الدوام', 'prof', null, '±', 0.25, true, true, 914),
  (2027, 'خروج الموظف بدون توقيع استئذان أو بدون إذن', 'prof', null, '±', 0.50, true, true, 915),
  (2027, 'خروج الموظف بدون توقيع انصراف', 'prof', null, '±', 0.50, true, true, 916),
  (2027, 'خروج الموظف قبل نهاية الشفت', 'prof', null, '±', 0.50, true, true, 917),
  (2027, 'لديه الاستعداد لمواجهة تحديات العمل', 'prof', null, '±', 0.25, false, true, 918),
  (2027, 'يتطلع إلى مستوى أعلى من الإنجاز والابتكار', 'results', null, '±', 0.25, false, true, 919),
  (2027, 'يركز على خدمة العملاء عند تنفيذ أعماله', 'results', null, '±', 0.25, false, true, 920),
  (2027, 'يلتزم بمواعيد العمل ويكون متواجداً عند الحاجة إليه', 'prof', null, '±', 0.25, true, true, 921),
  (2027, 'يسعى إلى التعلم وتطوير نفسه باستمرار', 'prof', null, '±', 0.25, false, true, 922),
  (2027, 'يساعد الآخرين على تطوير أنفسهم ومشاركة النصح والاقتراحات', 'team', null, '±', 0.25, false, true, 923),
  (2027, 'مرن وقادر على تنفيذ أعمال هامة في ظروف فيها مخاطرة وعدم يقين', null, 'innovation', '±', 0.25, false, true, 924),
  (2027, 'يدعم ويشجع فريقه على تحقيق أهدافه حتى في الظروف الصعبة', null, 'leadership', '±', 0.25, false, true, 925),
  (2027, 'يفكر بمنطقية وإبداع دون التأثر بتحيزاته الشخصية', null, 'strategic', '±', 0.25, false, true, 926),
  (2027, 'يفوض الصلاحيات ويتابع النتائج', null, 'performance', '±', 0.25, false, true, 927),
  (2027, 'يوفر ويدعم فرص تطوير المرؤوسين', null, 'leadership', '±', 0.25, false, true, 928),
  (2027, 'أخرى: حس المسؤولية', 'prof', null, '±', 0.25, false, true, 931),
  (2027, 'أخرى: التعاون', 'team', null, '±', 0.25, false, true, 932),
  (2027, 'أخرى: التواصل', 'team', null, '±', 0.25, false, true, 933),
  (2027, 'أخرى: تحقق النتائج', 'results', null, '±', 0.25, false, true, 934),
  (2027, 'أخرى: الالتزام الوظيفي', 'prof', null, '±', 0.25, false, true, 935),
  (2027, 'أخرى: التطوير والتعلم', 'prof', null, '±', 0.25, false, true, 936),
  (2027, 'أخرى: التطوير', 'results', null, '±', 0.25, false, true, 937),
  (2027, 'أخرى: التعلم', 'prof', null, '±', 0.25, false, true, 938)
on conflict (cycle_year, text) do nothing;

-- ===== 4. إعداد الموظف في الدورة =====
create table if not exists public.opd_perf_staff_cycle (
  staff_id uuid not null references public.opd_team(id) on delete cascade,
  year integer not null references public.opd_perf_cycles(year),
  category text not null default 'clinics' check (category in ('clinics', 'eye', 'supervisor')),
  model text not null default 'staff' check (model in ('staff', 'leader')),
  guide_ack_at timestamptz,
  updated_at timestamptz not null default now(),
  primary key (staff_id, year)
);

-- ===== 5. أعمدة جديدة في التقارير =====
alter table public.opd_perf_reports add column if not exists cycle_year integer
  generated always as ((extract(year from (report_date + interval '1 month')))::integer) stored;
-- للمرحلة 3 (التقرير الآلي والتبرير والإلغاء): تبقى فاضية الآن
alter table public.opd_perf_reports add column if not exists auto boolean not null default false;
alter table public.opd_perf_reports add column if not exists ref_type text;
alter table public.opd_perf_reports add column if not exists ref_id text;
alter table public.opd_perf_reports add column if not exists cancelled_at timestamptz;
alter table public.opd_perf_reports add column if not exists cancelled_by uuid;
alter table public.opd_perf_reports add column if not exists cancel_reason text check (cancel_reason is null or length(cancel_reason) <= 500);
create index if not exists opd_perf_reports_author on public.opd_perf_reports(author, report_date);

alter table public.opd_perf_cycles enable row level security;
alter table public.opd_perf_competencies enable row level security;
alter table public.opd_perf_items enable row level security;
alter table public.opd_perf_staff_cycle enable row level security;
revoke all on table public.opd_perf_cycles, public.opd_perf_competencies, public.opd_perf_items, public.opd_perf_staff_cycle from public, anon, authenticated;

-- ===== 6. صلاحية الاطلاع على دليل التقييم (perf_guide) =====
do $$
declare d text;
begin
  select pg_get_constraintdef(c.oid) into d from pg_constraint c
  where c.conname = 'opd_user_perms_perm_check' and c.conrelid = 'public.opd_user_perms'::regclass;
  if d is not null and position('perf_guide' in d) = 0 and position(']' in d) > 0 then
    execute 'alter table public.opd_user_perms drop constraint opd_user_perms_perm_check';
    execute 'alter table public.opd_user_perms add constraint opd_user_perms_perm_check ' || replace(d, ']', ', ''perf_guide''::text]');
  end if;
end $$;

-- ===== 7. الدوال =====
-- الدورة التي يقع فيها تاريخ (ديسمبر يدخل في السنة التالية)
create or replace function public.opd_perf_cycle_of(p_date date) returns integer
language sql immutable set search_path = '' as $fn$
  select (extract(year from (p_date + interval '1 month')))::integer;
$fn$;

-- هل الكاتب يكتب على نفسه؟ (الحساب المربوط بسجل الموظف أو نفس الرقم الوظيفي)
create or replace function public.opd_perf_is_self(p_staff uuid) returns boolean
language sql stable security definer set search_path = '' as $fn$
  select exists (
    select 1 from public.opd_team t
    left join public.opd_appt_members m on m.user_id = auth.uid()
    where t.id = p_staff
      and (t.user_id = auth.uid()
           or (t.employee_no is not null and m.employee_no is not null
               and public.opd_team_norm(t.employee_no) = public.opd_team_norm(m.employee_no))));
$fn$;

-- رفع تقرير داخلي: نفس الدالة السابقة + منع الكتابة على النفس + قبول بنود الإصدار 2 من الجدول
create or replace function public.opd_perf_report_submit(p_staff uuid, p_kind text, p_date date, p_items text[], p_notes text)
returns uuid language plpgsql security definer set search_path = '' as $fn$
declare
  v_id uuid;
  v_allowed text[] := array[
    'يتحمل مسؤولية أعماله وقراراته، ولا يلقي اللوم على الآخرين',
    'يفهم دوره، وكيفية ارتباطه بالأهداف العامة لجهة عمله',
    'يفصح عن ما يواجهه من تحديات بشفافية',
    'يساهم في رفع كفاءة الإنفاق وإنجاز المهمة بإنتاجية أكبر بنفس الموارد أو أقل تكلفة',
    'يشارك المعلومات بانفتاح وفق متطلبات العمل',
    'يسعى إلى الاستفادة من آراء الآخرين وبناء علاقات داعمة',
    'يستجيب لطلبات الدعم والمساندة من الوحدات التنظيمية',
    'يستخدم التواصل المكتوب الواضح والفعال',
    'يستخدم التواصل الشفهي الواضح والفعال',
    'ينصت للآخرين بعناية',
    'يستطيع القيام بمهام متعددة وتحديد أولوياتها',
    'يمكن الاعتماد عليه، وينفذ مهامه في وقتها بجودة عالية',
    'مبادر ويعمل بدون توجيه من رئيسه',
    'تأخر عن بداية الدوام',
    'خروج الموظف بدون توقيع استئذان أو بدون إذن',
    'خروج الموظف بدون توقيع انصراف',
    'خروج الموظف قبل نهاية الشفت',
    'لديه الاستعداد لمواجهة تحديات العمل',
    'يتطلع إلى مستوى أعلى من الإنجاز والابتكار',
    'يركز على خدمة العملاء عند تنفيذ أعماله',
    'يلتزم بمواعيد العمل ويكون متواجداً عند الحاجة إليه',
    'يسعى إلى التعلم وتطوير نفسه باستمرار',
    'يساعد الآخرين على تطوير أنفسهم ومشاركة النصح والاقتراحات',
    'مرن وقادر على تنفيذ أعمال هامة في ظروف فيها مخاطرة وعدم يقين',
    'يدعم ويشجع فريقه على تحقيق أهدافه حتى في الظروف الصعبة',
    'يفكر بمنطقية وإبداع دون التأثر بتحيزاته الشخصية',
    'يفوض الصلاحيات ويتابع النتائج',
    'يوفر ويدعم فرص تطوير المرؤوسين',
    'أخرى: حس المسؤولية', 'أخرى: التعاون', 'أخرى: التواصل', 'أخرى: تحقق النتائج',
    'أخرى: الالتزام الوظيفي', 'أخرى: التطوير والتعلم', 'أخرى: التطوير', 'أخرى: التعلم', 'أخرى: القيادة'];
  v_new text[];
begin
  if not public.opd_has_perm('perf_report') then raise exception 'Not authorized'; end if;
  if p_kind not in ('positive', 'negative') then raise exception 'نوع التقرير غير صحيح'; end if;
  if p_date is null or p_date > (now() at time zone 'Asia/Riyadh')::date then raise exception 'تاريخ التقرير غير صحيح'; end if;
  if public.opd_perf_is_self(p_staff) then raise exception 'لا يمكن كتابة تقرير داخلي على نفسك.'; end if;
  select coalesce(array_agg(i.text), '{}') into v_new from public.opd_perf_items i
   where i.cycle_year = public.opd_perf_cycle_of(p_date) and i.active and not i.auto and not i.legacy
     and (i.sign = '±' or i.sign = case p_kind when 'positive' then '+' else '-' end);
  if p_items is null or cardinality(p_items) = 0 or not (p_items <@ (v_allowed || v_new)) then
    raise exception 'اختر بنداً واحداً على الأقل من القائمة';
  end if;
  if not exists (select 1 from public.opd_team t where t.id = p_staff and t.active) then raise exception 'الموظف غير موجود'; end if;
  insert into public.opd_perf_reports(staff_id, kind, report_date, items, notes, author, author_name)
  values (p_staff, p_kind, p_date, p_items, nullif(btrim(coalesce(p_notes, '')), ''), auth.uid(),
          (select m.full_name from public.opd_appt_members m where m.user_id = auth.uid()))
  returning id into v_id;
  return v_id;
end $fn$;

-- نموذج الكتابة: هل يُعرض النموذج الجديد؟ (للكاتب: فقط بعد التفعيل؛ للمدير: دائماً للمعاينة)
create or replace function public.opd_perf_form() returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare c public.opd_perf_cycles; v_admin boolean := public.opd_kpi_is_admin();
begin
  if not public.opd_has_perm('perf_report') then raise exception 'Not authorized'; end if;
  select * into c from public.opd_perf_cycles where year = public.opd_perf_cycle_of((now() at time zone 'Asia/Riyadh')::date);
  if c.year is null or not (c.live or v_admin) then return jsonb_build_object('v2', false); end if;
  return jsonb_build_object('v2', true, 'live', c.live, 'year', c.year,
    'competencies', (select jsonb_agg(jsonb_build_object('key', k.key, 'name', k.name) order by k.sort)
                     from public.opd_perf_competencies k where k.cycle_year = c.year and k.model = 'staff'),
    'items', (select jsonb_agg(jsonb_build_object('text', i.text, 'comp', coalesce(i.comp_staff, 'leader'), 'sign', i.sign,
                                                  'value', i.value, 'supervisor', i.applies_to = 'supervisor') order by i.sort)
              from public.opd_perf_items i where i.cycle_year = c.year and i.active and not i.auto and not i.legacy));
end $fn$;

-- تقاريري المكتوبة: الكاتب يرى ما كتبه هو فقط، للقراءة، بدون درجات ولا تقارير غيره. يعمل بعد التفعيل (والمدير دائماً)
create or replace function public.opd_perf_my_written(p_year integer default null)
returns table(id uuid, staff_name text, kind text, report_date date, items text[], notes text, created_at timestamptz)
language plpgsql stable security definer set search_path = '' as $fn$
declare v_year integer := coalesce(p_year, public.opd_perf_cycle_of((now() at time zone 'Asia/Riyadh')::date));
begin
  if not public.opd_has_perm('perf_report') then raise exception 'Not authorized'; end if;
  if not public.opd_kpi_is_admin() and not exists (select 1 from public.opd_perf_cycles c where c.year = v_year and c.live) then
    return;
  end if;
  return query select r.id, t.name, r.kind, r.report_date, r.items, r.notes, r.created_at
    from public.opd_perf_reports r join public.opd_team t on t.id = r.staff_id
   where r.author = auth.uid() and r.cycle_year = v_year and r.cancelled_at is null
   order by r.report_date desc, r.created_at desc limit 500;
end $fn$;

-- بيانات النموذج الجديد للوحة التقييم: للمدير فقط
create or replace function public.opd_perf_v2_data(p_year integer) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  return jsonb_build_object(
    'cycle', (select to_jsonb(c) from public.opd_perf_cycles c where c.year = p_year),
    'competencies', coalesce((select jsonb_agg(to_jsonb(k) order by k.model, k.sort) from public.opd_perf_competencies k where k.cycle_year = p_year), '[]'),
    'items', coalesce((select jsonb_agg(to_jsonb(i) order by i.sort) from public.opd_perf_items i where i.cycle_year = p_year), '[]'),
    'staff_cycle', coalesce((select jsonb_agg(to_jsonb(s)) from public.opd_perf_staff_cycle s where s.year = p_year), '[]'));
end $fn$;

-- فئة الموظف ونموذجه في الدورة (المدير)
create or replace function public.opd_perf_staff_cycle_set(p_staff uuid, p_year integer, p_category text, p_model text)
returns void language plpgsql security definer set search_path = '' as $fn$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  if p_category not in ('clinics', 'eye', 'supervisor') or p_model not in ('staff', 'leader') then raise exception 'قيمة غير صحيحة'; end if;
  insert into public.opd_perf_staff_cycle(staff_id, year, category, model) values (p_staff, p_year, p_category, p_model)
  on conflict (staff_id, year) do update set category = excluded.category, model = excluded.model, updated_at = now();
end $fn$;

-- تفعيل النموذج الجديد للجميع بعد التجربة (المدير)
create or replace function public.opd_perf_cycle_set_live(p_year integer, p_live boolean)
returns void language plpgsql security definer set search_path = '' as $fn$
begin
  if not public.opd_kpi_is_admin() then raise exception 'Not authorized'; end if;
  update public.opd_perf_cycles set live = coalesce(p_live, false), live_at = case when p_live then now() end where year = p_year;
end $fn$;

-- دليل التقييم: المدير ومن عنده perf_guide (الجدارات والبنود والقواعد فقط، بدون أي درجة أو تقرير)
create or replace function public.opd_perf_guide_data(p_year integer default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare v_year integer := coalesce(p_year, public.opd_perf_cycle_of((now() at time zone 'Asia/Riyadh')::date));
begin
  if not public.opd_has_perm('perf_guide') then raise exception 'Not authorized'; end if;
  return jsonb_build_object(
    'cycle', (select jsonb_build_object('year', c.year, 'starts_on', c.starts_on, 'ends_on', c.ends_on, 'base', c.base,
                                        'min', c.min_score, 'max', c.max_score, 'curve', c.curve, 'live', c.live)
              from public.opd_perf_cycles c where c.year = v_year),
    'competencies', coalesce((select jsonb_agg(jsonb_build_object('model', k.model, 'key', k.key, 'name', k.name, 'weight', k.weight) order by k.model, k.sort)
                              from public.opd_perf_competencies k where k.cycle_year = v_year), '[]'),
    'items', coalesce((select jsonb_agg(jsonb_build_object('text', i.text, 'comp_staff', i.comp_staff, 'comp_leader', i.comp_leader, 'sign', i.sign,
                                                           'value', i.value, 'applies_to', i.applies_to, 'auto', i.auto, 'attendance', i.attendance, 'legacy', i.legacy) order by i.sort)
                       from public.opd_perf_items i where i.cycle_year = v_year and i.active), '[]'));
end $fn$;

do $$
declare f text;
begin
  foreach f in array array['opd_perf_is_self(uuid)', 'opd_perf_report_submit(uuid,text,date,text[],text)', 'opd_perf_form()',
    'opd_perf_my_written(integer)', 'opd_perf_v2_data(integer)', 'opd_perf_staff_cycle_set(uuid,integer,text,text)',
    'opd_perf_cycle_set_live(integer,boolean)', 'opd_perf_guide_data(integer)'] loop
    execute 'revoke all on function public.' || f || ' from public, anon';
    execute 'grant execute on function public.' || f || ' to authenticated';
  end loop;
end $$;
