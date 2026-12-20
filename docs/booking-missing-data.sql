-- طلبات الحجز الموحّدة: نقص البيانات (قرار المدير 20 ديسمبر 2026)
-- «رقم الجوال ناقص أو غير صحيح» يُقفل الطلب. وباقي النواقص تبقيه مفتوحاً وتدخل سجل الرسائل (دالة bookingmsg).
do $$
declare d text := pg_get_functiondef('public.opd_booking_set(uuid,boolean,text)'::regprocedure);
  a text := '(''طلب مكرر'',''لا تنطبق عليه ضوابط المسار'')';
begin
  if position(a in d) = 0 then raise exception 'opd_booking_set changed'; end if;
  execute replace(d, a, '(''طلب مكرر'',''لا تنطبق عليه ضوابط المسار'',''رقم الجوال ناقص أو غير صحيح'')');
end $$;
