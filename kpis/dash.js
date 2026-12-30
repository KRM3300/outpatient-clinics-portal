/* لوحة اتجاه المؤشرات — تقرأ أرقام التقارير المحفوظة في المنصة وتجمعها لأي فترة يختارها المستخدم.
   لا تحتوي بيانات مرضى: أرقام مجمّعة فقط. */
(() => {
  const $ = (id) => document.getElementById(id);
  const node = (t, text, cls) => {
    const e = document.createElement(t);
    if (text !== undefined) e.textContent = text;
    if (cls) e.className = cls;
    return e;
  };
  const SVG = "http://www.w3.org/2000/svg";
  const svg = (t, a) => {
    const e = document.createElementNS(SVG, t);
    for (const k in a) e.setAttribute(k, a[k]);
    return e;
  };

  /* ---------- التواريخ ---------- */
  const iso = (d) => d.getFullYear() + "-" + String(d.getMonth() + 1).padStart(2, "0") + "-" + String(d.getDate()).padStart(2, "0");
  const D = (s) => new Date(s + "T12:00:00");
  const add = (s, n) => { const d = D(s); d.setDate(d.getDate() + n); return iso(d); };
  const span = (a, b) => Math.round((D(b) - D(a)) / 864e5) + 1;
  const fmt = (s) => s.slice(8, 10) + "/" + s.slice(5, 7) + "/" + s.slice(0, 4);
  const fmtShort = (s) => s.slice(8, 10) + "/" + s.slice(5, 7);
  const shiftYear = (s, n) => { const d = D(s); d.setFullYear(d.getFullYear() + n); return iso(d); };
  const today = () => iso(new Date());

  /* ---------- قراءة أرقام التقرير (الحديثة من metrics، والقديمة من سطور الملخص) ---------- */
  const num = (v) => {
    if (v == null) return null;
    const m = String(v).replace(/[٠-٩]/g, (c) => "٠١٢٣٤٥٦٧٨٩".indexOf(c)).replace(/,/g, "").match(/-?\d+(\.\d+)?/);
    return m ? +m[0] : null;
  };
  function metricsOf(r) {
    const s = r.summary || {};
    if (s.metrics) return s.metrics;
    const it = Object.fromEntries((s.items || []).map(([k, v]) => [k.trim(), v]));
    const find = (re) => { for (const k in it) if (re.test(k)) return it[k]; return null; };
    if (r.report_type.startsWith("reverse")) {
      const inc = num(find(/الواردة/)), out = num(find(/الصادرة/));
      return { incoming: inc, outgoing: out, ratio: inc ? Math.round((out / inc) * 1000) / 10 : null };
    }
    if (r.report_type === "referrals_daily") {
      const ov = find(/التجاوز/) || "";
      const m = String(ov).match(/(\d+)\D+(\d+)/);
      return { waiting: num(find(/قائمة الانتظار/)), overdue: m ? +m[1] : num(ov), booked: m ? +m[2] : null, warn14: num(find(/الإنذار/)), compliance: num(find(/الالتزام/)) };
    }
    if (r.report_type === "adaa_weekly") {
      return { appointments: num(find(/إجمالي المواعيد|^المواعيد/)), visits: num(find(/المعاينات/)), attendance: num(find(/^الحضور/)), noshow: num(find(/عدم الحضور/)), seen30: num(find(/30/)), within14: num(find(/14/)), ontime: num(find(/في وقتها/)), unclosed: num(find(/لم تُ?غلق/)) };
    }
    return {};
  }

  /* ---------- تعريف المؤشرات ---------- */
  // good: 1 = الأعلى أفضل، -1 = الأقل أفضل، 0 = محايد. pct = نسبة مئوية (الفرق بالنقاط)
  const IND = {
    reverse: {
      label: "الإحالة العكسية",
      types: ["reverse_daily", "reverse_weekly"],
      metrics: [
        { k: "ratio", l: "مؤشر التجمع (الصادرة ÷ الواردة)", pct: true, good: 1, target: 10 },
        { k: "outgoing", l: "الإحالات الصادرة (العكسية)", good: 1 },
        { k: "incoming", l: "الإحالات الواردة من المراكز", good: 0 },
      ],
    },
    referrals: {
      label: "الإحالات الواردة والزمن المعياري",
      types: ["referrals_daily"],
      metrics: [
        { k: "compliance", l: "الالتزام بالزمن المعياري", pct: true, good: 1 },
        { k: "overdue", l: "التجاوز الفعلي (مواعيد خارج الزمن)", good: -1 },
        { k: "warn14", l: "الإنذار المبكر (14 يوماً فأكثر)", good: -1 },
        { k: "urgent5", l: "العاجلة المحجوزة خلال 5 أيام", pct: true, good: 1 },
        { k: "routine28", l: "الروتينية (حالات جديدة من المراكز) خلال 28 يوماً", pct: true, good: 1 },
        { k: "urgent_total", l: "عدد الإحالات العاجلة", good: 0 },
        { k: "booked", l: "المواعيد المحجوزة من المراكز", good: 0 },
        { k: "waiting", l: "قائمة الانتظار (آخر قيمة)", good: -1, last: true },
      ],
    },
    cluster: {
      label: "مؤشرات التجمع (13 · 14 · 33 · 47)",
      metrics: [
        { k: "routine28", l: "13 — الإحالات الروتينية المحجوزة خلال 28 يوماً أو أقل", pct: true, good: 1 },
        { k: "urgent5", l: "14 — الإحالات العاجلة المحجوزة خلال 5 أيام أو أقل", pct: true, good: 1 },
        { k: "perRoom", l: "33 — المراجعون لكل غرفة عيادة", dec: true, good: 1 },
        { k: "virtualPct", l: "47 — نسبة مرضى العيادات الافتراضية", pct: true, good: 1 },
        { k: "routine_ok", l: "13 البسط — الروتينية المحجوزة خلال 28 يوماً", good: 1 },
        { k: "routine_total", l: "13 المقام — إجمالي الإحالات الروتينية", good: 0 },
        { k: "urgent_ok", l: "14 البسط — العاجلة المحجوزة خلال 5 أيام", good: 1 },
        { k: "urgent_total", l: "14 المقام — إجمالي الإحالات العاجلة", good: 0 },
        { k: "rooms", l: "33 البسط — غرف العيادات النشطة", good: 0, last: true },
        { k: "appointments", l: "33 المقام — إجمالي المواعيد (حضر ولم يحضر، بدون الملغاة)", good: 0 },
        { k: "virtual", l: "47 البسط — مرضى العيادات الافتراضية (يدوي)", good: 1 },
        { k: "opdTotal", l: "47 المقام — إجمالي مرضى العيادات الخارجية (يدوي)", good: 0 },
      ],
    },
    noshow: {
      label: "عدم الحضور (موعد)",
      metrics: [
        { k: "noshow_rate", l: "نسبة عدم الحضور (لم يحضر ÷ حضر ولم يحضر، بدون الأقسام المساندة)", pct: true, good: -1 },
        { k: "central", l: "نسبة عدم الحضور اليومية (متوسط أو وسيط)", pct: true, good: -1, last: true, nocmp: true },
        { k: "noshow", l: "لم يحضر (بدون المساندة)", good: -1 },
        { k: "attended", l: "حضر (بدون المساندة)", good: 1 },
        { k: "appointments", l: "إجمالي المواعيد (بدون الملغاة)", good: 0 },
        { k: "cancelled", l: "الملغاة", good: -1 },
      ],
    },
    adaa: {
      label: "مؤشرات العيادات (أداء)",
      types: ["adaa_weekly"],
      metrics: [
        { k: "attendance", l: "نسبة الحضور", pct: true, good: 1, avg: true },
        { k: "noshow", l: "نسبة عدم الحضور", pct: true, good: -1, avg: true },
        { k: "seen30", l: "رؤية الطبيب خلال 30 دقيقة", pct: true, good: 1, avg: true },
        { k: "within14", l: "مواعيد خلال 14 يوماً", pct: true, good: 1, avg: true },
        { k: "ontime", l: "فترات بدأت في وقتها", pct: true, good: 1, avg: true },
        { k: "unclosed", l: "زيارات لم تُغلق", good: -1 },
        { k: "appointments", l: "إجمالي المواعيد", good: 0 },
      ],
    },
    rooms: {
      label: "إشغال غرف العيادات (الجدول الأسبوعي)",
      kind: "schedule",
      weekly: true,
      metrics: [
        { k: "occupancy", l: "نسبة إشغال الفترات (المستخدمة ÷ المتاحة)", pct: true, good: 1 },
        { k: "used", l: "الفترات المستخدمة أسبوعياً", good: 1, avg: true },
        { k: "avail", l: "الفترات الشاغرة أسبوعياً", good: -1, avg: true },
        { k: "rooms", l: "عدد غرف العيادات", good: 0, avg: true },
        { k: "slots", l: "إجمالي السلوتات أسبوعياً", good: 1, avg: true },
        { k: "newShare", l: "نسبة سلوتات الزيارة الجديدة", pct: true, good: 0 },
      ],
    },
    nextAvail: {
      label: "أقرب موعد متاح (جاري العمل عليه)",
      soon: true,
      metrics: [{ k: "x", l: "أقرب موعد زيارة جديدة / متابعة لكل تخصص" }],
    },
    requests: {
      label: "طلبات تجديد وتعديل المواعيد",
      kind: "requests",
      metrics: [
        { k: "total", l: "إجمالي الطلبات", good: 0 },
        { k: "renew", l: "طلبات التجديد (بعد عدم الحضور)", good: -1 },
        { k: "modify", l: "طلبات التعديل", good: -1 },
        { k: "cancel", l: "طلبات الإلغاء", good: 0 },
      ],
    },
    satisfaction: {
      label: "رضا المرضى (القياس الداخلي)",
      kind: "satisfaction",
      monthly: true,
      metrics: [
        { k: "overall", l: "نسبة الرضا العامة (ممتاز وجيد جداً)", pct: true, good: 1 },
        { k: "reception", l: "الاستقبال", pct: true, good: 1 },
        { k: "nursing", l: "التمريض", pct: true, good: 1 },
        { k: "doctor", l: "الطبيب", pct: true, good: 1 },
        { k: "pharmacy", l: "الصيدلية", pct: true, good: 1 },
        { k: "facility", l: "المبنى والمرافق", pct: true, good: 1 },
        { k: "n", l: "عدد الاستبيانات", good: 0 },
      ],
    },
    assistant: {
      label: "المساعد الذكي (واتساب)",
      kind: "assistant",
      metrics: [
        { k: "unique", l: "المحادثات الفريدة (أشخاص)", good: 0 },
        { k: "interactions", l: "التفاعلات المخدومة (رسائل: مجابة + لم تُفهم + طلبات)", good: 0 },
        { k: "answer_rate", l: "نسبة الأسئلة المجابة", pct: true, good: 1 },
        { k: "answered", l: "الأسئلة المجابة", good: 1 },
        { k: "unknown", l: "ردود «ما فهمت»", good: -1 },
        { k: "escalated", l: "التصعيد للمشرف", good: 0 },
        { k: "requests", l: "الطلبات التي رفعها المساعد", good: 0 },
        { k: "incomplete", l: "طلبات بدأت وما اكتملت", good: -1 },
        { k: "links", l: "روابط الخدمات المرسلة", good: 0 },
        { k: "status_ok", l: "استعلامات حالة الطلب الناجحة", good: 0 },
        { k: "blocked", l: "رسائل محجوبة للخصوصية", good: 0 },
      ],
    },
  };
  /* ---------- المؤشرات المباشرة (من الشيتات والمنصة عبر دالة kpistats) ---------- */
  const L = (o, p, d) => p.split(".").reduce((x, k) => (x == null ? x : x[k]), o) ?? d;
  const pct1 = (a, b) => (a != null && b ? Math.round((a / b) * 1000) / 10 : null);
  const PE_TYPES = { appointment: "طلب موعد", incident: "بلاغ", noncompliance: "عدم التزام", complaint: "شكوى", suggestion: "اقتراح", thanks: "شكر" };
  Object.assign(IND, {
    esvc: {
      label: "الخدمات الإلكترونية (الطلبات)", live: true, src: "شيت OPD Services Responses",
      metrics: [
        { k: "received", l: "الطلبات المستلمة (كل الخدمات)", good: 0, def: "كل الطلبات التي وردت من صفحة المريض أو المساعد في الفترة، بتاريخ الطلب." },
        { k: "completion", l: "نسبة الإنجاز (تجديد وتعديل وإلغاء)", pct: true, good: 1, def: "(تم + لم يتم) ÷ إجمالي طلبات التجديد والتعديل والإلغاء." },
        { k: "done", l: "تم", good: 1 },
        { k: "notDone", l: "لم يتم", good: -1 },
        { k: "pending", l: "معلّق", good: -1 },
        { k: "overdue", l: "متأخر عن المهلة", good: -1 },
        { k: "avgClose", l: "متوسط زمن المعالجة (ساعة)", dec: true, good: -1, def: "من وصول الطلب إلى تغيير حالته." },
      ],
      get: (s) => { const e = s.esvc || {}, x = s.esvcX || {}; return { received: x.receivedTotal, done: e.done, notDone: e.notDone, pending: e.pending, overdue: e.overdue, avgClose: e.avgCloseHours, completion: pct1((e.done || 0) + (e.notDone || 0), e.total) }; },
      lists: (s) => [["الطلبات حسب الخدمة", L(s, "esvcX.received", [])], ["حسب مصدر الطلب", L(s, "esvcX.bySource", [])], ["أسباب عدم الحضور (طلبات التجديد)", (L(s, "esvc.noShow", []) || []).map((x) => [x[0], x[1]])]],
      daily: (s) => L(s, "esvcX.receivedDaily", null), dailyLabel: "الطلبات المستلمة يومياً",
    },
    msgs: {
      label: "رسائل الخدمات الإلكترونية", live: true, src: "سجل الرسائل في شيت OPD Services Responses",
      metrics: [
        { k: "sent", l: "الرسائل المرسلة", good: 1, def: "الرسائل التي حالتها «تم» في سجل الرسائل، بتاريخ نسخها إلى السجل." },
        { k: "total", l: "الرسائل في السجل", good: 0 },
        { k: "refuse", l: "رسائل «تعذر تقديم الخدمة»", good: -1, def: "ملاحظة الموظف فيها تعذر أو لا يمكن أو غير متاح أو نعتذر." },
        { k: "refuseRate", l: "نسبة «تعذر» من الرسائل", pct: true, good: -1 },
        { k: "appt", l: "رسائل بموعد", good: 1, def: "ملاحظة الموظف فيها موعد (رد الاستعلام أو موعد جديد)." },
        { k: "noWa", l: "لا يوجد واتساب (تواصل هاتفي)", good: 0 },
        { k: "fail", l: "لم يتم الإرسال", good: -1 },
        { k: "pending", l: "بانتظار الإرسال", good: -1 },
      ],
      get: (s) => { const m = L(s, "esvcX.msg", null); if (!m) return null; const cat = Object.fromEntries(m.byCat || []); return { sent: m.sent, total: m.total, refuse: cat["تعذر تقديم الخدمة"] || 0, refuseRate: pct1(cat["تعذر تقديم الخدمة"] || 0, m.total), appt: cat["موعد"] || 0, noWa: m.noWa, fail: m.fail, pending: m.pending }; },
      lists: (s) => [["الرسائل حسب نوعها", L(s, "esvcX.msg.byCat", [])], ["الرسائل حسب الخدمة", (L(s, "esvcX.msg.byService", []) || []).map((x) => [x[0], x[1]])], ["أكثر الردود استخداماً", L(s, "esvcX.msg.notes", [])]],
      daily: (s) => L(s, "esvcX.msg.daily", null), dailyLabel: "الرسائل المرسلة يومياً",
    },
    extra: {
      label: "حجز موعد إضافي", live: true, src: "شيت حجز موعد إضافي – تجربة المريض",
      metrics: [{ k: "total", l: "الحجوزات", good: 0 }, { k: "sent", l: "أُرسلت إلى المراجع", good: 1 }, { k: "pending", l: "بانتظار الإرسال", good: -1 }],
      get: (s) => (s.pb && !s.pb.error ? { total: s.pb.total, sent: s.pb.sent, pending: s.pb.pending } : null),
      lists: (s) => [["حسب العيادة", (L(s, "pb.clinics", []) || []).map((x) => [x.name, x.n])]],
    },
    reports: {
      label: "التقارير الطبية", live: true, src: "شيت التقارير الطبية – العيادات الخارجية",
      metrics: [{ k: "total", l: "التقارير الصادرة", good: 0 }],
      get: (s) => (s.rep && !s.rep.error ? { total: s.rep.total } : null),
      lists: (s) => [["حسب النوع", L(s, "rep.kinds", [])]],
      daily: (s) => L(s, "rep.daily", null), dailyLabel: "التقارير الصادرة يومياً",
    },
    ovd: {
      label: "مواعيد تحتاج حجز (المتجاوز)", live: true, src: "شيت مواعيد تحتاج حجز",
      metrics: [
        { k: "added", l: "أُضيفت في الفترة", good: 0 }, { k: "done", l: "انقدّمت", good: 1 }, { k: "doneInTime", l: "انقدّمت ضمن المهلة", good: 1 },
        { k: "resolved", l: "حُلّت (موعد جديد)", good: 1 }, { k: "expired", l: "انتهت مهلتها", good: -1 }, { k: "open", l: "مفتوحة", good: -1 },
      ],
      get: (s) => (s.ovd && s.ovd.total ? s.ovd.total : null),
      lists: (s) => [["حسب العيادة", (L(s, "ovd.clinics", []) || []).map((x) => (Array.isArray(x) ? [x[0], x[1]] : [x.name || x.clinic, x.n ?? x.total ?? x.added])).filter((x) => x[0] != null)]],
    },
    ops: {
      label: "تنسيق العمليات والبرامج", live: true, src: "شيت العمليات (تأجيل وإلغاء، حجز البرامج)",
      metrics: [
        { k: "total", l: "الطلبات", good: 0 }, { k: "rate", l: "نسبة الإنجاز", pct: true, good: 1 }, { k: "done", l: "تم", good: 1 },
        { k: "notDone", l: "لم يتم", good: -1 }, { k: "pending", l: "معلّق", good: -1 }, { k: "overdue", l: "متأخر", good: -1 },
        { k: "avgClose", l: "متوسط زمن المعالجة (ساعة)", dec: true, good: -1 }, { k: "prog", l: "حجز البرامج (كل البرامج)", good: 0 }, { k: "msgSent", l: "الرسائل المرسلة", good: 1 },
      ],
      get: (s) => { const o = s.ops; if (!o || o.error || !o.total) return null; const t = o.total; const prog = (o.services || []).filter((x) => /^prog\|/.test(x.key)).reduce((a, x) => a + x.total, 0); return { total: t.total, rate: t.rate, done: t.done, notDone: t.notDone, pending: t.pending, overdue: t.overdue, avgClose: t.avgCloseHours, prog, msgSent: o.msgSent }; },
      lists: (s) => [["حجز البرامج حسب البرنامج", (L(s, "ops.services", []) || []).filter((x) => /^prog\|/.test(x.key)).map((x) => [x.key.slice(5), x.total])], ["تأجيل وإلغاء العمليات", (L(s, "ops.services", []) || []).filter((x) => /^surg\|/.test(x.key)).map((x) => [x.key.slice(5), x.total])], ["أكثر الردود استخداماً", L(s, "ops.notes", []).slice(0, 10)]],
    },
    pe: {
      label: "تجربة المريض (البلاغات)", live: true, src: "بلاغات المنصة",
      metrics: [
        { k: "total", l: "البلاغات في الفترة", good: 0 }, { k: "openNow", l: "المفتوح الآن (كل الفترات)", good: -1, nocmp: true },
        { k: "closed", l: "أُغلقت", good: 1 }, { k: "closeRate", l: "نسبة الإغلاق", pct: true, good: 1 }, { k: "avgClose", l: "متوسط زمن الإغلاق (ساعة)", dec: true, good: -1 },
      ],
      get: (s, l) => { const p = l && l.pe; if (!p) return null; return { total: p.total, openNow: p.openNow, closed: p.closed, closeRate: pct1(p.closed, p.total), avgClose: p.avgCloseHours }; },
      lists: (s, l) => [["حسب النوع", ((l && l.pe && l.pe.byType) || []).map((x) => [PE_TYPES[x[0]] || x[0], x[1]])], ["حسب القسم أو العيادة", (l && l.pe && l.pe.byDept) || []], ["حسب السبب", (l && l.pe && l.pe.byReason) || []]],
      daily: (s, l) => (l && l.pe && l.pe.daily) || null, dailyLabel: "البلاغات يومياً",
    },
    nc: {
      label: "عدم الالتزام", live: true, src: "تقارير عدم الالتزام في المنصة",
      metrics: [{ k: "total", l: "تقارير عدم الالتزام", good: -1 }],
      get: (s, l) => (l && l.nc ? { total: l.nc.total } : null),
      lists: (s, l) => [["حسب نوع الملاحظة", (l && l.nc && l.nc.byType) || []], ["حسب طبيعة العمل", (l && l.nc && l.nc.byNature) || []], ["حسب التخصص", (l && l.nc && l.nc.bySpecialty) || []]],
      daily: (s, l) => (l && l.nc && l.nc.daily) || null, dailyLabel: "تقارير عدم الالتزام يومياً",
    },
  });
  const DOMAINS = [
    ["summary", "الملخص التنفيذي", []],
    ["access", "الوصول والمواعيد", ["referrals", "reverse", "noshow", "ovd", "cluster", "adaa", "rooms", "nextAvail"]],
    ["esvc", "الخدمات الإلكترونية", ["esvc", "msgs", "requests", "extra", "reports"]],
    ["pe", "تجربة المريض والجودة", ["pe", "satisfaction", "nc"]],
    ["ops", "العمليات والبرامج", ["ops"]],
    ["bot", "المساعد الذكي", ["assistant"]],
  ];
  const SRC = { reverse: "تقارير موعد اليومية (رفع المساء)", referrals: "تقارير موعد اليومية (رفع المساء)", cluster: "تقارير موعد + إدخال المدير", noshow: "ملف مواعيد موعد اليومي", adaa: "تقارير أداء الأسبوعية", rooms: "الجدول الأسبوعي", requests: "شيت الطلبات (مزامنة)", satisfaction: "استبيان رأيك يطورنا (مزامنة)", assistant: "المساعد الذكي (إرسال ليلي)" };
  const DAILY_IND = ["reverse", "referrals", "noshow", "assistant"];
  const BOT_TYPES = [["renew", "تجديد"], ["modify", "تعديل"], ["cancel", "إلغاء"], ["inquiry", "استعلام عن موعد"], ["phone", "تحديث جوال"], ["proof", "إثبات مراجعة"], ["ops", "العمليات"]];
  const AXES = ["reception", "nursing", "doctor", "pharmacy", "facility"];
  const kindRows = (k) => ROWS.filter((r) => (r.summary || {}).kind === k);
  // عدد غرف العيادات المعتمد: ثابت 53 إلا إذا غيّره المدير (آخر قيمة سارية حتى تاريخ معيّن)
  const ROOMS_DEFAULT = 53;
  function roomsAt(day) {
    const r = kindRows("cluster_rooms").filter((x) => x.period_from <= day).sort((a, b) => (a.period_from < b.period_from ? -1 : a.period_from > b.period_from ? 1 : a.created_at < b.created_at ? -1 : 1)).pop();
    return r && r.summary.metrics && r.summary.metrics.rooms ? r.summary.metrics.rooms : ROOMS_DEFAULT;
  }
  // المواعيد وعدم الحضور: قيمة كل يوم موعد من أحدث تقرير يغطيه
  function apptDays() {
    const pick = {};
    const reps = ROWS.filter((r) => r.report_type === "appointments_daily").sort((a, b) => (a.created_at < b.created_at ? -1 : 1));
    for (const r of reps) for (const x of (r.summary || {}).days || []) pick[x.d] = { ...x, _rep: r };
    return pick;
  }
  /* الأقسام المساندة: تبقى في إجمالي المواعيد ولا تدخل في نسبة عدم الحضور (قرار 20-12-2026) */
  const SUPPORT_RE = /سحب الدم|التبرع بالدم|اشعة|الاشعة|الأشعة|تصوير|الماموجرام|الرعاية الصحية المنزلية|الرعاية المنزلية|^التخدير$|حديثي الولادة|تصريح حمل السلاح|اللياقة المهنية|العمالة الوافدة|فحص الوظائف/;
  const isSupport = (n) => SUPPORT_RE.test(String(n || "").trim());
  const isTriage = (n) => /فرز/.test(String(n || ""));
  // حضر/لم يحضر ليوم بعد استثناء المساندة (إن توفرت الأقسام، وإلا الأرقام الكلية)
  function dayNoshow(m) {
    if (Array.isArray(m.depts) && m.depts.length) {
      let at = 0, ns = 0, sat = 0, sns = 0;
      for (const x of m.depts) { if (isSupport(x[0])) { sat += x[1] || 0; sns += x[2] || 0; } else { at += x[1] || 0; ns += x[2] || 0; } }
      return { at, ns, sat, sns };
    }
    return { at: m.attended || 0, ns: m.noshow || 0, sat: 0, sns: 0 };
  }
  // متوسط يومي، أو وسيط إذا فيه يوم شاذ (انحراف أكبر من 3 × MAD عن الوسيط، من 5 أيام فأكثر)
  function noshowCentral(rates) {
    const v = rates.filter((x) => x.r != null);
    if (!v.length) return null;
    const srt = (a) => a.slice().sort((x, y) => x - y), med = (a) => { const t = srt(a), k = t.length >> 1; return t.length % 2 ? t[k] : (t[k - 1] + t[k]) / 2; };
    const vals = v.map((x) => x.r), mean = vals.reduce((x, y) => x + y, 0) / vals.length, md = med(vals);
    const mad = med(vals.map((x) => Math.abs(x - md))) * 1.4826;
    const out = vals.length >= 5 && mad > 0 ? v.filter((x) => Math.abs(x.r - md) > 3 * mad) : [];
    const r1 = (x) => Math.round(x * 10) / 10;
    return out.length ? { val: r1(md), note: "وسيط يومي (يوجد " + out.length + " يوم شاذ)" } : { val: r1(mean), note: "متوسط يومي (دون قيم شاذة)" };
  }
  window.OPDKpi = { roomsAt: (d) => roomsAt(d), apptsIn: (a, b) => { const p = apptDays(); let s = 0, n = 0; for (const k in p) if (k >= a && k <= b) { s += p[k].appointments || 0; n++; } return n ? s : null; } };
  const monthEnd = (mo) => { const d = D(mo + "-01"); return iso(new Date(d.getFullYear(), d.getMonth() + 1, 0)); };

  /* ---------- تجميع البيانات لفترة ---------- */
  let ROWS = [];
  // الإحالة العكسية: قيمة كل يوم من أحدث تقرير يغطيه (التقارير اليومية تراكمية)
  function reverseDays() {
    const pick = {};
    const reps = ROWS.filter((r) => IND.reverse.types.includes(r.report_type)).sort((a, b) => (a.period_to < b.period_to ? -1 : a.period_to > b.period_to ? 1 : a.created_at < b.created_at ? -1 : 1));
    for (const r of reps) {
      const s = r.summary || {};
      if (Array.isArray(s.days) && s.days.length) {
        for (const d of s.days) pick[d.d] = { in: d.in, out: d.out, rep: r };
      } else if (r.period_from === r.period_to) {
        const m = metricsOf(r);
        pick[r.period_to] = { in: m.incoming, out: m.outgoing, rep: r };
      }
    }
    return pick;
  }
  function deptDaysFor(day, rep) {
    return ((rep.summary || {}).deptDays || []).filter((x) => x.d === day);
  }

  function seriesPoints(ind, a, b) {
    // نقاط يومية (أو لكل تقرير) داخل الفترة: [{d, m:{...}}]
    if (ind === "reverse") {
      const days = reverseDays(), pts = [];
      for (let d = a; d <= b; d = add(d, 1)) if (days[d]) pts.push({ d, m: { incoming: days[d].in, outgoing: days[d].out }, rep: days[d].rep });
      return pts;
    }
    if (ind === "requests") {
      const pts = [];
      for (const r of kindRows("requests")) for (const x of r.summary.days || []) if (x.d >= a && x.d <= b) pts.push({ d: x.d, m: { renew: x.renew, modify: x.modify, cancel: x.cancel, total: x.renew + x.modify + x.cancel }, rep: r });
      return pts.sort((x, y) => (x.d < y.d ? -1 : 1));
    }
    if (ind === "rooms") {
      return kindRows("schedule").filter((r) => r.period_from <= b && r.period_to >= a)
        .sort((x, y) => (x.period_from < y.period_from ? -1 : 1))
        .map((r) => ({ d: r.period_from, m: r.summary.metrics || {}, rep: r }));
    }
    if (ind === "nextAvail") return [];
    if (ind === "assistant") {
      const byDay = {};
      for (const r of kindRows("assistant")) if (r.period_from >= a && r.period_from <= b && (!byDay[r.period_from] || byDay[r.period_from].created_at < r.created_at)) byDay[r.period_from] = r;
      return Object.values(byDay).sort((x, y) => (x.period_from < y.period_from ? -1 : 1)).map((r) => ({ d: r.period_from, m: r.summary.metrics || {}, rep: r }));
    }
    if (ind === "noshow") {
      const p = apptDays(), pts = [];
      for (let d = a; d <= b; d = add(d, 1)) if (p[d]) pts.push({ d, m: p[d] });
      return pts;
    }
    if (ind === "cluster") {
      const pts = ROWS.filter((r) => r.report_type === "referrals_daily" && r.period_to >= a && r.period_to <= b).map((r) => {
        const m = metricsOf(r);
        return { d: r.period_to, m: { routine_ok: m.routine_ok, routine_total: m.routine_total, urgent_ok: m.urgent_ok, urgent_total: m.urgent_total }, rep: r };
      });
      const ap = apptDays();
      for (let d = a; d <= b; d = add(d, 1)) if (ap[d]) pts.push({ d, m: { appointments: ap[d].appointments } });
      for (const r of kindRows("virtual")) if (r.period_from >= a && r.period_from <= b) pts.push({ d: r.period_from, m: r.summary.metrics || {}, rep: r });
      return pts.sort((x, y) => (x.d < y.d ? -1 : 1));
    }
    if (ind === "satisfaction") {
      return kindRows("satisfaction").filter((r) => r.period_from <= b && r.period_to >= a)
        .sort((x, y) => (x.period_from < y.period_from ? -1 : 1))
        .map((r) => ({ d: r.period_from, m: r.summary.metrics || {}, rep: r }));
    }
    return ROWS.filter((r) => (IND[ind].types || []).includes(r.report_type) && r.period_to >= a && r.period_to <= b)
      .sort((x, y) => (x.period_to < y.period_to ? -1 : 1))
      .map((r) => ({ d: r.period_to, m: metricsOf(r), rep: r }));
  }

  function aggregate(ind, pts) {
    if (!pts.length) return null;
    const sum = (k) => { let s = 0, n = 0; for (const p of pts) if (p.m[k] != null) { s += p.m[k]; n++; } return n ? s : null; };
    if (ind === "reverse") {
      // المؤشر يُحسب فقط على الأيام اللي فيها الواردة معروفة
      const out = sum("outgoing"), inc = sum("incoming");
      let outK = 0;
      for (const p of pts) if (p.m.incoming != null) outK += p.m.outgoing || 0;
      return { outgoing: out, incoming: inc, ratio: inc ? Math.round((outK / inc) * 1000) / 10 : null };
    }
    if (ind === "referrals") {
      const booked = sum("booked"), overdue = sum("overdue");
      let ok = 0, tot = 0, haveParts = false;
      for (const p of pts) if (p.m.routine_total != null) { haveParts = true; ok += (p.m.routine_ok || 0) + (p.m.urgent_ok || 0); tot += (p.m.routine_total || 0) + (p.m.urgent_total || 0); }
      const compliance = haveParts && tot ? Math.round((ok / tot) * 1000) / 10 : booked && overdue != null ? Math.round(((booked - overdue) / booked) * 1000) / 10 : null;
      const lastWait = [...pts].reverse().find((p) => p.m.waiting != null);
      const ut = sum("urgent_total"), uo = sum("urgent_ok"), rt = sum("routine_total"), ro = sum("routine_ok");
      const pc = (x, y) => (y ? Math.round((x / y) * 1000) / 10 : null);
      return { booked, overdue, warn14: sum("warn14"), compliance, waiting: lastWait ? lastWait.m.waiting : null, urgent5: pc(uo, ut), routine28: pc(ro, rt), urgent_total: ut };
    }
    if (ind === "cluster") {
      const pc = (x, y) => (x != null && y ? Math.round((x / y) * 1000) / 10 : null);
      const ro = sum("routine_ok"), rt = sum("routine_total"), uo = sum("urgent_ok"), ut = sum("urgent_total"), ap = sum("appointments"), vi = sum("virtual"), vt = sum("opdTotal");
      const rooms = roomsAt(pts[pts.length - 1].d);
      return { routine28: pc(ro, rt), urgent5: pc(uo, ut), perRoom: ap != null ? Math.round((ap / rooms) * 10) / 10 : null, virtualPct: pc(vi, vt), routine_ok: ro, routine_total: rt, urgent_ok: uo, urgent_total: ut, rooms, appointments: ap, virtual: vi, opdTotal: vt };
    }
    if (ind === "noshow") {
      let at = 0, ns = 0, sat = 0, sns = 0;
      const rates = [];
      for (const p of pts) { const d = dayNoshow(p.m); at += d.at; ns += d.ns; sat += d.sat; sns += d.sns; rates.push({ d: p.d, r: d.at + d.ns ? (d.ns / (d.at + d.ns)) * 100 : null }); }
      // بدون تسجيل وصول: من اليوم إذا موجود، وإلا من metrics.nocheckin للتقرير اللي يغطي الأيام
      let nc = sum("nocheckin");
      if (nc == null) {
        const reps = new Set(pts.map((p) => p.m._rep).filter(Boolean));
        for (const r of reps) { const v = ((r.summary || {}).metrics || {}).nocheckin; if (v != null) nc = (nc || 0) + num(v); }
      }
      const cen = pts.length > 1 ? noshowCentral(rates) : null;
      return { noshow_rate: at + ns ? Math.round((ns / (at + ns)) * 1000) / 10 : null, noshow: ns, attended: at, appointments: sum("appointments"), cancelled: sum("cancelled"), nocheckin: nc, central: cen ? cen.val : null, central_note: cen ? cen.note : "", support_at: sat, support_ns: sns };
    }
    if (ind === "rooms") {
      const u = sum("used"), v = sum("avail"), sl = sum("slots"), sn = sum("slots_new"), k = pts.length;
      const avg = (x) => (x == null ? null : Math.round(x / k));
      return { occupancy: u + v ? Math.round((u / (u + v)) * 1000) / 10 : null, used: avg(u), avail: avg(v), rooms: avg(sum("rooms")), slots: avg(sl), newShare: sl ? Math.round((sn / sl) * 1000) / 10 : null };
    }
    if (ind === "assistant") {
      const o = {};
      for (const k of ["unique", "answered", "unknown", "escalated", "links", "status_ok", "incomplete", "blocked"]) o[k] = sum(k);
      let req = null;
      for (const [k] of BOT_TYPES) { const v = sum(k); if (v != null) { req = (req || 0) + v; o[k] = v; } }
      o.requests = req;
      let inter = 0, haveI = false;
      for (const p of pts) {
        if (p.m.interactions != null) { inter += p.m.interactions; haveI = true; continue; }
        const parts = [p.m.answered, p.m.unknown].concat(BOT_TYPES.map(([k]) => p.m[k])).filter((v) => v != null);
        if (parts.length) { inter += parts.reduce((x, y) => x + y, 0); haveI = true; }
      }
      o.interactions = haveI ? inter : null;
      o.answer_rate = o.answered != null && (o.answered + (o.unknown || 0)) ? Math.round((o.answered / (o.answered + (o.unknown || 0))) * 1000) / 10 : null;
      return o;
    }
    if (ind === "requests") return { total: sum("total"), renew: sum("renew"), modify: sum("modify"), cancel: sum("cancel") };
    if (ind === "satisfaction") {
      const o = { n: sum("n") };
      let tn = 0, tt = 0;
      for (const a of AXES) { const n = sum(a + "_n"), t = sum(a + "_top") || 0; o[a] = n ? Math.round((t / n) * 1000) / 10 : null; if (n) { tn += n; tt += t; } }
      o.overall = tn ? Math.round((tt / tn) * 1000) / 10 : null;
      return o;
    }
    const o = {};
    for (const mt of IND.adaa.metrics) {
      if (mt.avg) { const v = pts.map((p) => p.m[mt.k]).filter((x) => x != null); o[mt.k] = v.length ? Math.round((v.reduce((s, x) => s + x, 0) / v.length) * 10) / 10 : null; }
      else o[mt.k] = sum(mt.k);
    }
    return o;
  }

  // تجميع النقاط في فترات للرسم: يومي حتى 31 يوم، أسبوعي حتى 6 أشهر، وإلا شهري
  function buckets(a, b, monthly) {
    const n = monthly ? 999 : span(a, b), out = [];
    if (n <= 31) { for (let d = a; d <= b; d = add(d, 1)) out.push([d, d]); }
    else if (n <= 186) { for (let d = a; d <= b; d = add(d, 7)) out.push([d, add(d, 6) > b ? b : add(d, 6)]); }
    else {
      let d = a;
      while (d <= b) { const e = D(d); const last = iso(new Date(e.getFullYear(), e.getMonth() + 1, 0)); out.push([d, last > b ? b : last]); d = add(last, 1); }
    }
    return out;
  }
  const unit = (a, b) => { if (IND[st.ind].monthly) return "شهر"; if (IND[st.ind].weekly) return "أسبوع"; const n = span(a, b); return n <= 31 ? "يوم" : n <= 186 ? "أسبوع" : "شهر"; };

  /* ---------- الحالة والفروقات ---------- */
  function status(mt, v) {
    if (mt.target == null || v == null) return null;
    if (mt.good === -1) {
      if (v <= mt.target) return ["ok", "✓ محقق"];
      if (v <= mt.target * 1.2) return ["warn", "! قريب من المستهدف"];
      return ["bad", "✕ غير محقق"];
    }
    if (v >= mt.target) return ["ok", "✓ محقق"];
    if (v >= mt.target * 0.8) return ["warn", "! قريب من المستهدف"];
    return ["bad", "✕ غير محقق"];
  }
  const tgtText = (mt) => "المستهدف " + mt.target + (mt.pct ? "%" : "") + (mt.good === -1 ? " فأقل" : " فأكثر");
  const show = (mt, v) => (v == null ? "—" : mt.pct ? v.toFixed(1).replace(/\.0$/, "") + "%" : mt.dec ? v.toFixed(1).replace(/\.0$/, "") : Math.round(v).toLocaleString("en-US"));
  function delta(mt, cur, prev) {
    if (cur == null || prev == null) return null;
    const diff = cur - prev;
    let txt;
    if (mt.pct) txt = (diff > 0 ? "+" : "") + diff.toFixed(1).replace(/\.0$/, "") + " نقطة";
    else txt = prev ? (diff > 0 ? "+" : "") + Math.round((diff / prev) * 100) + "%" : diff > 0 ? "+" + diff : String(diff);
    const dir = diff > 0 ? 1 : diff < 0 ? -1 : 0;
    const tone = !dir || !mt.good ? "flat" : dir === mt.good ? "up" : "down";
    return { txt, arrow: dir > 0 ? "↑" : dir < 0 ? "↓" : "→", tone };
  }

  /* ---------- الحالة العامة للواجهة ---------- */
  const st = { dom: "summary", ind: "reverse", metric: "ratio", from: "", to: "", cmp: "prev", preset: "30" };
  const domOf = (ind) => (DOMAINS.find((d) => d[2].includes(ind)) || DOMAINS[1])[0];

  function setPreset(p) {
    st.preset = p;
    const t = today();
    if (p === "7") { st.from = add(t, -6); st.to = t; }
    else if (p === "30") { st.from = add(t, -29); st.to = t; }
    else if (p === "month") { st.from = t.slice(0, 8) + "01"; st.to = t; }
    else if (p === "lastmonth") { const e = add(t.slice(0, 8) + "01", -1); st.from = e.slice(0, 8) + "01"; st.to = e; }
    else if (p === "quarter") { const m = Math.floor((+t.slice(5, 7) - 1) / 3) * 3 + 1; st.from = t.slice(0, 5) + String(m).padStart(2, "0") + "-01"; st.to = t; }
    else if (p === "year") { st.from = t.slice(0, 4) + "-01-01"; st.to = t; }
    $("d-from").value = st.from;
    $("d-to").value = st.to;
    for (const b of document.querySelectorAll("#d-presets button")) b.setAttribute("aria-pressed", b.dataset.p === p ? "true" : "false");
  }

  function cmpRange() {
    if (st.cmp === "year") return [shiftYear(st.from, -1), shiftYear(st.to, -1), "نفس الفترة من السنة الماضية"];
    if (st.cmp === "prev") { const n = span(st.from, st.to); return [add(st.from, -n), add(st.from, -1), "الفترة السابقة"]; }
    return null;
  }

  /* ---------- الرسم ---------- */
  /* ---------- المجالات ---------- */
  function drawDomains() {
    let bar = $("d-domains");
    if (!bar) { bar = node("div", undefined, "domains"); bar.id = "d-domains"; bar.setAttribute("role", "tablist"); $("dash").querySelector(".dash-bar").before(bar); }
    bar.replaceChildren();
    for (const [k, l] of DOMAINS) {
      const b = node("button", l); b.type = "button"; b.setAttribute("role", "tab"); b.setAttribute("aria-selected", String(st.dom === k));
      b.onclick = () => { st.dom = k; if (k !== "summary" && !DOMAINS.find((d) => d[0] === k)[2].includes(st.ind)) { st.ind = DOMAINS.find((d) => d[0] === k)[2][0]; st.metric = IND[st.ind].metrics[0].k; } render(); };
      bar.append(b);
    }
    const sel = $("d-ind"), list = st.dom === "summary" ? [] : DOMAINS.find((d) => d[0] === st.dom)[2];
    sel.replaceChildren(...list.map((k) => new Option(IND[k].label, k)));
    if (list.length) sel.value = st.ind;
    sel.parentElement.hidden = st.dom === "summary";
    const sum = st.dom === "summary";
    $("d-chart-title").parentElement.hidden = sum;
    $("d-chart").hidden = sum; $("d-legend").hidden = sum;
    if (sum) $("d-rank-sec").hidden = true;
  }

  /* ---------- البيانات المباشرة ---------- */
  const LIVE = {};
  async function liveData(a, b) {
    const key = a + "|" + b;
    if (LIVE[key]) return LIVE[key];
    const app = window.KPIApp;
    if (!app) return { error: "غير جاهز" };
    LIVE[key] = (async () => {
      const { data, error } = await app.api.functions.invoke("kpistats", { body: { from: a, to: b } });
      if (error || !data || !data.ok) { delete LIVE[key]; return { error: (data && data.error) || "تعذر تحميل البيانات المباشرة" }; }
      return data.data;
    })();
    return LIVE[key];
  }
  const liveVals = (indKey, d) => (d && !d.error ? IND[indKey].get(d.sheets || {}, d.live || {}) : null);
  function liveErrors(d) {
    if (!d) return [];
    if (d.error) return [d.error];
    const e = [];
    if (d.sheets && d.sheets.error) e.push("الشيتات: " + d.sheets.error);
    if (d.live && d.live.error) e.push("المنصة: " + d.live.error);
    return e;
  }

  /* ---------- بطاقة مؤشر (مشتركة) ---------- */
  /* [2026-12-27] تنزيل المؤشر المختار: نجمع أرقام البطاقات والتفصيل اليومي والتوزيعات وقت العرض */
  let EXP = { tiles: [], daily: null, lists: [] };
  function makeTile(indKey, mt, v, pv, cr, opts) {
    EXP.tiles.push([mt.l, show(mt, v), cr && !mt.nocmp ? show(mt, pv) : ""]);
    const t = node("article", undefined, "tile-k" + (opts && opts.sel ? " sel" : "") + (opts && opts.info ? " info" : ""));
    t.tabIndex = 0;
    if (opts && opts.over) t.append(node("div", opts.over, "tover"));
    const top = node("div", undefined, "ttop");
    top.append(node("div", mt.l, "tl"));
    const def = [mt.def, "المصدر: " + (IND[indKey].src || SRC[indKey] || "—")].filter(Boolean).join(" ");
    const q = node("button", "؟", "tq"); q.type = "button"; q.setAttribute("aria-label", "تعريف المؤشر"); q.setAttribute("aria-expanded", "false");
    const dd = node("div", def, "tdef"); dd.hidden = true;
    q.onclick = (e) => { e.stopPropagation(); dd.hidden = !dd.hidden; q.setAttribute("aria-expanded", String(!dd.hidden)); };
    top.append(q);
    const tv = node("div", show(mt, v), "tv");
    t.append(top, tv);
    if (window.OPDRoll) window.OPDRoll(tv, "kpi-" + indKey + "-" + mt.k);
    const s = status(mt, v);
    if (s) t.append(node("span", s[1], "pill " + s[0]));
    if (mt.target != null) t.append(node("div", tgtText(mt), "tm"));
    if (opts && opts.extra) t.append(node("div", opts.extra, "tm"));
    if (cr && !mt.nocmp) {
      const dl = delta(mt, v, pv), line = node("div", undefined, "tc");
      if (dl) line.append(node("span", dl.arrow + " " + dl.txt, "dl " + dl.tone), node("span", " مقابل " + show(mt, pv)));
      else line.append(node("span", "لا توجد بيانات للمقارنة"));
      t.append(line);
    }
    if (opts && opts.spark) t.append(opts.spark);
    t.append(dd);
    if (window.KPIApp && window.KPIApp.isAdmin() && !(opts && opts.noTarget)) {
      const eb = node("button", mt.target != null ? "تعديل المستهدف" : "إضافة مستهدف", "tedit"); eb.type = "button";
      eb.onclick = (e) => { e.stopPropagation(); editTarget(t, indKey, mt); };
      t.append(eb);
    }
    return t;
  }
  function editTarget(t, indKey, mt) {
    if (t.querySelector(".tform")) return;
    const f = node("div", undefined, "tform"), inp = node("input");
    inp.type = "number"; inp.step = "any"; inp.value = mt.target != null ? mt.target : ""; inp.setAttribute("aria-label", "المستهدف");
    const ok = node("button", "حفظ"), no = node("button", "إلغاء", "alt");
    ok.type = no.type = "button";
    f.append(inp, ok, no);
    f.onclick = (e) => e.stopPropagation();
    no.onclick = () => f.remove();
    ok.onclick = async () => {
      const v = inp.value === "" ? null : +inp.value;
      ok.disabled = true;
      const r = await saveTarget(indKey + "." + mt.k, v);
      if (r) { f.remove(); } else ok.disabled = false;
    };
    t.append(f); inp.focus();
  }
  let TARGETS = {};
  async function saveTarget(key, v) {
    const app = window.KPIApp; if (!app) return false;
    const next = { ...TARGETS }; if (v == null) delete next[key]; else next[key] = v;
    const old = ROWS.filter((r) => (r.summary || {}).kind === "targets");
    const u = app.user();
    const { error } = await app.api.from("opd_kpi_reports").insert({ report_type: "other", title: "مستهدفات لوحة المؤشرات", period_from: "2026-01-01", period_to: "2026-01-01", summary: { kind: "targets", metrics: next, items: [] }, file_path: "", uploaded_by: u.id });
    if (error) { alertLine(error.message); return false; }
    for (const r of old) await app.api.from("opd_kpi_reports").delete().eq("id", r.id);
    if (app.reload) await app.reload();
    return true;
  }
  const alertLine = (m) => { const p = $("d-period"); p.textContent = m; };
  function applyTargets(rows) {
    const r = rows.filter((x) => (x.summary || {}).kind === "targets").sort((a, b) => (a.created_at < b.created_at ? 1 : -1))[0];
    TARGETS = r ? r.summary.metrics || {} : {};
    for (const [ik, ind] of Object.entries(IND)) for (const mt of ind.metrics) {
      if (mt._t0 === undefined) mt._t0 = mt.target ?? null;
      const k = ik + "." + mt.k;
      mt.target = k in TARGETS ? TARGETS[k] : mt._t0;
      if (mt.target == null) delete mt.target;
    }
  }

  /* ---------- رسم صغير داخل البطاقة ---------- */
  function spark(vals) {
    const v = vals.filter((x) => x != null);
    if (v.length < 2) return null;
    const W = 120, H = 30, max = Math.max(...v), min = Math.min(...v), n = vals.length;
    const X = (i) => 2 + (i * (W - 4)) / (n - 1), Y = (x) => H - 3 - ((x - min) / (max - min || 1)) * (H - 6);
    let d = "", pen = false;
    vals.forEach((x, i) => { if (x == null) { pen = false; return; } d += (pen ? "L" : "M") + X(i).toFixed(1) + "," + Y(x).toFixed(1); pen = true; });
    const g = svg("svg", { viewBox: `0 0 ${W} ${H}`, class: "spark", "aria-hidden": "true" });
    g.append(svg("path", { d, class: "sp" }));
    const li = vals.map((x) => x != null).lastIndexOf(true);
    g.append(svg("circle", { cx: X(li), cy: Y(vals[li]), r: 2.5, class: "spd" }));
    return g;
  }
  function storedSpark(indKey, k) {
    return spark(buckets(st.from, st.to, IND[indKey].monthly).map(([x, y]) => { const ag = aggregate(indKey, seriesPoints(indKey, x, y)); return ag ? ag[k] : null; }));
  }
  function dailyArr(map, a, b) { const out = []; if (!map) return out; for (let d = a; d <= b; d = add(d, 1)) out.push({ a: d, b: d, v: map[d] || 0 }); return out; }

  /* ---------- الملخص التنفيذي ---------- */
  const SUMMARY = [["referrals", "compliance"], ["reverse", "ratio"], ["noshow", "noshow_rate"], ["ovd", "open"], ["esvc", "received"], ["esvc", "pending"], ["msgs", "sent"], ["msgs", "refuseRate"], ["ops", "pending"], ["ops", "prog"], ["pe", "openNow"], ["nc", "total"], ["satisfaction", "overall"], ["assistant", "answer_rate"]];
  let renderTok = 0;
  async function renderSummary(tok) {
    const cr = cmpRange();
    $("d-period").textContent = "الفترة: " + fmt(st.from) + " – " + fmt(st.to) + (cr ? " · المقارنة مع " + cr[2] : "");
    const tiles = $("d-tiles");
    tiles.replaceChildren(node("p", "جاري تحميل الملخص…", "empty"));
    const [cur, prev] = await Promise.all([liveData(st.from, st.to), cr ? liveData(cr[0], cr[1]) : null]);
    if (tok !== renderTok) return;
    tiles.replaceChildren();
    const errs = liveErrors(cur);
    for (const [ik, k] of SUMMARY) {
      const ind = IND[ik], mt = ind.metrics.find((m) => m.k === k);
      let v = null, pv = null, sp = null;
      if (ind.live) {
        const c = liveVals(ik, cur), p = cr ? liveVals(ik, prev) : null;
        v = c ? c[k] : null; pv = p ? p[k] : null;
        if (ind.daily && (k === "received" || k === "sent")) { const m = ind.daily(cur && cur.sheets || {}, cur && cur.live); if (m) sp = spark(dailyArr(m, st.from, st.to).map((x) => x.v)); }
      } else {
        const c = aggregate(ik, seriesPoints(ik, st.from, st.to)), p = cr ? aggregate(ik, seriesPoints(ik, cr[0], cr[1])) : null;
        v = c ? c[k] : null; pv = p ? p[k] : null;
        sp = storedSpark(ik, k);
      }
      const t = makeTile(ik, mt, v, pv, cr, { over: ind.label, spark: sp, noTarget: true });
      t.classList.add("sum");
      t.onclick = () => { st.dom = domOf(ik); st.ind = ik; st.metric = k; render(); window.scrollTo({ top: $("dash").offsetTop - 10, behavior: "smooth" }); };
      t.onkeydown = (e) => { if (e.key === "Enter") t.onclick(); };
      tiles.append(t);
    }
    if (errs.length) tiles.after(node("p", "تنبيه: " + errs.join(" · "), "page-note warnline"));
    const pr = node("button", "طباعة الملخص / حفظ PDF", "alt printbtn"); pr.type = "button";
    pr.onclick = () => { document.body.classList.add("print-dash"); window.print(); setTimeout(() => document.body.classList.remove("print-dash"), 500); };
    tiles.append(pr);
  }

  /* ---------- مؤشر مباشر ---------- */
  async function renderLive(tok) {
    const ind = IND[st.ind], cr = cmpRange();
    $("d-period").textContent = "الفترة: " + fmt(st.from) + " – " + fmt(st.to) + (cr ? " · المقارنة مع " + cr[2] + " (" + fmt(cr[0]) + " – " + fmt(cr[1]) + ")" : "") + " · بيانات مباشرة من المصدر";
    const tiles = $("d-tiles");
    tiles.replaceChildren(node("p", "جاري تحميل البيانات…", "empty"));
    $("d-chart").replaceChildren(); $("d-legend").replaceChildren(); $("d-rank").replaceChildren();
    const [cur, prev] = await Promise.all([liveData(st.from, st.to), cr ? liveData(cr[0], cr[1]) : null]);
    if (tok !== renderTok) return;
    const errs = liveErrors(cur);
    const c = liveVals(st.ind, cur), p = cr ? liveVals(st.ind, prev) : null;
    tiles.replaceChildren();
    if (!c) tiles.append(node("p", errs.length ? "تعذر تحميل البيانات: " + errs.join(" · ") : "لا توجد بيانات لهذه الفترة.", "empty"));
    else for (const mt of ind.metrics) {
      const v = c[mt.k];
      if (v == null && (!p || p[mt.k] == null)) continue;
      const t = makeTile(st.ind, mt, v, p ? p[mt.k] : null, cr, { sel: mt.k === st.metric });
      tiles.append(t);
    }
    // الرسم اليومي
    const tbar = $("d-chart-title").parentElement;
    const dm = ind.daily ? ind.daily(cur && cur.sheets || {}, cur && cur.live) : null;
    tbar.hidden = !dm; $("d-chart").hidden = !dm; $("d-legend").hidden = !dm;
    if (dm) {
      const pm = cr && ind.daily ? ind.daily(prev && prev.sheets || {}, prev && prev.live) : null;
      const curS = dailyArr(dm, st.from, st.to), prevS = pm ? dailyArr(pm, cr[0], cr[1]) : null;
      drawChart(cr, { mt: { k: "x", l: ind.dailyLabel || "يومياً", good: 0 }, cur: curS, prev: prevS, title: (ind.dailyLabel || "يومياً") + " — حسب يوم" });
    }
    // التوزيعات
    const sec = $("d-rank-sec"), box = $("d-rank");
    const lists = c ? ind.lists(cur.sheets || {}, cur.live || {}).filter((x) => x[1] && x[1].length) : [];
    sec.hidden = !lists.length;
    EXP.lists = lists;
    if (dm) { const curS = dailyArr(dm, st.from, st.to); EXP.daily = { title: (ind.dailyLabel || "يومياً") + " حسب اليوم", headers: ["التاريخ", ind.dailyLabel || "العدد"], rows: curS.map((x) => [x.a, x.v]) }; }
    if (c) tiles.append(exportBar());
    if (lists.length) {
      $("d-rank-title").textContent = "التوزيع — " + ind.label;
      box.replaceChildren(...lists.map(([title, rows]) => hbars(title, rows)));
    }
  }
  /* أعمدة أفقية: لون واحد، القيمة نص بجانب العمود، وتلميح عند المرور */
  function hbars(title, rows) {
    const wrap = node("div", undefined, "rank hb");
    wrap.append(node("h3", title));
    const tot = rows.reduce((s, r) => s + (+r[1] || 0), 0), max = Math.max(...rows.map((r) => +r[1] || 0), 1);
    for (const [label, n] of rows.slice(0, 12)) {
      const row = node("div", undefined, "hrow");
      const share = tot ? Math.round((n / tot) * 1000) / 10 : 0;
      row.title = label + ": " + n + " (" + share + "%)";
      const bar = node("div", undefined, "hbar"); const fill = node("i"); fill.style.width = Math.max(2, (n / max) * 100) + "%"; bar.append(fill);
      row.append(node("span", label, "hl"), bar, node("span", Number(n).toLocaleString("en-US") + " · " + share + "%", "hv"));
      wrap.append(row);
    }
    if (rows.length > 12) wrap.append(node("p", "+ " + (rows.length - 12) + " أخرى", "page-note"));
    return wrap;
  }

  function exportBar() {
    const bar = node("div", undefined, "printbtn ind-export");
    bar.style.cssText = "display:flex;gap:8px;flex-wrap:wrap;margin-top:12px;width:100%";
    const run = async (fmt2, btn) => {
      const ind = IND[st.ind]; if (!ind || !window.OPDExport) return;
      const cr = cmpRange();
      const sections = [];
      if (EXP.tiles.length) sections.push({ title: "ملخص " + ind.label, headers: cr ? ["المقياس", "القيمة", "المقارنة (" + cr[2] + ")"] : ["المقياس", "القيمة"], rows: EXP.tiles.map((r) => (cr ? r : r.slice(0, 2))) });
      if (EXP.daily && EXP.daily.rows.length) sections.push(EXP.daily);
      for (const [title, rows] of EXP.lists) sections.push({ title, headers: ["البند", "العدد"], rows: rows.map((r) => [r[0], +r[1] || 0]) });
      if (!sections.length) { $("d-period").append(node("span", " · لا توجد بيانات للتنزيل في هذه الفترة", "late")); return; }
      btn.disabled = true;
      try {
        const period = st.from + " — " + st.to, title = ind.label;
        if (fmt2 === "pdf") await window.OPDExport.downloadPDF(title, sections, period); else window.OPDExport.downloadExcel(title, sections, period);
      } catch (e) { $("d-period").append(node("span", " · تعذر التنزيل: " + (e.message || e), "late")); }
      btn.disabled = false;
    };
    const p = node("button", "تنزيل هذا المؤشر PDF", "alt"); p.type = "button"; p.onclick = () => run("pdf", p);
    const x = node("button", "تنزيل هذا المؤشر Excel", "alt"); x.type = "button"; x.onclick = () => run("excel", x);
    bar.append(p, x);
    return bar;
  }

  function render() {
    const tok = ++renderTok;
    EXP = { tiles: [], daily: null, lists: [] };
    drawDomains();
    for (const w of document.querySelectorAll(".warnline")) w.remove();
    if (st.dom === "summary") { $("d-tiles").after(followBox()); followBox().replaceChildren(); return renderSummary(tok); }
    const ind = IND[st.ind];
    if (!ind.metrics.some((m) => m.k === st.metric)) st.metric = ind.metrics[0].k;
    const msel = $("d-metric");
    msel.replaceChildren(...ind.metrics.filter((m) => !m.last).map((m) => new Option(m.l, m.k)));
    msel.value = st.metric;
    if (ind.live) { followBox().replaceChildren(); return renderLive(tok); }
    $("d-chart-title").parentElement.hidden = false; $("d-chart").hidden = false; $("d-legend").hidden = false;

    if (ind.soon) {
      $("d-period").textContent = "";
      $("d-tiles").replaceChildren(node("p", "قيد الإعداد: أقرب موعد زيارة جديدة، وأقرب موعد متابعة، والمتوسط لكل تخصص. سيُضاف هنا حال تحديد مصدر البيانات.", "empty"));
      $("d-chart").replaceChildren(); $("d-legend").replaceChildren(); $("d-chart-title").textContent = ""; $("d-rank-sec").hidden = true;
      return;
    }
    const cr = cmpRange();
    const cur = aggregate(st.ind, seriesPoints(st.ind, st.from, st.to));
    const prev = cr ? aggregate(st.ind, seriesPoints(st.ind, cr[0], cr[1])) : null;
    $("d-period").textContent = "الفترة: " + fmt(st.from) + " – " + fmt(st.to) + (cr ? " · المقارنة مع " + cr[2] + " (" + fmt(cr[0]) + " – " + fmt(cr[1]) + ")" : "");
    const allPts = seriesPoints(st.ind, "2020-01-01", today()), lastD = allPts.length ? allPts[allPts.length - 1].d : null;
    if (lastD) {
      const late = DAILY_IND.includes(st.ind) && lastD < add(today(), -3);
      const fl = node("span", " · آخر بيانات وردت: " + fmt(lastD) + (late ? " (متأخرة، تأكد من مصدرها)" : ""), late ? "late" : "");
      $("d-period").append(fl);
    }

    /* البطاقات */
    const tiles = $("d-tiles");
    tiles.replaceChildren();
    if (!cur) {
      tiles.append(node("p", "لا توجد تقارير محفوظة لهذه الفترة.", "empty"));
    } else {
      for (const mt of ind.metrics) {
        const v = cur[mt.k];
        if (v == null && (!prev || prev[mt.k] == null)) continue;
        const extra = st.ind === "noshow" && mt.k === "appointments" && cur.nocheckin ? "منها " + Math.round(cur.nocheckin).toLocaleString("en-US") + " بدون تسجيل وصول" : st.ind === "noshow" && mt.k === "central" ? (cur.central_note || "") : st.ind === "noshow" && mt.k === "noshow_rate" && cur.support_at != null ? "الأقسام المساندة خارج النسبة: حضر " + Math.round(cur.support_at).toLocaleString("en-US") + "، لم يحضر " + Math.round(cur.support_ns).toLocaleString("en-US") : "";
        const t = makeTile(st.ind, mt, v, prev ? prev[mt.k] : null, cr, { sel: mt.k === st.metric, extra });
        t.onclick = () => { if (!mt.last) { st.metric = mt.k; render(); } };
        tiles.append(t);
      }
    }

    if (cur) {
      const pts = seriesPoints(st.ind, st.from, st.to), ms = ind.metrics.filter((m) => pts.some((pt) => pt.m && pt.m[m.k] != null));
      if (pts.length && ms.length) EXP.daily = { title: ind.label + " حسب اليوم", headers: ["التاريخ", ...ms.map((m) => m.l)], rows: pts.map((pt) => [pt.d, ...ms.map((m) => (pt.m[m.k] == null || !Number.isFinite(+pt.m[m.k]) ? "" : Math.round(+pt.m[m.k] * 10) / 10))]) };
      tiles.append(exportBar());
    }
    drawFollow();
    drawChart(cr);
    drawRanking(cr);
  }

  /* ---------- متابعة المتجاوز ومؤشر نمر (تقرير الإحالات اليومي: data.pending / data.nmr / data.overdueTop) ---------- */
  function followBox() {
    let box = $("d-follow");
    if (!box) { box = node("div", undefined, "follow"); box.id = "d-follow"; $("d-tiles").after(box); }
    return box;
  }
  function drawFollow() {
    const box = followBox();
    box.replaceChildren();
    if (st.ind !== "referrals") return;
    const reps = ROWS.filter((r) => r.report_type === "referrals_daily" && r.period_to >= st.from && r.period_to <= st.to)
      .sort((a, b) => (a.period_to < b.period_to ? -1 : a.period_to > b.period_to ? 1 : a.created_at < b.created_at ? -1 : 1));
    const S = (r) => r.summary || {};
    const lastWith = (k) => [...reps].reverse().find((r) => S(r)[k] && typeof S(r)[k] === "object");
    const lp = lastWith("pending"), ln = lastWith("nmr"), lt = [...reps].reverse().find((r) => S(r).overdueTop);
    if (!lp && !ln && !lt) return;
    const head = node("h3", "متابعة المتجاوز (آخر تقرير في الفترة)", "follow-h");
    const tiles = node("div", undefined, "tiles");
    const card = (label, value, lines, tone) => {
      const t = node("article", undefined, "tile-k info" + (tone ? " " + tone : ""));
      t.append(node("div", label, "tl"), node("div", value, "tv"));
      for (const l of lines.filter(Boolean)) t.append(node("div", l, "tm"));
      tiles.append(t);
      return t;
    };
    const n = (v) => (num(v) == null ? "—" : num(v).toLocaleString("en-US"));
    if (lp) {
      const p = S(lp).pending, due3 = num(p.due3) || 0;
      const t = card("المتجاوز لم يُعالج", n(p.open), [p.nearestDue ? "أقرب مهلة: " + fmt(p.nearestDue) : "", due3 ? due3 + " مهلتها خلال 3 أيام" : "", "حسب تقرير " + fmt(lp.period_to)], due3 > 0 ? "alert" : "");
      if (due3 > 0) t.insertBefore(node("span", "تنتهي مهلته قريباً", "pill bad"), t.children[2] || null);
      const d = card("حركة اليوم", n(p.resolvedTodayAll) + " حُلّ", ["جديد اليوم: " + n(p.newToday), "انتهت مهلته: " + n(p.expiredToday)], "");
      d.classList.add("wide");
      const pts = reps.filter((r) => S(r).pending && typeof S(r).pending === "object").map((r) => ({ d: r.period_to, open: num(S(r).pending.open), res: num(S(r).pending.resolvedTodayAll) }));
      const byDay = {};
      for (const x of pts) byDay[x.d] = x;
      const series = Object.values(byDay).sort((a, b) => (a.d < b.d ? -1 : 1));
      if (series.length) d.append(miniChart(series));
    }
    if (lt) card("أكثر عيادة تجاوز", S(lt).overdueTop, ["حسب تقرير " + fmt(lt.period_to)], "");
    if (ln) {
      const m = S(ln).nmr, pr = num(m.preemptRate), it = num(m.inTimeRate);
      card("مؤشر نمر", pr == null ? "—" : pr.toFixed(1).replace(/\.0$/, "") + "%", ["حُلّت قبل التذكرة", "انقدّمت ضمن المهلة: " + (it == null ? "—" : "\u2066" + it.toFixed(1).replace(/\.0$/, "") + "%\u2069"), "آخر دفعة: " + (m.received ? fmt(m.received) : "—") + (m.tickets != null ? " · " + n(m.tickets) + " تذكرة" : "")], "");
    }
    box.append(head, tiles);
  }
  function miniChart(series) {
    const W = 320, H = 130, L = 30, R = 18, T = 12, B = 22;
    const wrap = node("div", undefined, "mini");
    const vals = series.flatMap((x) => [x.open, x.res]).filter((v) => v != null);
    const max = Math.max(1, ...vals);
    const n = series.length;
    const X = (i) => (n === 1 ? L + (W - L - R) / 2 : L + (i * (W - L - R)) / (n - 1));
    const Y = (v) => T + (H - T - B) * (1 - v / max);
    const g = svg("svg", { viewBox: `0 0 ${W} ${H}`, role: "img", "aria-label": "المفتوح والمنحل بالأيام", class: "chart-svg" });
    for (let i = 0; i <= 2; i++) { const v = (max * i) / 2, y = Y(v); g.append(svg("line", { x1: L, x2: W - R, y1: y, y2: y, class: "grid" })); const tx = svg("text", { x: L - 6, y: y + 4, class: "ax", "text-anchor": "end" }); tx.textContent = String(Math.round(v)); g.append(tx); }
    const line = (k, cls) => {
      let d = "", pen = false;
      series.forEach((p, i) => { if (p[k] == null) { pen = false; return; } d += (pen ? "L" : "M") + X(i).toFixed(1) + "," + Y(p[k]).toFixed(1); pen = true; });
      if (d) g.append(svg("path", { d, class: "line " + cls }));
      series.forEach((p, i) => { if (p[k] != null) g.append(svg("circle", { cx: X(i), cy: Y(p[k]), r: 3, class: "mdot " + cls })); });
    };
    line("open", "cur");
    line("res", "res");
    const step = Math.max(1, Math.ceil(n / 5));
    series.forEach((p, i) => { if (i % step && i !== n - 1) return; const tx = svg("text", { x: X(i), y: H - 6, class: "ax", "text-anchor": "middle" }); tx.textContent = fmtShort(p.d); g.append(tx); });
    const lg = node("div", undefined, "legend");
    const key = (cls, t) => { const s = node("span", undefined, "lk"); s.append(node("i", undefined, cls), node("span", t)); return s; };
    lg.append(key("k-cur", "المفتوح"), key("k-res", "حُلّ"));
    wrap.append(g, lg);
    return wrap;
  }

  function chartSeries(a, b) {
    if (IND[st.ind].weekly) return seriesPoints(st.ind, a, b).map((p) => ({ a: p.rep.period_from, b: p.rep.period_to, v: aggregate(st.ind, [p])[st.metric] }));
    return buckets(a, b, IND[st.ind].monthly).map(([x, y]) => {
      const ag = aggregate(st.ind, seriesPoints(st.ind, x, y));
      return { a: x, b: y, v: ag ? ag[st.metric] : null };
    });
  }

  function drawChart(cr, ov) {
    const box = $("d-chart");
    box.replaceChildren();
    const mt = ov ? ov.mt : IND[st.ind].metrics.find((m) => m.k === st.metric);
    const cur = ov ? ov.cur : chartSeries(st.from, st.to);
    const prev = ov ? ov.prev : cr ? chartSeries(cr[0], cr[1]) : null;
    $("d-chart-title").textContent = ov ? ov.title : mt.l + " — حسب " + unit(st.from, st.to);
    const vals = cur.map((p) => p.v).concat(prev ? prev.map((p) => p.v) : []).filter((v) => v != null);
    if (!vals.length) { box.append(node("p", "لا توجد بيانات للرسم في هذه الفترة.", "empty")); $("d-legend").replaceChildren(); return; }

    const W = Math.max(300, Math.round(box.clientWidth || 760)), H = W < 500 ? 220 : 260, L = 44, R = 12, T = 22, B = 30;
    const nice = (v) => { const p = Math.pow(10, Math.floor(Math.log10(v))); for (const m of [1, 2, 2.5, 5, 10]) if (m * p >= v) return m * p; return 10 * p; };
    let max = Math.max(...vals, mt.target || 0) * 1.08;
    max = max <= 0 ? 1 : nice(max);
    if (mt.pct && max > 100 && Math.max(...vals) <= 100) max = 100;
    const n = cur.length;
    const X = (i) => (n === 1 ? L + (W - L - R) / 2 : L + (i * (W - L - R)) / (n - 1));
    const Y = (v) => T + (H - T - B) * (1 - v / max);
    const g = svg("svg", { viewBox: `0 0 ${W} ${H}`, role: "img", "aria-label": mt.l, class: "chart-svg" });

    // شبكة أفقية خفيفة + قيم المحور
    for (let i = 0; i <= 4; i++) {
      const v = (max * i) / 4, y = Y(v);
      g.append(svg("line", { x1: L, x2: W - R, y1: y, y2: y, class: "grid" }));
      const tx = svg("text", { x: L - 8, y: y + 4, class: "ax", "text-anchor": "end" });
      tx.textContent = (Math.round(v * 10) / 10).toLocaleString("en-US") + (mt.pct ? "%" : "");
      g.append(tx);
    }
    // المستهدف
    if (mt.target != null) {
      const y = Y(mt.target);
      g.append(svg("line", { x1: L, x2: W - R, y1: y, y2: y, class: "target" }));
      const tx = svg("text", { x: L + 4, y: y - 6, class: "ax tgt", "text-anchor": "end", direction: "rtl" });
      tx.textContent = "المستهدف " + mt.target + "%";
      g.append(tx);
    }
    // تسميات المحور الأفقي (بحد أقصى 8)
    const step = Math.max(1, Math.ceil(n / (W < 500 ? 4 : 8)));
    cur.forEach((p, i) => {
      if (i % step && !(i === n - 1 && (n - 1) % step >= step / 2)) return;
      const tx = svg("text", { x: X(i), y: H - 10, class: "ax", "text-anchor": "middle" });
      tx.textContent = fmtShort(p.a);
      g.append(tx);
    });

    const path = (pts, cls) => {
      let d = "", pen = false;
      pts.forEach((p, i) => {
        if (p.v == null || i >= n) { pen = false; return; }
        d += (pen ? "L" : "M") + X(i).toFixed(1) + "," + Y(p.v).toFixed(1);
        pen = true;
      });
      if (d) g.append(svg("path", { d, class: cls }));
    };
    if (prev) path(prev, "line prev");
    path(cur, "line cur");
    const dots = n <= 31;
    cur.forEach((p, i) => { if (p.v != null && (dots || i === n - 1)) g.append(svg("circle", { cx: X(i), cy: Y(p.v), r: 4, class: "dot" })); });
    // قيمة آخر نقطة
    const lastI = cur.map((p) => p.v).lastIndexOf(cur.filter((p) => p.v != null).slice(-1)[0]?.v);
    if (lastI >= 0) {
      const tx = svg("text", { x: X(lastI), y: Y(cur[lastI].v) - 10, class: "val", "text-anchor": lastI > n / 2 ? "end" : "start" });
      tx.textContent = show(mt, cur[lastI].v);
      g.append(tx);
    }

    // طبقة التمرير: خط عمودي + تلميح
    const cross = svg("line", { y1: T, y2: H - B, class: "cross", visibility: "hidden" });
    g.append(cross);
    const tip = node("div", undefined, "tip");
    tip.hidden = true;
    const hit = svg("rect", { x: L, y: T, width: W - L - R, height: H - T - B, fill: "transparent" });
    const move = (ev) => {
      const r = g.getBoundingClientRect();
      const x = ((ev.clientX - r.left) / r.width) * W;
      const i = n === 1 ? 0 : Math.max(0, Math.min(n - 1, Math.round(((x - L) / (W - L - R)) * (n - 1))));
      cross.setAttribute("x1", X(i)); cross.setAttribute("x2", X(i)); cross.setAttribute("visibility", "visible");
      const p = cur[i], q = prev ? prev[i] : null;
      tip.replaceChildren(node("strong", p.a === p.b ? fmt(p.a) : fmt(p.a) + " – " + fmt(p.b)), node("div", "الحالية: " + show(mt, p.v)));
      if (q) tip.append(node("div", "المقارنة: " + show(mt, q.v) + " (" + (q.a === q.b ? fmt(q.a) : fmt(q.a) + " – " + fmt(q.b)) + ")"));
      tip.hidden = false;
      const px = (X(i) / W) * r.width;
      tip.style.left = Math.min(Math.max(px - 90, 0), r.width - 180) + "px";
    };
    hit.addEventListener("pointermove", move);
    hit.addEventListener("pointerleave", () => { tip.hidden = true; cross.setAttribute("visibility", "hidden"); });
    g.append(hit);
    box.append(g, tip);

    // مفتاح الرسم
    const lg = $("d-legend");
    lg.replaceChildren();
    const key = (cls, t) => { const s = node("span", undefined, "lk"); s.append(node("i", undefined, cls), node("span", t)); return s; };
    lg.append(key("k-cur", "الفترة المختارة"));
    if (prev) lg.append(key("k-prev", cr[2]));
    if (mt.target != null) lg.append(key("k-tgt", "المستهدف"));
  }

  /* ترتيب الأقسام — الإحالة العكسية: أعلى 3 وأقل 3 حسب نسبة الصادرة إلى الواردة */
  function deptTotals(a, b) {
    const days = reverseDays(), m = {};
    let have = false;
    for (let d = a; d <= b; d = add(d, 1)) {
      if (!days[d]) continue;
      for (const x of deptDaysFor(d, days[d].rep)) {
        have = true;
        const o = (m[x.name] ??= { name: x.name, in: 0, out: 0, inKnown: false });
        if (x.in != null) { o.in += x.in; o.out += x.out || 0; o.inKnown = true; }
      }
    }
    return have ? Object.values(m) : null;
  }
  function drawRanking(cr) {
    const sec = $("d-rank-sec"), box = $("d-rank");
    box.replaceChildren();
    if (st.ind === "requests") return drawReasons(cr);
    if (st.ind === "noshow") return drawNoshow(cr);
    if (st.ind === "assistant") return drawBotTypes(cr);
    if (st.ind !== "reverse") { sec.hidden = true; return; }
    sec.hidden = false;
    $("d-rank-title").textContent = "ترتيب الأقسام — مؤشر الإحالة العكسية";
    const cur = deptTotals(st.from, st.to);
    const prev = cr ? deptTotals(cr[0], cr[1]) : null;
    if (!cur) { box.append(node("p", "تفاصيل الأقسام غير متوفرة لهذه الفترة.", "empty")); return; }
    const MIN = 10;
    const rated = cur.filter((x) => x.inKnown && x.in >= MIN).map((x) => ({ ...x, r: (x.out / x.in) * 100 }));
    const pr = Object.fromEntries((prev || []).filter((x) => x.inKnown && x.in >= MIN).map((x) => [x.name, (x.out / x.in) * 100]));
    if (rated.length < 2) { box.append(node("p", "عدد الأقسام بواردة كافية (" + MIN + " فأكثر) قليل في هذه الفترة.", "empty")); return; }
    rated.sort((a, b) => b.r - a.r);
    const mt = IND.reverse.metrics[0];
    const table = (title, list) => {
      const wrap = node("div", undefined, "rank");
      wrap.append(node("h3", title));
      const t = node("table");
      const hr = node("tr");
      for (const h of ["القسم", "الصادرة", "الواردة", "المؤشر", cr ? "التغيّر" : ""]) if (h !== "") hr.append(node("th", h));
      t.append(hr);
      for (const x of list) {
        const tr = node("tr");
        const s = status(mt, x.r);
        const rc = node("td");
        rc.append(node("span", show(mt, x.r), "rv"), node("span", s ? " " + s[1].split(" ")[0] : "", "rs " + (s ? s[0] : "")));
        tr.append(node("td", x.name, "nm"), node("td", String(x.out)), node("td", String(x.in)), rc);
        if (cr) {
          const dl = pr[x.name] != null ? delta(mt, x.r, pr[x.name]) : null;
          tr.append(node("td", dl ? dl.arrow + " " + dl.txt : "—", dl ? "dl " + dl.tone : ""));
        }
        t.append(tr);
      }
      wrap.append(t);
      return wrap;
    };
    box.append(table("الأعلى", rated.slice(0, 3)), table("الأقل", rated.slice(-3).reverse()));
    box.append(node("p", "يشمل الأقسام التي وصلها " + MIN + " إحالات واردة فأكثر في الفترة.", "page-note"));
  }

  /* عدم الحضور لكل تخصص ولكل طبيب */
  function noshowBy(a, b, key, filt) {
    const p = apptDays(), m = {};
    let have = false;
    for (let d = a; d <= b; d = add(d, 1)) {
      if (!p[d]) continue;
      for (const x of p[d][key] || []) {
        const doc = key === "docs";
        const [name, dept, at, ns, ot] = doc ? x : [x[0], "", x[1], x[2], x[3]];
        if (filt && !filt(name)) continue;
        have = true;
        const o = (m[name] ??= { name, dept, at: 0, ns: 0, tot: 0 });
        o.at += at || 0; o.ns += ns || 0; o.tot += (at || 0) + (ns || 0) + (ot || 0);
        if (dept) o.dept = dept;
      }
    }
    return have ? Object.values(m).map((o) => ({ ...o, sup: isSupport(key === "docs" ? o.dept : key === "clinics" ? o.name : o.name), r: o.at + o.ns ? (o.ns / (o.at + o.ns)) * 100 : null })) : null;
  }
  const hasClinics = (a, b) => { const p = apptDays(); for (let d = a; d <= b; d = add(d, 1)) if (p[d] && Array.isArray(p[d].clinics) && p[d].clinics.length) return true; return false; };
  function drawNoshow(cr) {
    const sec = $("d-rank-sec"), box = $("d-rank");
    sec.hidden = false;
    $("d-rank-title").textContent = "عدم الحضور لكل تخصص ولكل طبيب";
    box.replaceChildren();
    const mt = { pct: true, good: -1 };
    const table = (title, key, isDoc, filt) => {
      const cur = noshowBy(st.from, st.to, key, filt);
      const wrap = node("div", undefined, "rank");
      wrap.append(node("h3", title));
      if (!cur) { wrap.append(node("p", isDoc ? "أسماء الأطباء غير متوفرة في ملف موعد لهذه الفترة." : "لا توجد بيانات لهذه الفترة.", "empty")); return wrap; }
      const prev = cr ? Object.fromEntries((noshowBy(cr[0], cr[1], key, filt) || []).map((x) => [x.name, x.r])) : {};
      const t = node("table"), hr = node("tr");
      for (const h of (isDoc ? ["الطبيب", "التخصص"] : ["التخصص"]).concat(["المواعيد", "حضر", "لم يحضر", "النسبة"], cr ? ["التغيّر"] : [])) hr.append(node("th", h));
      t.append(hr);
      const rated = cur.filter((x) => x.r != null && !x.sup).sort((p, q) => q.r - p.r || q.tot - p.tot);
      const unrated = cur.filter((x) => (x.r == null || x.sup) && x.tot > 0).sort((p, q) => q.tot - p.tot);
      for (const x of rated.concat(unrated)) {
        const tr = node("tr");
        tr.append(node("td", x.name, "nm"));
        if (isDoc) tr.append(node("td", x.dept || "—"));
        tr.append(node("td", String(x.tot)), node("td", String(x.at)), node("td", String(x.ns)), node("td", x.sup ? "—" : show(mt, x.r)));
        if (cr) { const dl = x.r != null && !x.sup && prev[x.name] != null ? delta(mt, x.r, prev[x.name]) : null; tr.append(node("td", dl ? dl.arrow + " " + dl.txt : "—", dl ? "dl " + dl.tone : "")); }
        t.append(tr);
      }
      { const base = cur.filter((x) => !x.sup), A = base.reduce((q, x) => q + x.at, 0), N = base.reduce((q, x) => q + x.ns, 0), T = base.reduce((q, x) => q + x.tot, 0), tr = node("tr", undefined, "tot");
        tr.append(node("td", "الإجمالي بدون المساندة", "nm"));
        if (isDoc) tr.append(node("td", "—"));
        tr.append(node("td", String(T)), node("td", String(A)), node("td", String(N)), node("td", A + N ? show(mt, (N / (A + N)) * 100) : "—"));
        if (cr) tr.append(node("td", "—"));
        t.append(tr); }
      wrap.append(t);
      return wrap;
    };
    if (hasClinics(st.from, st.to)) box.append(table("عيادات الفرز", "clinics", false, isTriage), table("العيادات التخصصية", "clinics", false, (n) => !isTriage(n) && !isSupport(n)));
    else box.append(node("p", "فصل عيادات الفرز عن التخصصية يظهر عند وصول اسم العيادة في تقرير موعد اليومي.", "page-note"));
    box.append(table("حسب التخصص", "depts", false), table("حسب الطبيب", "docs", true));
    box.append(node("p", "الأقسام المساندة (سحب الدم، التبرع بالدم، الأشعة والتصوير والماموجرام، الرعاية المنزلية، التخدير، حديثي الولادة، فحص تصريح السلاح، اللياقة المهنية، العمالة الوافدة، فحص الوظائف) تبقى في إجمالي المواعيد وتظهر بعددها فقط، ولا تدخل في النسبة ولا في الترتيب.", "page-note"));
    box.append(node("p", "مرتبة من الأعلى نسبة عدم حضور. النسبة = لم يحضر ÷ (حضر + لم يحضر)، والملغاة والمعاد جدولتها والأقسام المساندة مستبعدة من النسبة. الإجمالي اليومي يظهر متوسطاً، ويتحول إلى وسيط إذا وُجد يوم شاذ.", "page-note"));
  }

  /* المساعد الذكي: الطلبات حسب النوع */
  function drawBotTypes(cr) {
    const sec = $("d-rank-sec"), box = $("d-rank");
    sec.hidden = false;
    $("d-rank-title").textContent = "الطلبات التي رفعها المساعد حسب النوع";
    box.replaceChildren();
    const cur = aggregate("assistant", seriesPoints("assistant", st.from, st.to));
    const prev = cr ? aggregate("assistant", seriesPoints("assistant", cr[0], cr[1])) : null;
    if (!cur || cur.requests == null) { box.append(node("p", "لا توجد بيانات لهذه الفترة.", "empty")); return; }
    const wrap = node("div", undefined, "rank"), t = node("table"), hr = node("tr");
    for (const h of ["النوع", "العدد", "النسبة"].concat(cr ? ["التغيّر"] : [])) hr.append(node("th", h));
    t.append(hr);
    const mt = { good: 0 };
    for (const [k, l] of BOT_TYPES.slice().sort((x, y) => (cur[y[0]] || 0) - (cur[x[0]] || 0))) {
      const v = cur[k] || 0, tr = node("tr");
      tr.append(node("td", l, "nm"), node("td", v.toLocaleString("en-US")), node("td", cur.requests ? ((v / cur.requests) * 100).toFixed(1) + "%" : "—"));
      if (cr) { const dl = prev && prev[k] != null ? delta(mt, v, prev[k]) : null; tr.append(node("td", dl ? dl.arrow + " " + dl.txt : "—", dl ? "dl " + dl.tone : "")); }
      t.append(tr);
    }
    wrap.append(t);
    box.append(wrap, node("p", "أرقام يومية يرسلها المساعد كل ليلة، دون أي نص محادثات أو بيانات مرضى. تبدأ المحادثات الفريدة من يوم إضافة عدادها؛ وقبله كانت «التفاعلات المخدومة» عدد رسائل لا أشخاص. الرقم الرسمي للطلبات في الشيت بعمود «مصدر الطلب».", "page-note"));
  }

  /* أسباب عدم الحضور كما ذكرها المراجع في طلبات التجديد (بالأشهر اللي تشملها الفترة) */
  function reasonsFor(a, b) {
    const m = {};
    let have = false;
    for (const r of kindRows("requests")) {
      if (!(r.period_from <= b && r.period_to >= a)) continue;
      for (const [k, v] of Object.entries(r.summary.reasons || {})) { m[k] = (m[k] || 0) + v; have = true; }
    }
    return have ? m : null;
  }
  function drawReasons(cr) {
    const sec = $("d-rank-sec"), box = $("d-rank");
    sec.hidden = false;
    $("d-rank-title").textContent = "أسباب عدم الحضور (من طلبات التجديد)";
    box.replaceChildren();
    const cur = reasonsFor(st.from, st.to), prev = cr ? reasonsFor(cr[0], cr[1]) : null;
    if (!cur) { box.append(node("p", "لا توجد بيانات لهذه الفترة.", "empty")); return; }
    const tot = Object.values(cur).reduce((x, y) => x + y, 0), ptot = prev ? Object.values(prev).reduce((x, y) => x + y, 0) : 0;
    const wrap = node("div", undefined, "rank");
    const t = node("table"), hr = node("tr");
    for (const h of ["السبب", "العدد", "النسبة"].concat(cr ? ["التغيّر"] : [])) hr.append(node("th", h));
    t.append(hr);
    const mt = { pct: true, good: -1 };
    for (const [k, v] of Object.entries(cur).sort((x, y) => y[1] - x[1])) {
      const tr = node("tr"), sh = (v / tot) * 100;
      tr.append(node("td", k.replace(/[.:]$/, ""), "nm"), node("td", v.toLocaleString("en-US")), node("td", sh.toFixed(1) + "%"));
      if (cr) { const dl = prev && ptot && prev[k] != null ? delta(mt, sh, (prev[k] / ptot) * 100) : null; tr.append(node("td", dl ? dl.arrow + " " + dl.txt : "—", dl ? "dl " + dl.tone : "")); }
      t.append(tr);
    }
    wrap.append(t);
    box.append(wrap, node("p", "الأسباب محسوبة بالشهر كاملاً للأشهر التي تشملها الفترة.", "page-note"));
  }

  /* ---------- التشغيل ---------- */
  function init() {
    $("d-ind").onchange = (e) => { st.ind = e.target.value; st.metric = IND[st.ind].metrics[0].k; render(); };
    $("d-metric").onchange = (e) => { st.metric = e.target.value; render(); };
    $("d-cmp").onchange = (e) => { st.cmp = e.target.value; render(); };
    for (const b of document.querySelectorAll("#d-presets button")) b.onclick = () => { setPreset(b.dataset.p); render(); };
    const custom = () => {
      if (!$("d-from").value || !$("d-to").value) return;
      st.from = $("d-from").value; st.to = $("d-to").value;
      if (st.to < st.from) [st.from, st.to] = [st.to, st.from];
      setPreset("custom");
      $("d-from").value = st.from; $("d-to").value = st.to;
      render();
    };
    $("d-from").onchange = custom;
    $("d-to").onchange = custom;
    const q = new URLSearchParams(location.search).get("ind");
    if (q && IND[q]) {
      st.ind = q;
      st.dom = domOf(q);
      st.metric = IND[q].metrics[0].k;
      if (IND[q].monthly) { setPreset("year"); return; }
    }
    setPreset("30");
  }
  init();
  // تقرير بنفس النوع والفترة يُحسب مرة وحدة (الأحدث)، حتى لو بقيت نسخة قديمة مرفوعة
  function latestOnly(rows) {
    const keep = new Map(), out = [];
    for (const r of rows) {
      if (r.report_type === "other") { out.push(r); continue; }
      const k = r.report_type + "|" + r.period_from + "|" + r.period_to, o = keep.get(k);
      if (!o || o.created_at < r.created_at) keep.set(k, r);
    }
    return out.concat([...keep.values()]);
  }
  window.addEventListener("kpi:data", (e) => { ROWS = latestOnly(e.detail || []); applyTargets(ROWS); render(); });
})();
