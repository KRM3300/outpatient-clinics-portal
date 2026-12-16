-- المرجع المخالف في تقرير عدم الالتزام (CR-003، 16-12-2026)
-- يُحفظ مع كل تقرير رمز الإجراء والبند والإصدار وقت الرفع، ولا تتغير القيم التاريخية عند تحديث الإجراءات.
-- UNCOVERED = نوع ملاحظة لا يغطيه إجراء حالياً. القيمة الفارغة = «أخرى» أو نص قديم غير مصنف.
alter table public.opd_nc_reports add column if not exists ref_code text check (char_length(ref_code) <= 30);
alter table public.opd_nc_reports add column if not exists ref_clause text check (char_length(ref_clause) <= 80);
alter table public.opd_nc_reports add column if not exists ref_version text check (char_length(ref_version) <= 10);

-- تعبئة التقارير السابقة من نوع الملاحظة (مرة واحدة)
update public.opd_nc_reports set
  ref_code = case observation_type
    when 'التأخر عن الحضور' then 'OPD-PRO-011'
    when 'عدم حجز موعد متابعة' then 'OPD-PRO-001'
    when 'عدم حجز المراجع المحول على النظام الإلكتروني (الطوارئ أو التنويم)' then 'OPD-PRO-006'
    when 'الخروج قبل انتهاء وقت العمل' then 'UNCOVERED'
    when 'عدم الالتزام بجدول العيادة' then 'OPD-PRO-002'
    when 'مشكلة مع مراجع' then 'UNCOVERED'
    when 'مشكلة مع زميل' then 'UNCOVERED'
    when 'تقصير في العمل' then 'UNCOVERED'
    when 'عدم صرف العلاج خلال مدة الموعد' then 'OPD-PRO-010'
    when 'عدم تحويل المراجع على النظام الإلكتروني والاكتفاء بالتوثيق في الملاحظة الطبية' then 'OPD-PRO-003'
    when 'عدم وجود طلب للتحاليل أو الأشعة على النظام الإلكتروني' then 'OPD-PRO-001'
    when 'تحويل المراجع على النظام الإلكتروني دون توضيح الخطة أو مسار حجز الموعد' then 'OPD-PRO-003'
    when 'عدم تسجيل خروج المراجع من النظام الإلكتروني (الطوارئ أو التنويم)' then 'OPD-PRO-006'
    when 'إضافة فوق الحد (أكثر من 5 في الفترة) دون استثناء معتمد' then 'OPD-PRO-009'
    when 'إضافة خارج وقت الإضافة أو خارج الأسباب المعتمدة' then 'OPD-PRO-009'
    when 'إضافة لإعادة الصرف دون استثناء معتمد' then 'OPD-PRO-010'
    when 'إرجاع المراجع للعيادة أكثر من مرة' then 'OPD-PRO-001'
  end,
  ref_clause = case observation_type
    when 'التأخر عن الحضور' then 'ثانياً/5'
    when 'عدم حجز موعد متابعة' then '4/6 مآل الزيارة'
    when 'عدم الالتزام بجدول العيادة' then 'رابعاً'
    when 'عدم صرف العلاج خلال مدة الموعد' then '3 المبادئ العامة'
    when 'عدم وجود طلب للتحاليل أو الأشعة على النظام الإلكتروني' then '5 نقاط الضبط'
    when 'إضافة فوق الحد (أكثر من 5 في الفترة) دون استثناء معتمد' then '4 القاعدة الموحدة'
    when 'إضافة خارج وقت الإضافة أو خارج الأسباب المعتمدة' then '4 و5'
    when 'إضافة لإعادة الصرف دون استثناء معتمد' then 'سادساً'
    when 'إرجاع المراجع للعيادة أكثر من مرة' then '5 نقاط الضبط'
  end,
  ref_version = case observation_type
    when 'التأخر عن الحضور' then '0.4'
    when 'عدم حجز موعد متابعة' then '0.3'
    when 'عدم حجز المراجع المحول على النظام الإلكتروني (الطوارئ أو التنويم)' then '0.4'
    when 'عدم الالتزام بجدول العيادة' then '0.6'
    when 'عدم صرف العلاج خلال مدة الموعد' then '0.5'
    when 'عدم تحويل المراجع على النظام الإلكتروني والاكتفاء بالتوثيق في الملاحظة الطبية' then '0.4'
    when 'عدم وجود طلب للتحاليل أو الأشعة على النظام الإلكتروني' then '0.3'
    when 'تحويل المراجع على النظام الإلكتروني دون توضيح الخطة أو مسار حجز الموعد' then '0.4'
    when 'عدم تسجيل خروج المراجع من النظام الإلكتروني (الطوارئ أو التنويم)' then '0.4'
    when 'إضافة فوق الحد (أكثر من 5 في الفترة) دون استثناء معتمد' then '0.4'
    when 'إضافة خارج وقت الإضافة أو خارج الأسباب المعتمدة' then '0.4'
    when 'إضافة لإعادة الصرف دون استثناء معتمد' then '0.5'
    when 'إرجاع المراجع للعيادة أكثر من مرة' then '0.3'
  end
where ref_code is null;

-- التقرير المجمّع المنزّل (PDF/Excel): قسم «عدم الالتزام حسب الإجراء المخالف» بعد الملخص
do $do$
declare d text; anchor text := $a$  out_sections:=out_sections||jsonb_build_array(jsonb_build_object(
   'title','عدم الالتزام حسب النوع'$a$;
begin
  d := pg_get_functiondef('public.opd_export_dashboard'::regproc);
  if position('حسب الإجراء المخالف' in d) > 0 then return; end if;
  if position(anchor in d) = 0 then raise exception 'anchor not found'; end if;
  d := replace(d, anchor, $n$  out_sections:=out_sections||jsonb_build_array(jsonb_build_object(
   'title','عدم الالتزام حسب الإجراء المخالف','headers',jsonb_build_array('الإجراء','العدد'),
   'rows',coalesce((select jsonb_agg(jsonb_build_array(ref,total) order by total desc)
      from (select case when ref_code is null then 'غير مصنف' when ref_code='UNCOVERED' then 'غير مغطى بإجراء' else ref_code end ref,count(*)::int total
       from public.opd_nc_reports where (occurred_at at time zone 'Asia/Riyadh')::date between p_from and p_to
       group by 1) a),'[]'::jsonb)));
$n$ || anchor);
  execute d;
end
$do$;
