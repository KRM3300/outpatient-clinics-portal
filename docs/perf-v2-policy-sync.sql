-- مطابقة المنصة مع «سياسة تقييم الأداء الإصدار 2» بتحديث 12-12-2026 (البنود 3 و5 و6.4 و7 و19).
-- المرجع الوحيد: https://docs.google.com/document/d/1E_20XNDdBH2AgEzuaWQ648HcefXcf7gPP1fS6iRre0w/edit
-- قابل لإعادة التشغيل.

-- 1) مرجع السياسة وتاريخ آخر تحديث لها (يظهر في صفحة الدليل)، وبداية احتساب التقارير الآلية بعد شهر التجربة (البند 7.9)
alter table public.opd_perf_cycles add column if not exists policy_url text;
alter table public.opd_perf_cycles add column if not exists policy_updated_on date;
alter table public.opd_perf_cycles add column if not exists auto_reports_count_from date;  -- فاضي = التقارير الآلية للمدير فقط ولا تُحتسب
update public.opd_perf_cycles
   set policy_url = 'https://docs.google.com/document/d/1E_20XNDdBH2AgEzuaWQ648HcefXcf7gPP1fS6iRre0w/edit',
       policy_updated_on = '2026-12-12'
 where year = 2027;

-- 2) البند 6.4: الربط حسب نموذج الموظف في موارد (عمود «موظفين» وعمود «قيادات» كما في الجدول)
update public.opd_perf_items set comp_staff = 'results', comp_leader = 'performance' where cycle_year = 2027 and text = 'إغلاق جميع حالات ورديته خلالها لمدة شهر';
update public.opd_perf_items set comp_staff = 'team', comp_leader = 'fairness' where cycle_year = 2027 and text = 'إعادة توزيع العمل وقت النقص دون تعطل الخدمة';
update public.opd_perf_items set comp_staff = 'team', comp_leader = 'leadership' where cycle_year = 2027 and text = 'تطوير فرد من الفريق بخطة موثقة';
update public.opd_perf_items set comp_staff = 'results', comp_leader = 'strategic' where cycle_year = 2027 and text = 'تحسن مؤشر ورديته بعد فرصة تحسين قادها';
update public.opd_perf_items set comp_staff = 'prof', comp_leader = 'leadership' where cycle_year = 2027 and text = 'حالة متأخرة في ورديته لم يكتب عنها تقريراً على المسؤول';
update public.opd_perf_items set comp_staff = 'prof', comp_leader = 'leadership' where cycle_year = 2027 and text = 'عدم كتابة أي تقرير داخلي عن فريقه لمدة 60 يوماً';
update public.opd_perf_items set comp_staff = 'prof', comp_leader = 'performance' where cycle_year = 2027 and text = 'تصعيد متأخر لحالة تتطلب تدخل المدير';

-- البند 5 و9.4: المبادرات وفرص التحسين لنموذج «قيادات» على «الابتكار والمرونة»
update public.opd_perf_items set comp_leader = 'innovation'
 where cycle_year = 2027 and text in ('مبادرة تحسين معتمدة', 'تحقيق مستهدف فرصة تحسين بعد 60 يوماً');

-- البند 6.3: نص البند كما في السياسة
update public.opd_perf_items set text = 'مهمة دورية لم تُنجز في وقتها'
 where cycle_year = 2027 and text = 'مهمة دورية متأخرة عن موعدها'
   and not exists (select 1 from public.opd_perf_items where cycle_year = 2027 and text = 'مهمة دورية لم تُنجز في وقتها');

-- 3) البند 7.3: كل مهمة دورية تُحتسب في التقييم افتراضياً (المدير وحده يزيلها؛ الجداول للمدير فقط)
alter table public.opd_task_series alter column counts_in_eval set default true;

-- البند 7.2: المهمة الدورية لموظف واحد بالاسم: حساب معتمد في المنصة، لا وردية ولا مجموعة
create or replace function public.opd_task_series_check() returns trigger
language plpgsql security definer set search_path = public as $fn$
begin
  if not exists (select 1 from public.opd_appt_members m where m.user_id = new.assignee and m.status = 'approved') then
    raise exception 'المهمة الدورية تُسند لموظف واحد بالاسم بحساب معتمد في المنصة';
  end if;
  new.updated_at := now();
  return new;
end $fn$;
drop trigger if exists opd_task_series_check on public.opd_task_series;
create trigger opd_task_series_check before insert or update on public.opd_task_series
  for each row execute function public.opd_task_series_check();

-- صفحة الدليل: ترجع مرجع السياسة وتاريخها
create or replace function public.opd_perf_guide_data(p_year integer default null) returns jsonb
language plpgsql stable security definer set search_path = '' as $fn$
declare v_year integer := coalesce(p_year, public.opd_perf_cycle_of((now() at time zone 'Asia/Riyadh')::date));
begin
  if not public.opd_has_perm('perf_guide') then raise exception 'Not authorized'; end if;
  return jsonb_build_object(
    'cycle', (select jsonb_build_object('year', c.year, 'starts_on', c.starts_on, 'ends_on', c.ends_on, 'base', c.base,
                                        'min', c.min_score, 'max', c.max_score, 'curve', c.curve, 'live', c.live,
                                        'policy_url', c.policy_url, 'policy_updated_on', c.policy_updated_on,
                                        'auto_reports_count_from', c.auto_reports_count_from)
              from public.opd_perf_cycles c where c.year = v_year),
    'competencies', coalesce((select jsonb_agg(jsonb_build_object('model', k.model, 'key', k.key, 'name', k.name, 'weight', k.weight) order by k.model, k.sort)
                              from public.opd_perf_competencies k where k.cycle_year = v_year), '[]'),
    'items', coalesce((select jsonb_agg(jsonb_build_object('text', i.text, 'comp_staff', i.comp_staff, 'comp_leader', i.comp_leader, 'sign', i.sign,
                                                           'value', i.value, 'applies_to', i.applies_to, 'auto', i.auto, 'attendance', i.attendance, 'legacy', i.legacy) order by i.sort)
                       from public.opd_perf_items i where i.cycle_year = v_year and i.active), '[]'));
end $fn$;
