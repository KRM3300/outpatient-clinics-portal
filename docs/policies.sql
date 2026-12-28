-- [2026-12-28] «السياسات والمراجع»: فهرس سياسات وإجراءات العيادات الخارجية من مجلد ILOS في درايف العيادات.
-- للمدير ومن يعطيه صلاحية policies_view فقط (القراءة عبر الدالة، والجدول مقفل). المحتوى الرسمي يبقى في درايف.
create table if not exists public.opd_policies (
  id bigint generated always as identity primary key,
  code text, kind text not null, title text not null, status text not null, version text,
  doc_id text not null unique, updated_on date, synced_at timestamptz not null default now()
);
alter table public.opd_policies enable row level security;
revoke all on public.opd_policies from anon, authenticated;

create or replace function public.opd_policies_list()
 returns table(code text, kind text, title text, status text, version text, url text, updated_on date, synced_at timestamptz)
 language plpgsql stable security definer set search_path to ''
as $function$
begin
  if not (public.opd_kpi_is_admin() or public.opd_has_perm('policies_view')) then raise exception 'Not authorized'; end if;
  return query select p.code, p.kind, p.title, p.status, p.version, 'https://docs.google.com/document/d/' || p.doc_id || '/edit', p.updated_on, p.synced_at from public.opd_policies p
   order by p.code nulls last, p.title;
end $function$;
revoke all on function public.opd_policies_list() from public, anon;
grant execute on function public.opd_policies_list() to authenticated;

