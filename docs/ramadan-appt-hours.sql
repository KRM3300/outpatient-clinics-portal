-- [2026-12-30] دوام رمضان في نص الموعد (قرار خالد): الصباحي 10:00 ص إلى 4:00 م، والممتد 9:00 م إلى 11:59 م.
-- رمضان 1448 حسب أم القرى: 2027-02-08 إلى 2027-03-08، مع يوم احتياطي (2027-03-09) لاكتمال الشهر. خارج رمضان كما هو: 7:30 ص إلى 7:30 م.
-- نفس الفترات في eservices/index.html (RAMADAN / apptError).
CREATE OR REPLACE FUNCTION public.opd_es_appt_ok_(v text)
 RETURNS boolean
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO ''
AS $function$
declare m text[]; h int; mins int; d date;
begin
  m := regexp_match(v, '^موعدكم في عيادة .{2,60} يوم (?:الأحد|الاثنين|الثلاثاء|الأربعاء|الخميس) (\d{2})/(\d{2})/(\d{4}) الساعة (\d{1,2}):(\d{2}) (ص|م)$');
  if m is null then return false; end if;
  begin d := make_date(m[3]::int, m[2]::int, m[1]::int); exception when others then return false; end;
  h := m[4]::int % 12 + case when m[6] = 'م' then 12 else 0 end;
  mins := h * 60 + m[5]::int;
  if d between date '2027-02-08' and date '2027-03-09' then
    return mins between 600 and 960 or mins between 1260 and 1439;
  end if;
  return mins between 450 and 1170;
end $function$;
