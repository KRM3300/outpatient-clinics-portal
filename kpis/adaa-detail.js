/* أداء حسب الطبيب والتخصص — يقرأ summary.breakdown من تقارير adaa_weekly (أرقام مجمّعة فقط، بدون بيانات مرضى).
   المقاييس: الوسيط وP90 والمتوسط المشذّب (بعد استبعاد أعلى وأدنى 10%) لزمن الانتظار من الوصول للكشف بالدقائق،
   ونسبة الكشف خلال 30 و60 دقيقة، ونسبة الكشف متأخراً أكثر من 30 دقيقة عن وقت الموعد. */
(() => {
  const dash = document.getElementById("dash");
  if (!dash) return;
  const box = document.createElement("section");
  box.className = "card";
  box.id = "adaa-detail";
  box.innerHTML = `<h2>الانتظار حسب الطبيب والتخصص (أداء)</h2>
  <p class="muted">زمن الانتظار = من تسجيل الوصول إلى كشف الطبيب. الوسيط يبيّن الانتظار المعتاد، وP90 يبيّن الحالات الحرجة (90% كُشف عليهم خلال هذا الوقت). القيم السالبة أو أكثر من 8 ساعات مستبعدة كأخطاء تسجيل.</p>
  <div class="filters">
    <label>الأسبوع <select id="ad-week"></select></label>
    <label>العرض <select id="ad-view"><option value="doctors">الأطباء</option><option value="clinics">التخصصات</option></select></label>
    <label>التخصص <select id="ad-clinic"><option value="">كل التخصصات</option></select></label>
    <label>الطبيب <input id="ad-q" type="search" placeholder="اسم الطبيب" /></label>
    <button id="ad-xls" type="button" class="alt">تصدير Excel</button>
  </div>
  <p class="muted" id="ad-note"></p>
  <div class="tw"><table class="recs" id="ad-table"></table></div>`;
  dash.after(box);
  const st = document.createElement("style");
  st.textContent = "#adaa-detail .tw{overflow-x:auto}#adaa-detail table{width:100%;border-collapse:collapse}#adaa-detail th,#adaa-detail td{padding:6px 8px;border-bottom:1px solid var(--line,#d9e4e8);text-align:right;white-space:nowrap}#adaa-detail .filters label{display:grid;gap:4px;font-size:.85rem;flex:1 1 150px}@media(max-width:700px){#adaa-detail .opt{display:none}#adaa-detail td,#adaa-detail th{white-space:normal}}";
  document.head.append(st);
  const OPT = new Set(["tmean", "w60", "late"]);
  const $ = (id) => document.getElementById(id);
  let weeks = [];
  const fmtD = (d) => (d || "").split("-").reverse().join("/");
  const pct = (v) => (v == null ? "—" : v + "%");
  const min = (v) => (v == null ? "—" : Math.round(v) + " د");
  const cols = [["الوسيط", "median", min], ["P90 (الحرجة)", "p90", min], ["المتوسط المشذّب", "tmean", min], ["خلال 30 د", "w30", pct], ["خلال 60 د", "w60", pct], ["متأخر عن الموعد +30 د", "late", pct]];
  function rowsNow() {
    const w = weeks[+$("ad-week").value];
    if (!w) return [];
    const b = w.summary.breakdown || {};
    const view = $("ad-view").value, cl = $("ad-clinic").value, q = $("ad-q").value.trim().toLowerCase();
    let rs = (view === "clinics" ? b.clinics : b.doctors) || [];
    rs = rs.filter((r) => (!cl || (view === "clinics" ? r.name === cl : r.clinic === cl)) && (!q || String(r.name).toLowerCase().includes(q)));
    return rs.slice().sort((a, b2) => (b2.median ?? -1) - (a.median ?? -1));
  }
  function draw() {
    const view = $("ad-view").value, rs = rowsNow(), t = $("ad-table");
    $("ad-clinic").closest("label").style.display = "";
    t.replaceChildren();
    if (!weeks.length) { $("ad-note").textContent = "التفصيل حسب الطبيب والتخصص يبدأ من تقرير أداء الأسبوعي يوم الأحد 27 ديسمبر 2026. الأسابيع السابقة محفوظة بالمجموع العام فقط."; return; }
    const w = weeks[+$("ad-week").value];
    $("ad-note").textContent = "الأسبوع " + fmtD(w.period_from) + " – " + fmtD(w.period_to) + " · " + rs.length + (view === "clinics" ? " تخصص" : " طبيب") + " · مرتبة من الأطول انتظاراً. الأقل من 10 زيارات باهتة لأن رقمها غير مستقر.";
    const hd = document.createElement("tr");
    [["#"], [view === "clinics" ? "التخصص" : "الطبيب"], ...(view === "clinics" ? [] : [["التخصص", 1]]), ["الزيارات"], ...cols.map((c) => [c[0], OPT.has(c[1])])].forEach(([h, o]) => { const th = document.createElement("th"); th.textContent = h; if (o) th.className = "opt"; hd.append(th); });
    t.append(hd);
    rs.forEach((r, i) => {
      const tr = document.createElement("tr");
      if ((r.n || 0) < 10) tr.style.opacity = ".55";
      [[i + 1], [r.name], ...(view === "clinics" ? [] : [[r.clinic || "", 1]]), [r.n], ...cols.map((c) => [c[2](r[c[1]]), OPT.has(c[1])])].forEach(([v, o]) => { const td = document.createElement("td"); td.textContent = v ?? ""; if (o) td.className = "opt"; tr.append(td); });
      t.append(tr);
    });
  }
  function load(all) {
    weeks = (all || []).filter((r) => r.report_type === "adaa_weekly" && r.summary && r.summary.breakdown).sort((a, b) => (a.period_from < b.period_from ? 1 : -1));
    $("ad-week").replaceChildren(...weeks.map((w, i) => new Option(fmtD(w.period_from) + " – " + fmtD(w.period_to), i)));
    const b = weeks[0] ? weeks[0].summary.breakdown : {};
    const cls = [...new Set(((b && b.clinics) || []).map((c) => c.name))].sort((a, b2) => a.localeCompare(b2));
    $("ad-clinic").replaceChildren(new Option("كل التخصصات", ""), ...cls.map((c) => new Option(c, c)));
    draw();
  }
  ["ad-week", "ad-view", "ad-clinic"].forEach((id) => $(id).addEventListener("change", draw));
  $("ad-q").addEventListener("input", draw);
  $("ad-xls").onclick = () => {
    const rs = rowsNow(), view = $("ad-view").value, w = weeks[+$("ad-week").value];
    if (!rs.length || !window.OPDExport) return;
    window.OPDExport.downloadExcel("الانتظار حسب " + (view === "clinics" ? "التخصص" : "الطبيب"), [{ title: view === "clinics" ? "التخصصات" : "الأطباء",
      headers: [view === "clinics" ? "التخصص" : "الطبيب", ...(view === "clinics" ? [] : ["التخصص"]), "الزيارات", "الوسيط (دقيقة)", "P90 (دقيقة)", "المتوسط المشذّب (دقيقة)", "خلال 30 د %", "خلال 60 د %", "متأخر عن الموعد +30 د %"],
      rows: rs.map((r) => [r.name, ...(view === "clinics" ? [] : [r.clinic || ""]), r.n, r.median, r.p90, r.tmean, r.w30, r.w60, r.late]) }], w.period_from + " – " + w.period_to);
  };
  window.addEventListener("kpi:data", (e) => load(e.detail));
  if (window.__allRows) load(window.__allRows);
})();