insert into public.opd_policies(code, kind, title, status, version, doc_id, updated_on) values
('OPD-PRO-022','PRO','برنامج الخلوع الولادية','APPROVED','0.1','1zilj-rQTbdOLVr3dP9cBCcHdrzB8kEvHpOtZyTcwH68','2026-12-23'),
('OPD-PRO-021','PRO','إصدار التقارير الطبية للسمعيات والبصريات','APPROVED','0.1','1OniX1iux0q4KTtmHDTZ2Ev9qrL9PQiFvF1WLBiwVTKk','2026-12-23'),
('OPD-PRO-020','PRO','التفويج وأرقام الانتظار','APPROVED','0.1','1f2yckLsyfiI36qlD-bsukqjcdqKXaTM14RAHGl-x_II','2026-12-23'),
('OPD-PRO-009','PRO','الحجوزات الفورية والإضافات Walk-In','APPROVED','0.5','11ZoDLKyOUgDCeRyX8VgAOuDDVOJmbQfDf8cXVRronCM','2026-12-23'),
('OPD-PRO-005','PRO','التحويل الخارجي إلى مستشفى مرجعي','APPROVED','0.5','1tNnjXA6KmRGCi5ziumc7w2dc6FAsbFp5-vgY5cUsvDk','2026-12-23'),
('OPD-PRO-019','PRO','متابعة المواعيد التي لم تحجز','APPROVED','0.2','1kC2qDeLICUCBItHjt8ZMmlhJqtxR3_zk6oFvURunC5Q','2026-12-23'),
('OPD-PRO-002','PRO','إدارة المواعيد وجدولة العيادات','FOR_APPROVAL','0.6','1fbszy-4cB-Ofnlu6czku2KNGHvmUO1cRm-DFv4YvXVI','2026-12-27'),
('OPD-PRO-008','PRO','استقبال وتسجيل وصول المراجعين','FOR_APPROVAL','0.3','1Z1s5fSD0GMD7HoTSDtsEgsu7aS2awScTwpoL4ymCCBQ','2026-12-26'),
('OPD-PRO-011','PRO','التواصل والتصعيد والتوثيق','FOR_APPROVAL','0.4','1XxT3rSi78X-FqtnkKkB0CkLlHlza_bmt4vnc4eSIDTc','2026-12-26'),
('OPD-POL-003','POL','العلاج بأجر والتأمين بالعيادات الخارجية','FOR_APPROVAL','0.4','1WvRvtk6l0FxbPb43yAutp2XVRsAVo4zg13FMbA1ZcHM','2026-12-23'),
('OPD-PRO-010','PRO','استمرارية صرف أدوية الأمراض المزمنة وإعادة الصرف','FOR_APPROVAL','0.5','15wAVYJAU8Xrh8_yyaF9otV2BJmwA1XXDeGzVIoEmtRI','2026-12-23'),
('OPD-PRO-009','PRO','الحجوزات الفورية والإضافات Walk-In','FOR_APPROVAL','0.4','1mw_M7z2kNbxUZwLB6_f-zZqhze0gzQqWBCYOZ0gzY54','2026-12-16'),
(null,'OTHER','مسودة - سياسة تقييم الأداء في العيادات الخارجية - الإصدار 2','DRAFT',null,'1E_20XNDdBH2AgEzuaWQ648HcefXcf7gPP1fS6iRre0w','2026-12-26'),
(null,'OTHER','مسودة - وصف وحدة المهام والتقييم والتقارير في منصة العيادات الخارجية','DRAFT',null,'1HusaTaYEMFB61E0jt9f3HwGu3w32xqJlUYhAEvb9f1U','2026-12-11'),
(null,'OTHER','OPD Information Plan 2027 DRAFT','DRAFT',null,'1xO_TiLunvIijfHUSlif7supycvuFAXu64Rj9iuXvxeA','2026-10-21'),
('OPD-PRO-014','PRO','إجراء حساب ومتابعة عبء عمل الطبيب','FOR_APPROVAL','0.3','1mWif4j8OcwPXhmME4Fj18C0w4EmICPJsDLamjU3U080','2026-12-23'),
('OPD-POL-004','POL','سياسة قياس عبء عمل الطبيب','FOR_APPROVAL','0.3','16W4WzSeZ6GW6DBGqgX1qFnleuDikoShoBGj_iB5xkGM','2026-12-23'),
('OPD-POL-005','POL','سياسة إعداد وإدارة جداول العيادات الخارجية ومركز العيون','FOR_APPROVAL','0.3','1JbBUKL6PjR5dxhphrMA1XRVgPVA_eqcRDKlKX4G9Qms','2026-12-23'),
('OPD-PRO-012','PRO','التدريب والتعريف للموظف الجديد والمتدرب والمتطوع','FOR_APPROVAL','0.3','1zvg-usrlkQw42GFogyRmqEVfC7qS21fSEulsnjbofUk','2026-12-23'),
('OPD-PRO-017','PRO','الإحالة العكسية للحالات المستقرة','FOR_APPROVAL','0.2','1xSosyOTv_8AuDdaQ5VfamcXvUwU4O44fEQpuMz3vv2o','2026-12-23'),
('OPD-PRO-007','PRO','التحويلات الواردة إلى العيادات الخارجية','FOR_APPROVAL','0.5','1c7dHG0scjPRxsHgcE9fVqNvOStTtUhfAvn5MfNhPgSI','2026-12-23'),
('OPD-STD-002','STD','ميثاق إدارة العيادات الخارجية ومركز العيون','FOR_APPROVAL','0.4','1pxSKGsShhLmShSNQxrU4lpdUdBd1HQYmOfHDiwJcODw','2026-12-23'),
('OPD-PRO-015','PRO','إدارة العهد والأثاث والمستلزمات','FOR_APPROVAL','0.2','1zXilxbHkZNYxBj93lNjyxKwxtcPgueBdlZTqbWl-y1E','2026-12-23'),
('OPD-PRO-016','PRO','إعداد وتحديث دليل التشغيل اليومي للموظف','FOR_APPROVAL','0.2','11S0PqljjgIvDDmuOFAyqMBTwu-B0afnR0eya-ycmdJs','2026-12-23'),
('OPD-PRO-013','PRO','تنظيم مسار الإحالة والحجز لعيادة طهارة المواليد','FOR_APPROVAL','0.2','1lwrzStW6-GVjTLzt_CwOJ2KmPERNWE7gEuk8323s-40','2026-12-23'),
('OPD-PRO-006','PRO','التحويل من الطوارئ والتنويم إلى العيادات','FOR_APPROVAL','0.4','1POD_x2zT_0peD9JMe7gxQU2hRB1i7w6_CJPUuzNgYDw','2026-12-23'),
('OPD-PRO-004','PRO','التنويم من العيادات الخارجية','FOR_APPROVAL','0.4','1DON3uMEBsYir_5qahczl86y775qBGXa-i2X9iqJ6ch4','2026-12-23'),
('OPD-PRO-003','PRO','التحويل بين عيادات العيادات الخارجية','FOR_APPROVAL','0.4','1p-OuroMFF4BdQgOiP02577abADC6CpGPKp-3LxS4vxM','2026-12-23'),
('OPD-POL-001','POL','سياسة خدمات العيادات الخارجية','FOR_APPROVAL','0.2','1rUd4VSIqzhBhehfAd3jGrRLuNoEq3foCmd8h18Wgyzw','2026-12-23'),
('OPD-PRO-001','PRO','رحلة المراجع وخطة ما بعد الزيارة','FOR_APPROVAL','0.3','113svy_dGW5mqO8IwOQ0Xq3WDH7908zmWDLEjAwnA7_U','2026-12-23'),
('OPD-POL-002','POL','سياسة إدارة التحويلات','FOR_APPROVAL','0.3','1WWvEDWxmk2AIr12yejzENE_-DrB_hqdVNGFCVBWvo3Q','2026-12-23'),
('OPD-STD-001','STD','معيار ضبط وترقيم وثائق العيادات الخارجية','FOR_APPROVAL','0.2','1rbsFbYzR04d4g_SNGTiHk-nkGO3Z8femhSbQAbxqXFE','2026-12-23'),
('OPD-PRO-017','PRO','الإحالة العكسية للحالات المستقرة','DRAFT','0.3','19s-x28gbRAtFeyE_4dlReDZGUE3L4BWh8w6PbWR2-Gs','2026-10-22'),
(null,'OTHER','ILOS OPD Annual November Pack Index 2026','REF',null,'1orz56WDOQ36VRxWzqh7D-qckSSwYP2W3uhzyn5SnHg4','2026-10-21'),
(null,'OTHER','OPD Communication Plan 2027 DRAFT','DRAFT',null,'16_0osPlQ95ES-G7VHU_A2OZe7A5l07L3uA2sGIiiBvo','2026-10-21'),
(null,'OTHER','OPD Staffing Plan 2027 DRAFT','DRAFT',null,'1MVjxesKLPEWhtWq6DdE1g5OnYRqy5_Bpco1Zn9UJsQ8','2026-10-21'),
(null,'OTHER','OPD Department Plan 2027 DRAFT','DRAFT',null,'1Y5tb8scPDEvtmotBAH8n18CAIbi7bMh-4igqBz-UnzQ','2026-10-21'),
(null,'OTHER','OPD Annual Risk Assessment 2026 DRAFT','DRAFT',null,'11-w1XRjFKaYUXCsWhZmaNXFUS8_lnyMMDG3B3nf1rDs','2026-10-21'),
(null,'OTHER','OPD RPT 2026-10 Improvement Performance DRAFT','DRAFT',null,'1cMElJCfP3Elm34h9o1o98w2Y6CeNkpVgQoJHniNqi0E','2026-10-21'),
(null,'OTHER','OPD RPT 2026-10 KPI Performance DRAFT','DRAFT',null,'1ERrmHXcKlDtnGYTTJe5sZKtJO1tX0BvWttebMiv9bww','2026-10-21'),
(null,'OTHER','ILOS OPD Quality Submission Pack Index v1','REF',null,'1Pxjfi1H3bgbKl9CGFpE-F3w0sCK4KM_dAgxcPBk6Uk8','2026-10-21'),
('OPD-PRO-014','PRO','إجراء حساب ومتابعة عبء عمل الطبيب','DRAFT','0.2','1_JCvK2I89DROqvwP51P9pgAnVuaBx6UwGJ9gajuNazE','2026-10-21'),
('OPD-POL-004','POL','سياسة قياس عبء عمل الطبيب','DRAFT','0.2','1am_SimfRBgKlnUk2e9OE3SXxVPRgw9PAo1yEcKBaQy8','2026-10-21'),
('OPD-PRO-017','PRO','الإحالة العكسية للحالات المستقرة','DRAFT','0.1','14ednX74BV1iqlD8YQ8ZX_hgYma-JcWtfmTEvailIqtc','2026-10-21'),
('OPD-POL-003','POL','العلاج بأجر والتأمين بالعيادات الخارجية','DRAFT','0.2','1l_2niETu07tTC7u3Vi5mNHoVpZeZ6LaZx91QQ35hUzI','2026-10-21'),
('OPD-GDE-001','GDE','Leadership Operating Guide','DRAFT','0.2','19hMMGQ_gp84hFhSC9i_dQxR3laqnYL5yV3J0TWev96Y','2026-10-20'),
('OPD-PRO-012','PRO','التدريب والتعريف للموظف الجديد والمتدرب والمتطوع','FOR_APPROVAL','0.2','1ZPPPOK8zTHsbMrycbOyiKs8xwSDFEcENvJGefloAako','2026-10-20'),
('OPD-PRO-010','PRO','استمرارية صرف أدوية الأمراض المزمنة وإعادة الصرف','FOR_APPROVAL','0.2','15VN9P3ynv_D1aPiwoOYJvcBEslc19ESoZAC6S8iMjsM','2026-10-20'),
('OPD-PRO-007','PRO','التحويلات الواردة إلى العيادات الخارجية','FOR_APPROVAL','0.4','1-x4WzNRAPBvSxBqlQQCgmvOE7NMewoJIscD28NUzUnM','2026-10-20'),
('OPD-PRO-005','PRO','التحويل الخارجي إلى مستشفى مرجعي','FOR_APPROVAL','0.4','1CPENHnygTJrvyrxuwMVA9ep2BXG9TmKOj2lgqcAmxrQ','2026-10-20'),
('OPD-POL-005','POL','سياسة إعداد وإدارة جداول العيادات الخارجية ومركز العيون','FOR_APPROVAL','0.2','1YQMcE8KgZcBFZDgbnxQYCkIj4FP_Q7O4laVIUPt3zmA','2026-10-20'),
('OPD-PRO-001','PRO','رحلة المراجع وخطة ما بعد الزيارة','DRAFT','0.2','1ZrKUED56lxLnXOxb4Sej-MkrtBmEkIS1zB5eU7hAdtU','2026-10-20'),
('OPD-POL-001','POL','سياسة خدمات العيادات الخارجية','DRAFT','0.1','16Sa7kj-7b6icjeqBsfwVuhJsY5nZQxppIrDoXEvHYFI','2026-10-20'),
('OPD-PRO-002','PRO','إدارة المواعيد وجدولة العيادات','DRAFT','0.4','1s28Pl7e46725N_kBTeDLwQLuHsHpMsJmcuz41YXN8bs','2026-10-18'),
('OPD-PRO-010','PRO','استمرارية صرف أدوية الأمراض المزمنة وإعادة الصرف','DRAFT','0.1','1bcxRYQ4CqNDV1XCA5uJBXV-43V2q3acCYEtlMBHgLRc','2026-10-18'),
('OPD-PRO-009','PRO','الحجوزات الفورية والإضافات Walk-In','DRAFT','0.1','1HFnESljsV7JvqpAjUVbq5kPT8oSXE3bFiCKcPwIuOfs','2026-10-15'),
('OPD-PRO-008','PRO','استقبال وتسجيل وصول المراجعين','DRAFT','0.1','1SuL6ZtfoRNje6h0-Ml4Jxlw1QfXWEhCsC3opO_nEkh4','2026-10-15'),
('OPD-PRO-003','PRO','التحويل بين عيادات العيادات الخارجية','DRAFT','0.3','17iZ-CnC9fQnntBh6TyZ_EWgiVfca_PLRManuuK2GYm0','2026-10-15'),
('OPD-POL-005','POL','سياسة إعداد وإدارة جداول العيادات الخارجية ومركز العيون','DRAFT','0.1','10Wi67nJd7Uw-5VdB4EIcf2IhqK46M0u8COP90x_VJxw','2026-10-14'),
('OPD-STD-002','STD','ميثاق إدارة العيادات الخارجية ومركز العيون','FOR_APPROVAL','0.3','1S_SzvuTKXuuPLdjLzkz2sTqEXbkNDap9A4YHmwDLIBY','2026-10-13'),
('OPD-PRO-016','PRO','إجراء إعداد وتحديث دليل التشغيل اليومي للموظف','DRAFT','0.1','1_QcitMs5CW4Nwh12wThQ7wxPWYyRhAeOPa6Z_DNctqY','2026-10-10'),
('OPD-PRO-007','PRO','Incoming Referral','DRAFT','0.2','19NRmG1lBzQxhTnDc_kHLN0sJQjt0AQwBq32uGLcSoi8','2026-10-10'),
('OPD-PRO-014','PRO','إجراء حساب ومتابعة عبء عمل الطبيب','DRAFT','0.1','1-nV8ShOz9OtuecPtzjWAnnk99QbugKkzFQionuvhw5U','2026-10-10'),
('OPD-POL-004','POL','سياسة قياس عبء عمل الطبيب','DRAFT','0.1','1RtvcHyuDXyvqPdewMOZUZcpUGx8vt7DsqIJoiEDyKu8','2026-10-10'),
('OPD-PRO-015','PRO','إدارة العهد والأثاث والمستلزمات','DRAFT','0.1','1Kbh052FzXAPLmTiV8-NxUpxx-mVUlX6j-71c2Pff7_A','2026-10-10'),
('OPD-PRO-013','PRO','تنظيم مسار الإحالة والحجز لعيادة طهارة المواليد','DRAFT','0.1','1-fquDa4M_9Zrda7Igf8hel9My51blpAvO2L6B8oja-4','2026-10-10'),
('OPD-PRO-012','PRO','التدريب والتعريف للموظف الجديد والمتدرب والمتطوع','DRAFT','0.1','12m0XDi5rLBGAis6fq9WVPJ0EfJHGxpweuKxDXd1Gj_0','2026-10-10'),
('OPD-PRO-004','PRO','التنويم من العيادات الخارجية','DRAFT','0.3','1mFYhAoo_bTb2EfWIGv832rVGp_CPaighqaLbrZfFJ-E','2026-10-10'),
('OPD-POL-003','POL','العلاج بأجر والتأمين بالعيادات الخارجية','DRAFT','0.1','1GOyjiwXJOzJP4NoNORG1A-oM6QD-JPB_Nd93M1roCXI','2026-10-10'),
('OPD-PRO-007','PRO','التحويلات الواردة إلى العيادات الخارجية','DRAFT','0.3','10WW-srqwo8RLjcP10F7tC2-Hy3Z65826Ck9jGo5AA2A','2026-10-10'),
('OPD-PRO-006','PRO','التحويل من الطوارئ والتنويم إلى العيادات','DRAFT','0.3','1I6aeo_KGa3H_99MxJAojcYQm4nXpvkAsrItoN5stzVI','2026-10-10'),
('OPD-PRO-005','PRO','التحويل الخارجي إلى مستشفى مرجعي','DRAFT','0.3','1BZXWMBa5cuaIcAzYoBTxbEBbuytPKHutMnts77ypZvQ','2026-10-10'),
('OPD-POL-002','POL','سياسة إدارة التحويلات','DRAFT','0.2','1Y-fQUd_HKVRKD4b6pCkHS71GxIPFEbywzMxB5k0cjj4','2026-10-10'),
('OPD-PRO-011','PRO','التواصل والتصعيد والتوثيق','DRAFT','0.1','1zcy99mdnsqlH3Mp0jQTlIk4VPNbUB--rZWw5Q3SfNPQ','2026-10-10'),
('OPD-PRO-003','PRO','Intra-OPD Referral','DRAFT','0.2','177-xCJVqDC-yRt8JhtA6_PNabTPHkd-F1uuqWF4IBq0','2026-10-10'),
('OPD-GDE-001','GDE','Leadership Operating Guide','DRAFT','0.1','1f1f0SOwk2iSbe5GmVU1IQSwqWhvDh8Ju0Ym0hQ6qD9M','2026-10-10'),
('OPD-STD-003','STD','Nursing Practice Standard','DRAFT','0.1','12Ef_IvXRf9q8wezcVhAuUI8TcNPfSaRV32NQwrjywFA','2026-10-10'),
('OPD-PRO-005','PRO','External Outbound Referral','DRAFT','0.2','11mgXZyL5MHgWIv9tIAs4mqbXSXs1RbJdh7bkoqhvDVg','2026-10-10'),
('OPD-PRO-006','PRO','Hospital to OPD Referral','DRAFT','0.2','1cN6CXC6J1Iq8Z8ZzG5YtM63gnbYz_7uB1ooZBD25-cU','2026-10-10'),
('OPD-POL-002','POL','Referral Management Policy','DRAFT','0.1','1lH0A6jGRq02qbGyuxj-MnGrGQILiphvqK6YxWDaGnEI','2026-10-10'),
('OPD-PRO-004','PRO','Admission from OPD','DRAFT','0.2','1aJcCrUGDIhNqbJ2uNASThQaoZgE1INpQ6994fDnnvAg','2026-10-08'),
('OPD-PRO-002','PRO','Appointment and Clinic Scheduling','DRAFT','0.2','1Na6CaVCrE9YQpekhtfds2mYmtR_CFQVAE3iXp-yoIV0','2026-10-08'),
('OPD-PRO-001','PRO','Patient Journey and Disposition','DRAFT','0.2','13Gm1O8qQIm6ESGOCrnpbeFUGhCd5i47MzOI3q6BBJE8','2026-10-08'),
('OPD-POL-001','POL','Outpatient Clinics Services Policy','DRAFT','0.1','1VudnWiNtYDsPNc0U72ns1906PcpsGwjf-HZcK_bcMZQ','2026-10-08')
on conflict (doc_id) do update set code=excluded.code, kind=excluded.kind, title=excluded.title, status=excluded.status, version=excluded.version, updated_on=excluded.updated_on, synced_at=now();
