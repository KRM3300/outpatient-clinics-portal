/* مؤشرات أداء الموسّعة — يقرأ summary.adaa_ext من تقارير adaa_weekly (يحسبها kpis/adaa-calc.js داخل متصفح المستشفى).
   أرقام مجمّعة فقط: أسماء العيادات والأطباء، بدون أي بيانات مرضى. (قرار المدير 2026-12-23) */
(() => {
  const dash = document.getElementById("dash");
  if (!dash) return;
  const box = document.createElement("section");
  box.className = "card";
  box.id = "adaa-ext";
  const TABS = [["start", "بداية الأطباء"], ["walkin", "الإضافات"], ["noshow", "لم يدخل والمؤجل"], ["full", "فترات كاملة مؤجلة"], ["clinics", "العيادات"], ["peak", "ساعات الذروة"], ["old", "فوق 65"], ["dx", "التشخيصات"]];
  box.innerHTML = `<h2>مؤشرات أداء التفصيلية (فيدا)</h2>
  <p class="muted">من ملف أداء الأسبوعي. الأوقات بتوقيت الرياض، والفترات تبدأ 7:30 و11:30 و3:30. المريض الذي لم يدخل يُنسب إلى الطبيب الذي كشف أغلب مرضى العيادة والفترة نفسيهما.</p>
  <div class="filters">
    <label>الأسبوع <select id="ax-week"></select></label>
    <label>العيادة <select id="ax-clinic"><option value="">كل العيادات</option></select></label>
    <label>الفترة <select id="ax-p"><option value="">كل الفترات</option><option>7:30</option><option>11:30</option><option>3:30</option></select></label>
    <label>الطبيب <input id="ax-q" type="search" placeholder="اسم الطبيب" /></label>
    <button id="ax-xls" type="button" class="alt">تصدير Excel</button>
  </div>
  <div class="ax-tabs" role="tablist"></div>
  <p class="muted" id="ax-note"></p>
  <div class="tw" id="ax-body"></div>`;
  (document.getElementById("adaa-detail") || dash).after(box);
  const st = document.createElement("style");
  st.textContent = "#adaa-ext .tw{overflow-x:auto}#adaa-ext table{width:100%;border-collapse:collapse}#adaa-ext th,#adaa-ext td{padding:6px 8px;border-bottom:1px solid var(--line,#d9e4e8);text-align:right;white-space:nowrap}#adaa-ext .filters label{display:grid;gap:4px;font-size:.85rem;flex:1 1 140px}#adaa-ext .ax-tabs{display:flex;flex-wrap:wrap;gap:6px;margin:10px 0}#adaa-ext .ax-tabs button[aria-selected=true]{background:#0b4f3f !important;color:#fff !important;border-color:#0b4f3f !important}#adaa-ext .flag{color:var(--danger,#b42318);font-weight:700}#adaa-ext .bar{display:inline-block;height:10px;background:var(--brand,#0b4f3f);border-radius:3px;vertical-align:middle}@media(max-width:700px){#adaa-ext td,#adaa-ext th{white-space:normal}}";
  document.head.append(st);
  const $ = (id) => document.getElementById(id);
  const fmtD = (d) => (d || "").split("-").reverse().join("/");
  const PN = ["7:30", "11:30", "3:30"];
  let weeks = [], tab = "start", last = { headers: [], rows: [], title: "" };
  const tabs = box.querySelector(".ax-tabs");
  TABS.forEach(([k, t]) => { const b = document.createElement("button"); b.type = "button"; b.className = "alt"; b.textContent = t; b.dataset.k = k; b.setAttribute("role", "tab"); b.onclick = () => { tab = k; draw(); }; tabs.append(b); });
  const ext = () => { const w = weeks[+$("ax-week").value]; return w && w.summary.adaa_ext; };
  const f = () => ({ cl: $("ax-clinic").value, p: $("ax-p").value, q: $("ax-q").value.trim().toLowerCase() });
  const okD = (r, F) => (!F.cl || r.c === F.cl) && (!F.q || String(r.d || "").toLowerCase().includes(F.q));
  const num = (v, s) => (v == null ? "—" : v + (s || ""));
  function table(headers, rows, flags) {
    const t = document.createElement("table"), hr = document.createElement("tr");
    headers.forEach((h) => { const th = document.createElement("th"); th.textContent = h; hr.append(th); });
    t.append(hr);
    rows.forEach((r, i) => { const tr = document.createElement("tr"); r.forEach((v, j) => { const td = document.createElement("td"); if (v && v.bar != null) { const s = document.createElement("span"); s.className = "bar"; s.style.width = v.bar + "px"; td.append(s, " " + v.t); } else td.textContent = v == null ? "" : String(v); if (flags && flags(i, j)) td.className = "flag"; tr.append(td); }); t.append(tr); });
    if (!rows.length) { const tr = document.createElement("tr"), td = document.createElement("td"); td.colSpan = headers.length; td.textContent = "لا توجد بيانات لهذا الاختيار."; tr.append(td); t.append(tr); }
    return t;
  }
  function draw() {
    tabs.querySelectorAll("button").forEach((b) => b.setAttribute("aria-selected", String(b.dataset.k === tab)));
    const body = $("ax-body"), E = ext(), F = f();
    body.replaceChildren();
    if (!E) { $("ax-note").textContent = "تبدأ من تقرير أداء الأسبوعي يوم الأحد 27 ديسمبر 2026."; last = { headers: [], rows: [] }; return; }
    const w = weeks[+$("ax-week").value];
    let headers = [], rows = [], flags = null, note = "الأسبوع " + fmtD(w.period_from) + " – " + fmtD(w.period_to) + ". ";
    if (tab === "start") {
      const L = (E.doctors || []).filter((r) => okD(r, F) && (!F.p || r.p === F.p)).sort((a, b) => (b.late ?? -1) - (a.late ?? -1));
      headers = ["الطبيب", "العيادة", "الفترة", "أيام", "وسيط أول دخول", "التأخر (د)", "وسيط الانتظار (د)", "مرضى/ساعة", "المكشوفين", "الإضافات"];
      rows = L.map((r) => [r.d, r.c, r.p, r.days, r.fs, num(r.late), num(r.wait), num(r.ph), r.n, r.wi]);
      flags = (i, j) => j === 5 && (L[i].late || 0) > 30;
      note += "التأخر = أول دخول ناقص أول موعد في الجدول أو أول تسجيل وصول، أيهما أتأخر (الوسيط على أيام الأسبوع). الأحمر أكثر من 30 دقيقة.";
    } else if (tab === "walkin") {
      const L = (E.sessions || []).filter((s) => okD(s, F) && (!F.p || PN[s.p] === F.p) && s.wi > 0).sort((a, b) => b.wi - a.wi);
      headers = ["الطبيب", "العيادة", "اليوم", "الفترة", "الإضافات", "المكشوفين"];
      rows = L.map((s) => [s.d, s.c, fmtD(s.dt), PN[s.p], s.wi, s.n]);
      flags = (i, j) => j === 4 && L[i].wi > 5;
      note += "الإضافات = نوع الموعد WALKIN. الأحمر أكثر من 5 في الفترة (ق-010). " + L.filter((s) => s.wi > 5).length + " فترة تجاوزت.";
    } else if (tab === "noshow") {
      const L = (E.byDoctor || []).filter((r) => okD(r, F)).sort((a, b) => b.arrived - a.arrived || b.resch + b.canc - (a.resch + a.canc));
      headers = ["الطبيب", "العيادة", "سجّل وصوله وما دخل", "المؤجل", "الملغى"];
      rows = L.map((r) => [r.d, r.c, r.arrived, r.resch, r.canc]);
      note += "«سجّل وصوله ولم يدخل» = حالته Arrived دون وقت كشف. بعض الأقسام (مثل العلاج الطبيعي) لا تُغلق الزيارة، فيظهر رقمها مرتفعاً.";
    } else if (tab === "full") {
      const L = (E.fullOff || []).filter((r) => (!F.cl || r.c === F.cl) && (!F.p || r.p === F.p));
      headers = ["العيادة", "اليوم", "الفترة", "المواعيد", "المؤجل", "الملغى", "الطبيب المعتاد"];
      rows = L.map((r) => [r.c, fmtD(r.dt), r.p, r.n, r.re, r.ca, r.d || "غير معروف من الملف"]);
      note += "فترة كل مواعيدها (3 فأكثر) مؤجلة أو ملغاة. تأكد من وجود طلب إغلاق إجازة لها في شيت إجازات الأطباء، وإلا فهي تأجيل دون طلب.";
    } else if (tab === "clinics") {
      const L = (E.clinics || []).filter((c) => !F.cl || c.name === F.cl);
      headers = ["العيادة", "المواعيد", "حضر", "لم يحضر", "نسبة الحضور", "الرؤية خلال 30 د", "الموعد خلال 14 يوم", "المؤجل", "الملغى"];
      rows = L.map((c) => [c.name, c.tot, c.seen + c.arrived, c.noshow, c.sup ? "مساند" : num(c.att, "%"), num(c.w30, "%"), num(c.d14, "%"), c.resch, c.canc]);
      note += "الحضور = (كُشف + سجّل وصوله) ÷ (هم + لم يحضر)، والأقسام المساندة دون نسبة. الموعد خلال 14 يوماً = المواعيد العادية التي بين حجزها وموعدها 14 يوماً أو أقل. وعدم الحضور اليومي لكل تخصص من موعد موجود أعلاه في «عدم الحضور».";
    } else if (tab === "peak") {
      const P = E.peak || {}, mx = Math.max(1, ...Object.values(P));
      headers = ["الساعة", "تسجيل الوصول"];
      rows = Object.keys(P).map((h) => [String(h).padStart(2, "0") + ":00", { bar: Math.round((P[h] / mx) * 160), t: P[h] }]);
      note += "توزيع تسجيل الوصول على ساعات اليوم لكل العيادات في الأسبوع.";
    } else if (tab === "old") {
      const L = (E.clinics || []).filter((c) => c.old && (!F.cl || c.name === F.cl)).sort((a, b) => b.old - a.old);
      headers = ["العيادة", "مرضى فوق 65 (حضروا)"];
      rows = L.map((c) => [c.name, c.old]);
      note += "الإجمالي " + ((E.elderly && E.elderly.visits) || 0) + " زيارة، و" + ((E.elderly && E.elderly.patients) || 0) + " مريض رُفعوا إلى قائمة مرضى الأولوية في كير لينك (الموجود مسبقاً لا يتكرر).";
    } else if (tab === "dx") {
      const L = (E.clinics || []).filter((c) => c.dx && c.dx.length && (!F.cl || c.name === F.cl));
      headers = ["العيادة", "التشخيص", "العدد"];
      L.forEach((c) => c.dx.forEach(([d, n], i) => rows.push([i ? "" : c.name, d, n])));
      note += "أكثر 10 تشخيصات لكل عيادة من الزيارات المكشوفة (العدد فقط).";
    }
    $("ax-note").textContent = note;
    body.append(table(headers, rows, flags));
    last = { title: TABS.find((t) => t[0] === tab)[1], headers, rows: rows.map((r) => r.map((v) => (v && v.bar != null ? v.t : v))), period: w.period_from + " – " + w.period_to };
  }
  function load(all) {
    weeks = (all || []).filter((r) => r.report_type === "adaa_weekly" && r.summary && r.summary.adaa_ext).sort((a, b) => (a.period_from < b.period_from ? 1 : -1));
    $("ax-week").replaceChildren(...weeks.map((w, i) => new Option(fmtD(w.period_from) + " – " + fmtD(w.period_to), i)));
    const E = weeks[0] && weeks[0].summary.adaa_ext;
    const cls = E ? (E.clinics || []).map((c) => c.name).sort((a, b) => a.localeCompare(b)) : [];
    $("ax-clinic").replaceChildren(new Option("كل العيادات", ""), ...cls.map((c) => new Option(c, c)));
    draw();
  }
  ["ax-week", "ax-clinic", "ax-p"].forEach((id) => $(id).addEventListener("change", draw));
  $("ax-q").addEventListener("input", draw);
  $("ax-xls").onclick = () => { if (!last.rows.length || !window.OPDExport) return; window.OPDExport.downloadExcel("مؤشرات أداء – " + last.title, [{ title: last.title, headers: last.headers, rows: last.rows }], last.period); };
  window.addEventListener("kpi:data", (e) => load(e.detail));
  if (window.__allRows) load(window.__allRows);
})();
