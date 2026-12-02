/* التقارير الطبية: السمعيات والبصريات — 3 ديسمبر 2026
   التقرير يُحفظ نصاً في شيت التقارير عبر دالة medreports، وملف PDF يُبنى هنا على الجهاز ولا يُحفظ. */
(() => {
  const { api, $, node, msg, start, today } = OPDKit;
  const FREQS = [125, 250, 500, 1000, 2000, 4000, 8000];
  const KIND = { audio: "السمعيات", optic: "البصريات" };
  let me = { kinds: [], admin: false, name: "" }, tab = "";

  async function call(body) {
    const { data: res, error } = await api.functions.invoke("medreports", { body });
    if (error) {
      let m = error.message;
      try { const j = await error.context.json(); m = j.error || m; } catch {}
      if (m === "not_authorized") m = "لا توجد صلاحية «التقارير الطبية»";
      throw new Error(m);
    }
    if (!res || !res.ok) throw new Error((res && res.error) || "تعذر الاتصال");
    return res.data;
  }

  /* ===== عناصر النموذج ===== */
  const esc = (v) => String(v == null ? "" : v).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
  function field(key, label, o = {}) {
    const l = node("label", label);
    let el;
    if (o.options) {
      el = node("select");
      [""].concat(o.options).forEach((v) => { const op = node("option", v === "" ? "—" : v); op.value = v; el.append(op); });
    } else if (o.area) { el = node("textarea"); el.rows = o.rows || 3; if (o.ltr) el.dir = "ltr"; }
    else { el = node("input"); el.type = o.type || "text"; if (o.num) { el.inputMode = "decimal"; el.className = "num"; } if (o.ltr) el.dir = "ltr"; }
    el.dataset.k = key;
    if (o.ph) el.placeholder = o.ph;
    if (o.value) el.value = o.value;
    l.append(el);
    return l;
  }
  function radios(key, label, options) {
    const w = node("label", label); w.dataset.radio = key;
    const r = node("div", null, "radios");
    options.forEach((v) => { const l = node("label"); const i = node("input"); i.type = "radio"; i.name = key; i.value = v; l.append(i, document.createTextNode(v)); r.append(l); });
    w.append(r); return w;
  }
  function fs(title, ...kids) { const f = node("div", null, "fs"); f.append(node("h3", title)); const g = node("div", null, "g"); g.append(...kids); f.append(g); return f; }
  function collect(root) {
    const d = {};
    root.querySelectorAll("[data-k]").forEach((el) => { const v = el.type === "checkbox" ? (el.checked ? "1" : "") : el.value.trim(); if (v) d[el.dataset.k] = v.slice(0, 600); });
    root.querySelectorAll("input[type=radio]:checked").forEach((el) => { d[el.name] = el.value; });
    return d;
  }

  /* ===== الرسم البياني للسمع ===== */
  const SYM = { R_AC: "o", R_ACm: "tri", L_AC: "x", L_ACm: "sq", R_BC: "<", R_BCm: "[", L_BC: ">", L_BCm: "]" };
  function parseThr(v) {
    const s = String(v || "").trim().toUpperCase();
    if (!s) return null;
    const nr = /NR/.test(s), n = parseFloat(s.replace(/NR/g, ""));
    if (!nr && isNaN(n)) return null;
    const db = isNaN(n) ? 120 : Math.max(-10, Math.min(120, n));
    return { db, nr };
  }
  function audiogram(d, ear) {
    const W = 360, H = 338, x0 = 42, y0 = 36, gw = W - x0 - 14, gh = H - y0 - 16;
    const col = ear === "R" ? "#c62828" : "#1565c0";
    const X = (i) => x0 + (gw * (i + 0.5)) / FREQS.length;
    const Y = (db) => y0 + ((db + 10) / 130) * gh;
    let s = '<svg xmlns="http://www.w3.org/2000/svg" direction="ltr" viewBox="0 0 ' + W + " " + H + '" font-family="Arial" font-size="10">';
    s += '<rect x="' + x0 + '" y="' + y0 + '" width="' + gw + '" height="' + gh + '" fill="#fff" stroke="#8a9a95"/>';
    for (let db = -10; db <= 120; db += 10) {
      s += '<line x1="' + x0 + '" x2="' + (x0 + gw) + '" y1="' + Y(db) + '" y2="' + Y(db) + '" stroke="' + (db === 20 ? "#9fb3ad" : "#e1e8e5") + '"/>';
      s += '<text x="' + (x0 - 6) + '" y="' + (Y(db) + 3.5) + '" text-anchor="end" fill="#45524e">' + db + "</text>";
    }
    FREQS.forEach((f, i) => {
      s += '<line x1="' + X(i) + '" x2="' + X(i) + '" y1="' + y0 + '" y2="' + (y0 + gh) + '" stroke="#e1e8e5"/>';
      s += '<text x="' + X(i) + '" y="' + (y0 - 8) + '" text-anchor="middle" fill="#45524e">' + (f >= 1000 ? f / 1000 + "k" : f) + "</text>";
    });
    s += '<text x="12" y="' + (y0 + gh / 2) + '" fill="#45524e" transform="rotate(-90 12 ' + (y0 + gh / 2) + ')" text-anchor="middle">dB HL</text>';
    s += '<text x="' + (x0 + gw) + '" y="11" text-anchor="end" font-weight="bold" fill="' + col + '">' + (ear === "R" ? "RIGHT EAR" : "LEFT EAR") + "</text>";
    s += '<text x="' + x0 + '" y="11" fill="#45524e">Hz</text>';
    const mark = (t, x, y) => {
      const k = 6;
      if (t === "o") return '<circle cx="' + x + '" cy="' + y + '" r="' + k + '" fill="none" stroke="' + col + '" stroke-width="1.8"/>';
      if (t === "x") return '<path d="M' + (x - k) + " " + (y - k) + "L" + (x + k) + " " + (y + k) + "M" + (x + k) + " " + (y - k) + "L" + (x - k) + " " + (y + k) + '" stroke="' + col + '" stroke-width="1.8"/>';
      if (t === "tri") return '<path d="M' + x + " " + (y - k) + "L" + (x + k) + " " + (y + k * 0.8) + "L" + (x - k) + " " + (y + k * 0.8) + 'Z" fill="none" stroke="' + col + '" stroke-width="1.8"/>';
      if (t === "sq") return '<rect x="' + (x - k) + '" y="' + (y - k) + '" width="' + 2 * k + '" height="' + 2 * k + '" fill="none" stroke="' + col + '" stroke-width="1.8"/>';
      const dx = ear === "R" ? -11 : 11;
      return '<text x="' + (x + dx) + '" y="' + (y + 5) + '" text-anchor="middle" font-size="15" font-weight="bold" fill="' + col + '">' + esc(t) + "</text>";
    };
    ["AC", "BC"].forEach((t) => {
      const key = ear + "_" + t, masked = d[key + "_m"] === "1", sym = SYM[key + (masked ? "m" : "")];
      const pts = [];
      FREQS.forEach((f, i) => {
        const p = parseThr(d[key + "_" + f]);
        if (!p) return;
        const x = X(i), y = Y(p.db);
        s += mark(sym, x, y);
        if (p.nr) { const ax = ear === "R" ? -1 : 1; s += '<path d="M' + (x + ax * 4) + " " + (y + 6) + "L" + (x + ax * 12) + " " + (y + 16) + '" stroke="' + col + '" stroke-width="1.6"/>'; }
        if (t === "AC" && !p.nr) pts.push([x, y]);
      });
      if (t === "AC" && pts.length > 1) s += '<polyline points="' + pts.map((p) => p.join(",")).join(" ") + '" fill="none" stroke="' + col + '" stroke-width="1.3"/>';
    });
    return s + "</svg>";
  }
  function pta(d, ear) {
    const v = [500, 1000, 2000].map((f) => parseThr(d[ear + "_AC_" + f]));
    if (v.some((p) => !p || p.nr)) return "";
    return String(Math.round((v[0].db + v[1].db + v[2].db) / 3));
  }

  /* ===== نموذج السمعيات ===== */
  function audioForm(box) {
    box.append(node("h2", "تقرير السمعيات (Audiogram)"));
    box.append(fs("بيانات المريض",
      field("lang", "لغة التقرير", { options: ["English", "عربي"], value: "English" }), field("date", "التاريخ", { type: "date", value: today() }), field("pt_name", "اسم المريض *"), field("pt_number", "رقم الملف", { ltr: true }),
      field("sex", "الجنس", { options: ["Male", "Female"] }), field("age", "العمر", { num: true }), field("nationality", "الجنسية"),
      field("referral_source", "جهة التحويل"), field("tested_by", "الفاحص"), field("audiometer", "جهاز القياس", { ltr: true })));

    const f = node("div", null, "fs"); f.append(node("h3", "عتبات السمع (dB HL)"));
    const tw = node("div", null, "tw"), t = node("table", null, "thr");
    let h = "<tr><th></th><th>مع حجب</th>" + FREQS.map((x) => "<th>" + x + "</th>").join("") + "</tr>";
    [["R_AC", "يمين — هوائي", "r"], ["R_BC", "يمين — عظمي", "r"], ["L_AC", "يسار — هوائي", "l"], ["L_BC", "يسار — عظمي", "l"]].forEach(([k, lab, c]) => {
      h += '<tr><td class="lbl ' + c + '">' + lab + '</td><td><input type="checkbox" data-k="' + k + '_m" aria-label="مع حجب"></td>' +
        FREQS.map((x) => '<td><input type="text" inputmode="numeric" data-k="' + k + "_" + x + '" aria-label="' + lab + " " + x + '"></td>').join("") + "</tr>";
    });
    t.innerHTML = h; tw.append(t); f.append(tw);
    f.append(node("p", "اكتب الرقم بالديسيبل (من ‎-10 إلى 120). إذا ما فيه استجابة اكتب NR أو الرقم مع NR مثل 110NR. الرسم يتحدث تلقائياً.", "hint"));
    const charts = node("div", null, "charts"); f.append(charts);
    box.append(f);

    const mf = node("div", null, "fs"); mf.append(node("h3", "مستوى الحجب في الأذن غير المفحوصة (dB)"));
    const mw = node("div", null, "tw"), mt = node("table", null, "thr");
    mt.innerHTML = "<tr><th></th>" + FREQS.map((x) => "<th>" + x + "</th>").join("") + "</tr>" +
      [["mask_air_", "هوائي"], ["mask_bone_", "عظمي"]].map(([k, lab]) => '<tr><td class="lbl">' + lab + "</td>" + FREQS.map((x, i) => '<td><input type="text" data-k="' + k + i + '" aria-label="حجب ' + lab + " " + x + '"></td>').join("") + "</tr>").join("");
    mw.append(mt); mf.append(mw);
    const mg = node("div", null, "g"); mg.style.marginTop = "10px";
    mg.append(field("type_of_masking", "نوع الحجب", { ltr: true }), field("calibration", "المعايرة", { ltr: true }));
    mf.append(mg); box.append(mf);

    const ptaR = field("pta_right", "متوسط السمع يمين (dBHL)", { num: true }), ptaL = field("pta_left", "متوسط السمع يسار (dBHL)", { num: true });
    box.append(fs("متوسط السمع (PTA)", ptaR, ptaL, field("pta_2nd_freq", "التردد الثاني", { num: true }), field("pta_3rd_freq", "التردد الثالث", { num: true })));
    box.append(fs("اختبار الشوكة الرنانة",
      field("weber", "Weber", { options: ["Left", "Right", "Midline"] }), field("weber_hz", "Weber Hz", { num: true }),
      field("rinne_l", "Rinne يسار", { options: ["+", "−"] }), field("rinne_r", "Rinne يمين", { options: ["+", "−"] }), field("rinne_hz", "Rinne Hz", { num: true }),
      field("mcl_value", "MCL", { num: true }), field("ucl_value", "UCL", { num: true })));
    box.append(fs("الكلام",
      field("srt_right", "SRT يمين (dBHL)", { num: true }), field("srt_left", "SRT يسار (dBHL)", { num: true }), field("srt_sf", "SRT SF (dBHL)", { num: true }),
      field("disc_list_used", "القائمة المستخدمة"), field("disc_sl", "SL", { num: true }),
      field("disc_right_pct", "تمييز الكلام يمين %", { num: true }), field("disc_left_pct", "تمييز الكلام يسار %", { num: true })));
    box.append(fs("التقييم",
      radios("response_consistency", "ثبات الاستجابة", ["Good", "Moderate", "Poor"]),
      radios("validity", "الموثوقية", ["Acceptable", "Questionable"]),
      field("recommendation", "التوصية والملاحظات (بالإنجليزي)", { area: true, rows: 3, ltr: true })));

    const paint = () => {
      const d = collect(box);
      charts.innerHTML = audiogram(d, "R") + audiogram(d, "L");
      ptaR.querySelector("input").placeholder = pta(d, "R") ? "تلقائي: " + pta(d, "R") : "";
      ptaL.querySelector("input").placeholder = pta(d, "L") ? "تلقائي: " + pta(d, "L") : "";
    };
    box.addEventListener("input", paint); box.addEventListener("change", paint); paint();
    return (d) => {
      if (!d.pta_right && pta(d, "R")) d.pta_right = pta(d, "R");
      if (!d.pta_left && pta(d, "L")) d.pta_left = pta(d, "L");
      return [d.pta_right ? "PTA R " + d.pta_right : "", d.pta_left ? "L " + d.pta_left : ""].filter(Boolean).join(" / ");
    };
  }

  /* ===== نموذج البصريات ===== */
  const EYES = [["R", "يمين (OD)"], ["L", "يسار (OS)"]];
  function rxGrid(title, p, withVa) {
    const f = node("div", null, "fs"); f.append(node("h3", title));
    const tw = node("div", null, "tw"), t = node("table", null, "thr");
    const cols = ["SPH", "CYL", "AXIS", "ADD"].concat(withVa ? ["VA"] : []);
    t.innerHTML = "<tr><th></th>" + cols.map((c) => "<th>" + c + "</th>").join("") + "</tr>" +
      EYES.map(([e, lab]) => '<tr><td class="lbl ' + e.toLowerCase() + '">' + lab + "</td>" + cols.map((c) => '<td><input type="text" inputmode="decimal" data-k="' + p + e + "_" + c.toLowerCase() + '" aria-label="' + lab + " " + c + '"></td>').join("") + "</tr>").join("");
    tw.append(t); f.append(tw); return f;
  }
  function opticForm(box) {
    box.append(node("h2", "تقرير البصريات (نتيجة قياس النظر)"));
    box.append(fs("بيانات المريض",
      field("lang", "لغة التقرير", { options: ["English", "عربي"], value: "English" }), field("date", "التاريخ", { type: "date", value: today() }), field("pt_name", "اسم المريض *"), field("pt_number", "رقم الملف", { ltr: true }),
      field("sex", "الجنس", { options: ["Male", "Female"] }), field("age", "العمر", { num: true }), field("referral_source", "جهة التحويل"),
      field("tested_by", "الفاحص")));
    const va = node("div", null, "fs"); va.append(node("h3", "حدة الإبصار (VA)"));
    const tw = node("div", null, "tw"), t = node("table", null, "thr");
    const cols = [["sc_d", "بدون نظارة — بعيد"], ["sc_n", "بدون نظارة — قريب"], ["cc_d", "بالنظارة الحالية — بعيد"], ["cc_n", "بالنظارة الحالية — قريب"], ["ph", "الثقب (Pinhole)"]];
    t.innerHTML = "<tr><th></th>" + cols.map((c) => "<th>" + c[1] + "</th>").join("") + "</tr>" +
      EYES.map(([e, lab]) => '<tr><td class="lbl ' + e.toLowerCase() + '">' + lab + "</td>" + cols.map((c) => '<td><input type="text" data-k="va_' + c[0] + "_" + e + '" placeholder="6/6" aria-label="' + lab + " " + c[1] + '"></td>').join("") + "</tr>").join("");
    tw.append(t); va.append(tw); box.append(va);
    box.append(rxGrid("النظارة الحالية (اختياري)", "cur_", false));
    box.append(rxGrid("قياس النظر النهائي", "rx_", true));
    box.append(fs("قياسات أخرى",
      field("pd_dist", "المسافة بين الحدقتين — بعيد (mm)", { num: true }), field("pd_near", "المسافة بين الحدقتين — قريب (mm)", { num: true }),
      field("iop_r", "ضغط العين يمين (mmHg)", { num: true }), field("iop_l", "ضغط العين يسار (mmHg)", { num: true })));
    box.append(fs("التوصية",
      field("recommendation", "التوصية", { options: ["Spectacles", "Contact lenses", "Spectacles + Contact lenses", "Refer to ophthalmologist", "No correction needed"] }),
      field("lens_type", "نوع العدسة", { options: ["Single vision", "Bifocal", "Progressive"] }),
      field("usage", "الاستخدام", { options: ["Constant wear", "Distance only", "Reading only"] }),
      field("next_visit", "الموعد القادم", { type: "date" }),
      field("notes", "ملاحظات (بالإنجليزي)", { area: true, rows: 3, ltr: true })));
    return (d) => {
      const rx = (e) => [d["rx_" + e + "_sph"], d["rx_" + e + "_cyl"] ? d["rx_" + e + "_cyl"] + (d["rx_" + e + "_axis"] ? "×" + d["rx_" + e + "_axis"] : "") : ""].filter(Boolean).join(" ");
      return [rx("R") ? "R " + rx("R") : "", rx("L") ? "L " + rx("L") : ""].filter(Boolean).join(" / ");
    };
  }

  /* ===== ورقة التقرير (إنجليزي أو عربي حسب اختيار الموظف) ===== */
  const AR_VAL = { Male: "ذكر", Female: "أنثى", Left: "يسار", Right: "يمين", Midline: "الوسط", Good: "جيد", Moderate: "متوسط", Poor: "ضعيف",
    Acceptable: "مقبولة", Questionable: "مشكوك فيها", Spectacles: "نظارة", "Contact lenses": "عدسات لاصقة", "Spectacles + Contact lenses": "نظارة وعدسات لاصقة",
    "Refer to ophthalmologist": "تحويل لطبيب العيون", "No correction needed": "لا يحتاج تصحيح", "Single vision": "أحادية البؤرة", Bifocal: "ثنائية البؤرة",
    Progressive: "متعددة البؤر", "Constant wear": "دائم", "Distance only": "للبعيد فقط", "Reading only": "للقراءة فقط" };
  function sheetHtml(rep) {
    const d = rep.data || {}, audio = rep.kind === "audio", ar = d.lang === "عربي";
    const T = (en, a) => (ar ? a : en);
    const V = (v) => (ar && AR_VAL[v]) || v || "";
    const R = T("R", "يمين"), L = T("L", "يسار");
    const kv = (pairs) => "<table>" + pairs.map((row) => "<tr>" + row.map(([k, v]) => '<td class="k">' + k + '</td><td class="v">' + esc(v) + "</td>").join("") + "</tr>").join("") + "</table>";
    const join = (...x) => x.filter(Boolean).join(" · ");
    let s = '<div class="sheet' + (ar ? " ar" : "") + '"><div class="hd"><img src="../assets/logo.webp" alt=""><div class="t"><b>تجمع القصيم الصحي · مستشفى الرس العام · العيادات الخارجية</b><span>Qassim Health Cluster · Al Rass General Hospital · Outpatient Clinics</span></div></div>';
    s += '<div class="ttl"><h2>' + (audio ? T("Audiology Report — Audiogram", "تقرير قياس السمع") : T("Optometry Report — Refraction Result", "تقرير نتيجة قياس النظر")) + '</h2><span class="ref">' + T("Report No. ", "رقم التقرير: ") + '<span dir="ltr">' + esc(rep.ref) + "</span></span></div>";
    s += kv([
      [[T("Patient Name", "اسم المريض"), d.pt_name], [T("File No.", "رقم الملف"), d.pt_number], [T("Date", "التاريخ"), d.date]],
      [[T("Sex", "الجنس"), V(d.sex)], [T("Age", "العمر"), d.age], audio ? [T("Nationality", "الجنسية"), d.nationality] : [T("Referral Source", "جهة التحويل"), d.referral_source]],
      audio ? [[T("Referral Source", "جهة التحويل"), d.referral_source], [T("Tested By", "الفاحص"), d.tested_by], [T("Audiometer", "جهاز القياس"), d.audiometer]] : [[T("Examined By", "الفاحص"), d.tested_by], ["", ""], ["", ""]],
    ]);
    if (audio) {
      s += '<div class="two">' + audiogram(d, "R") + audiogram(d, "L") + "</div>";
      s += '<div class="lg">' + T("Right: O air, △ air masked, &lt; bone, [ bone masked — Left: X air, □ air masked, &gt; bone, ] bone masked — arrow = no response",
        "يمين: O هوائي، △ هوائي مع حجب، &lt; عظمي، [ عظمي مع حجب — يسار: X هوائي، □ هوائي مع حجب، &gt; عظمي، ] عظمي مع حجب — السهم = لا استجابة") + "</div>";
      const rowsT = [["R_AC", T("Right AC", "يمين — هوائي")], ["R_BC", T("Right BC", "يمين — عظمي")], ["L_AC", T("Left AC", "يسار — هوائي")], ["L_BC", T("Left BC", "يسار — عظمي")]];
      s += "<h4>" + T("Thresholds (dB HL)", "عتبات السمع (dB HL)") + '</h4><table class="clin"><tr><th></th>' + FREQS.map((f) => "<th>" + f + "</th>").join("") + "</tr>" +
        rowsT.map(([k, lab]) => '<tr><td class="k">' + lab + (d[k + "_m"] === "1" ? T(" (masked)", " (مع حجب)") : "") + "</td>" + FREQS.map((f) => "<td>" + esc(d[k + "_" + f]) + "</td>").join("") + "</tr>").join("") + "</table>";
      if (FREQS.some((f, i) => d["mask_air_" + i] || d["mask_bone_" + i]))
        s += "<h4>" + T("Effective Masking Level in Non-Test Ear (dB)", "مستوى الحجب في الأذن غير المفحوصة (dB)") + '</h4><table class="clin"><tr><th></th>' + FREQS.map((f) => "<th>" + f + "</th>").join("") + "</tr>" +
          [["mask_air_", T("Air", "هوائي")], ["mask_bone_", T("Bone", "عظمي")]].map(([k, lab]) => '<tr><td class="k">' + lab + "</td>" + FREQS.map((f, i) => "<td>" + esc(d[k + i]) + "</td>").join("") + "</tr>").join("") + "</table>";
      s += kv([
        [[T("PTA Right", "متوسط السمع يمين"), d.pta_right ? d.pta_right + " dBHL" : ""], [T("PTA Left", "متوسط السمع يسار"), d.pta_left ? d.pta_left + " dBHL" : ""], [T("2nd / 3rd Freq.", "التردد الثاني / الثالث"), [d.pta_2nd_freq, d.pta_3rd_freq].filter(Boolean).join(" / ")]],
        [["Weber", join(V(d.weber), d.weber_hz ? d.weber_hz + " Hz" : "")], ["Rinne", join(d.rinne_l ? L + " " + d.rinne_l : "", d.rinne_r ? R + " " + d.rinne_r : "", d.rinne_hz ? d.rinne_hz + " Hz" : "")], ["MCL / UCL", [d.mcl_value, d.ucl_value].filter(Boolean).join(" / ")]],
        [["SRT", join(d.srt_left ? L + " " + d.srt_left : "", d.srt_right ? R + " " + d.srt_right : "", d.srt_sf ? "SF " + d.srt_sf : "")], [T("Speech Discrimination", "تمييز الكلام"), join(d.disc_left_pct ? L + " " + d.disc_left_pct + "%" : "", d.disc_right_pct ? R + " " + d.disc_right_pct + "%" : "", d.disc_sl ? "SL " + d.disc_sl : "")], [T("List Used", "القائمة المستخدمة"), d.disc_list_used]],
        [[T("Masking Type", "نوع الحجب"), d.type_of_masking], [T("Calibration", "المعايرة"), d.calibration], [T("Consistency / Validity", "ثبات الاستجابة / الموثوقية"), [V(d.response_consistency), V(d.validity)].filter(Boolean).join(" / ")]],
      ]);
      s += "<h4>" + T("Recommendation / Notes", "التوصية والملاحظات") + '</h4><div class="nt">' + esc(d.recommendation) + "</div>";
    } else {
      const eyes = [["R", T("Right (OD)", "اليمنى (OD)")], ["L", T("Left (OS)", "اليسرى (OS)")]];
      s += "<h4>" + T("Visual Acuity", "حدة الإبصار") + '</h4><table class="clin"><tr><th></th>' +
        [T("Unaided Distance", "بدون نظارة — بعيد"), T("Unaided Near", "بدون نظارة — قريب"), T("Aided Distance", "بالنظارة — بعيد"), T("Aided Near", "بالنظارة — قريب"), T("Pinhole", "الثقب")].map((h) => "<th>" + h + "</th>").join("") + "</tr>" +
        eyes.map(([e, lab]) => '<tr><td class="k">' + lab + "</td>" + ["sc_d", "sc_n", "cc_d", "cc_n", "ph"].map((c) => "<td>" + esc(d["va_" + c + "_" + e]) + "</td>").join("") + "</tr>").join("") + "</table>";
      const rx = (p, va) => '<table class="clin"><tr><th></th><th>SPH</th><th>CYL</th><th>AXIS</th><th>ADD</th>' + (va ? "<th>VA</th>" : "") + "</tr>" +
        eyes.map(([e, lab]) => '<tr><td class="k">' + lab + "</td>" + ["sph", "cyl", "axis", "add"].concat(va ? ["va"] : []).map((c) => "<td>" + esc(d[p + e + "_" + c]) + "</td>").join("") + "</tr>").join("") + "</table>";
      if (["R", "L"].some((e) => ["sph", "cyl", "axis", "add"].some((c) => d["cur_" + e + "_" + c]))) s += "<h4>" + T("Current Spectacles", "النظارة الحالية") + "</h4>" + rx("cur_", false);
      s += "<h4>" + T("Final Refraction (Prescription)", "قياس النظر النهائي (الوصفة)") + "</h4>" + rx("rx_", true);
      s += kv([
        [[T("PD Distance", "المسافة بين الحدقتين — بعيد"), d.pd_dist ? d.pd_dist + " mm" : ""], [T("PD Near", "المسافة بين الحدقتين — قريب"), d.pd_near ? d.pd_near + " mm" : ""], [T("IOP R / L", "ضغط العين يمين / يسار"), [d.iop_r, d.iop_l].some(Boolean) ? (d.iop_r || "—") + " / " + (d.iop_l || "—") + " mmHg" : ""]],
        [[T("Recommendation", "التوصية"), V(d.recommendation)], [T("Lens Type", "نوع العدسة"), V(d.lens_type)], [T("Usage", "الاستخدام"), V(d.usage)]],
        [[T("Next Visit", "الموعد القادم"), d.next_visit], ["", ""], ["", ""]],
      ]);
      s += "<h4>" + T("Notes", "ملاحظات") + '</h4><div class="nt">' + esc(d.notes) + "</div>";
    }
    s += '<div class="ft">' + (ar
      ? '<span>أصدره: ' + esc(rep.by) + " · التوقيع: ____________</span><span>" + esc(rep.at) + "</span>"
      : "<span>Issued by: " + esc(rep.by) + " · Signature: ____________</span><span>" + esc(rep.at) + "</span>") + "</div></div>";
    return s;
  }

  /* ===== PDF (صفحة A4 واحدة، صورة JPEG) ===== */
  function pdfFromJpeg(jpeg, w, h) {
    const enc = new TextEncoder(), parts = [], offs = [];
    let len = 0;
    const push = (x) => { const b = typeof x === "string" ? enc.encode(x) : x; parts.push(b); len += b.length; };
    const obj = (n, body) => { offs[n] = len; push(n + " 0 obj\n"); body(); push("\nendobj\n"); };
    const PW = 595.28, PH = 841.89, k = Math.min(PW / w, PH / h), dw = w * k, dh = h * k, dx = (PW - dw) / 2, dy = PH - dh;
    const content = "q " + dw.toFixed(2) + " 0 0 " + dh.toFixed(2) + " " + dx.toFixed(2) + " " + dy.toFixed(2) + " cm /Im0 Do Q";
    push("%PDF-1.4\n%\xE2\xE3\xCF\xD3\n");
    obj(1, () => push("<< /Type /Catalog /Pages 2 0 R >>"));
    obj(2, () => push("<< /Type /Pages /Kids [3 0 R] /Count 1 >>"));
    obj(3, () => push("<< /Type /Page /Parent 2 0 R /MediaBox [0 0 " + PW + " " + PH + "] /Resources << /XObject << /Im0 4 0 R >> >> /Contents 5 0 R >>"));
    obj(4, () => { push("<< /Type /XObject /Subtype /Image /Width " + w + " /Height " + h + " /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length " + jpeg.length + " >>\nstream\n"); push(jpeg); push("\nendstream"); });
    obj(5, () => push("<< /Length " + content.length + " >>\nstream\n" + content + "\nendstream"));
    const xref = len;
    push("xref\n0 6\n0000000000 65535 f \n" + [1, 2, 3, 4, 5].map((n) => String(offs[n]).padStart(10, "0") + " 00000 n \n").join(""));
    push("trailer\n<< /Size 6 /Root 1 0 R >>\nstartxref\n" + xref + "\n%%EOF");
    return new Blob(parts, { type: "application/pdf" });
  }
  async function makePdf(rep) {
    const stage = $("stage");
    stage.innerHTML = sheetHtml(rep);
    const el = stage.firstChild;
    try { await document.fonts.ready; } catch {}
    await Promise.all([...el.querySelectorAll("img")].map((im) => (im.complete ? 0 : new Promise((r) => { im.onload = im.onerror = r; }))));
    const canvas = await window.html2canvas(el, { scale: 2, backgroundColor: "#ffffff", logging: false, width: 794, height: Math.max(1123, el.scrollHeight), windowWidth: 1000 });
    stage.innerHTML = "";
    const url = canvas.toDataURL("image/jpeg", 0.85);
    const bin = atob(url.split(",")[1]), bytes = new Uint8Array(bin.length);
    for (let i = 0; i < bin.length; i++) bytes[i] = bin.charCodeAt(i);
    return new File([pdfFromJpeg(bytes, canvas.width, canvas.height)], rep.ref + ".pdf", { type: "application/pdf" });
  }

  /* ===== عرض تقرير صادر ===== */
  function showReport(rep, fresh) {
    const box = $("box"); box.replaceChildren();
    box.append(node("h2", (fresh ? "تم إصدار التقرير " : "التقرير ") + rep.ref));
    box.append(node("p", KIND[rep.kind] + " · " + (rep.data.pt_name || "") + " · أصدره " + rep.by + " · " + rep.at, "hint"));
    const act = node("div", null, "act");
    const share = node("button", "مشاركة (واتساب)"); share.type = "button";
    const dl = node("button", "تنزيل PDF", "alt"); dl.type = "button";
    const back = node("button", fresh ? "تقرير جديد" : "رجوع للقائمة", "alt"); back.type = "button";
    act.append(share, dl, back); box.append(act);
    const wrap = node("div", null, "sheet-wrap"); wrap.innerHTML = sheetHtml(rep); box.append(wrap);
    const fit = () => { const sh = wrap.firstChild, k = Math.min(1, wrap.clientWidth / 794); sh.style.transformOrigin = "top right"; sh.style.transform = "scale(" + k + ")"; wrap.style.height = Math.ceil(1123 * k) + "px"; };
    fit(); window.addEventListener("resize", fit);
    let file = null;
    const getFile = async (btn) => { if (file) return file; const t = btn.textContent; btn.disabled = true; btn.textContent = "جاري تجهيز الملف…"; try { file = await makePdf(rep); } finally { btn.disabled = false; btn.textContent = t; } return file; };
    const download = (f) => { const a = document.createElement("a"); a.href = URL.createObjectURL(f); a.download = f.name; document.body.append(a); a.click(); setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 1500); };
    dl.onclick = async () => { try { download(await getFile(dl)); } catch (e) { msg("تعذر تجهيز الملف: " + e.message); } };
    share.onclick = async () => {
      try {
        const f = await getFile(share);
        if (navigator.canShare && navigator.canShare({ files: [f] })) { try { await navigator.share({ files: [f], title: rep.ref }); } catch (e) { if (e.name !== "AbortError") throw e; } }
        else { download(f); msg("تم تنزيل الملف. أرفقه في واتساب (المشاركة المباشرة تعمل من الجوال)."); }
      } catch (e) { msg("تعذرت المشاركة: " + e.message); }
    };
    back.onclick = () => { window.removeEventListener("resize", fit); go(fresh ? rep.kind : "list"); };
    box.scrollIntoView({ behavior: "smooth", block: "start" });
  }

  /* ===== القائمة ===== */
  async function listView(box) {
    box.append(node("h2", me.admin ? "كل التقارير" : "التقارير اللي أصدرتها"));
    const top = node("div", null, "list-top");
    const q = node("input"); q.placeholder = "بحث بالاسم أو رقم الملف أو رقم التقرير أو التاريخ";
    const b = node("button", "بحث"); b.type = "button";
    top.append(q, b); box.append(top);
    const out = node("div", null, "tw"); box.append(out);
    const run = async () => {
      out.replaceChildren(node("p", "جاري التحميل…", "hint"));
      try {
        const r = await call({ action: "repList", q: q.value.trim() });
        if (!r.rows.length) return out.replaceChildren(node("p", "لا توجد تقارير.", "hint"));
        const t = node("table", null, "lst");
        t.innerHTML = "<tr><th>رقم التقرير</th><th>النوع</th><th>التاريخ</th><th>المريض</th><th>رقم الملف</th>" + (me.admin ? "<th>أصدره</th>" : "") + "<th></th></tr>";
        r.rows.forEach((x) => {
          const tr = node("tr");
          [x.ref, KIND[x.kind], x.at, x.name, x.file].concat(me.admin ? [x.by] : []).forEach((v) => tr.append(node("td", v)));
          const td = node("td"), o = node("button", "فتح", "alt"); o.type = "button";
          o.onclick = async () => { o.disabled = true; try { showReport(await call({ action: "repGet", ref: x.ref }), false); } catch (e) { msg(e.message); o.disabled = false; } };
          td.append(o); tr.append(td); t.append(tr);
        });
        out.replaceChildren(t);
        if (r.total > r.rows.length) out.append(node("p", "يظهر آخر " + r.rows.length + " من " + r.total + ". استخدم البحث للوصول للأقدم.", "hint"));
      } catch (e) { out.replaceChildren(node("p", e.message, "hint")); }
    };
    b.onclick = run; q.onkeydown = (e) => { if (e.key === "Enter") run(); };
    run();
  }

  /* ===== التنقل ===== */
  function go(t) {
    tab = t; msg("");
    $("tabs").querySelectorAll("button").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.t === t)));
    const box = $("box"); box.replaceChildren();
    if (t === "list") return listView(box);
    const form = node("div"); box.append(form);
    const summarize = t === "audio" ? audioForm(form) : opticForm(form);
    const act = node("div", null, "act");
    const save = node("button", "حفظ وإصدار التقرير"); save.type = "button";
    act.append(save); box.append(act);
    box.append(node("p", "بعد الحفظ يأخذ التقرير رقماً ولا يُعدَّل. إذا فيه خطأ أصدر تقريراً جديداً.", "hint"));
    save.onclick = async () => {
      const d = collect(form);
      if (!d.pt_name || d.pt_name.length < 3) return msg("اكتب اسم المريض.");
      const summary = summarize(d);
      save.disabled = true; save.textContent = "جاري الحفظ…";
      try {
        const r = await call({ action: "repSave", kind: t, data: d, summary });
        showReport({ ref: r.ref, at: r.at, by: r.by, kind: t, data: d }, true);
      } catch (e) { msg(e.message); save.disabled = false; save.textContent = "حفظ وإصدار التقرير"; }
    };
  }

  start({
    onReady: async () => {
      try { me = await call({ action: "repMe" }); }
      catch (e) { OPDKit.hide("app", false); OPDKit.hide("noaccess", true); return; }
      const tabs = $("tabs");
      me.kinds.forEach((k) => { const b = node("button", "تقرير " + KIND[k] + " جديد", "alt"); b.type = "button"; b.dataset.t = k; b.onclick = () => go(k); tabs.append(b); });
      const l = node("button", "التقارير السابقة", "alt"); l.type = "button"; l.dataset.t = "list"; l.onclick = () => go("list"); tabs.append(l);
      go(me.kinds[0]);
    },
  });
})();
