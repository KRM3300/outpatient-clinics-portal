/* حجز موعد إضافي — 5 ديسمبر 2026. 23 ديسمبر: 3 أنواع بصلاحيات منفصلة:
   «تحويل مرفوض» (rr_book: طلبات rejected_referral → opd_booking_book_rr ثم bookingmsg)،
   «تجربة المريض» (pe_book: pebook كما هو)، «العيادات» (clinic_book: opd_clinic_extra_book ثم bookingmsg {extra}).
   رسائل التحويل المرفوض والعيادات تدخل «سجل الرسائل» في الخدمات الإلكترونية.
   الحجز وسجل الرسائل في شيت عبر دالة pebook. الجدول من opd_clinic_schedule_get (جدول الأسبوع + الإجازات).
   وقت الحضور = آخر ساعة من فترة الطبيب. البطاقة تُرسم هنا صورة (A4) وتُرسل بالواتساب ولا تُحفظ. */
(() => {
  const { api, $, node, msg, start, today } = OPDKit;
  const AR = window.OPD_CLINIC_AR || {};
  const PER = [
    { n: "الفترة الصباحية", r: "7:30 – 11:30", t: "10:30 ص" },
    { n: "الفترة الظهرية", r: "11:30 – 3:30", t: "2:30 م" },
    { n: "الفترة المسائية", r: "3:30 – 7:30", t: "6:30 م" },
  ];
  const DAYN = ["الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"];
  const OTHER = "__other";
  /* [2026-12-29] المناظير لموظف تنسيق العمليات (قرار خالد: مشاري): بدون طبيب، والوقت ثابت من 9:00 إلى 9:30 صباحاً (يُحفظ 09:00)، بدون قيود الجدول */
  const ENDO = "__endo"; let ENDO_DOCS = null;
  /* اسم الطبيب بالعربي: الاسم الكامل من فيدا، وإلا الاسم الأول بالعربي */
  const DAR = window.OPD_DOCTOR_AR || {}, FAR = window.OPD_FIRST_AR || {};
  function arName(d) {
    const full = String(d.full || "").toUpperCase().replace(/\s+/g, " ").trim();
    if (DAR[full]) return DAR[full];
    const first = (full || String(d.name || "").replace(/^DR\.?\s*/i, "").toUpperCase()).split(" ")[0];
    return FAR[first] || String(d.name || "").replace(/^Dr\.?\s*/i, "");
  }
  let SCH = null, CL = {}, me = null, MSGS = [];
  const T24 = ["10:30", "14:30", "18:30"];
  const KINDS = { rr: ["تحويل مرفوض", "rr_book"], pe: ["تجربة المريض", "pe_book"], clinic: ["العيادات", "clinic_book"] };
  let ALLOWED = [], kind = "", RR = [], rrSel = null, lastExtra = null;
  /* [2026-12-23] الرسالة تطلع حيث يشوفها الموظف (كانت فوق الصفحة وهو عند زر الحفظ)، ونوع الحجز الأخير يُتذكّر */
  /* [2026-12-25] رابط يفتح «سجل الرسائل» على رسالة هذا المراجع، وزر الإرسال هناك يرسل النص والبطاقة لجواله */
  const msgsUrl = (mobile) => "../eservices/?tab=messages&mob=" + encodeURIComponent(String(mobile || "").replace(/\D/g, "").slice(-9));
  function sendNow(mobile) {
    const a = node("a", "إرسال الرسالة الآن من «سجل الرسائل» 📲", "btn-link");
    a.href = msgsUrl(mobile);
    const m = $("message"); if (m) { m.append(document.createElement("br"), a); }
  }
  const say = (t) => { msg(t); const m = $("message"); if (m && t) { m.scrollIntoView({ behavior: "smooth", block: "center" }); m.classList.add("flash"); setTimeout(() => m.classList.remove("flash"), 2500); } };
  const remember = (k) => { try { localStorage.setItem("eb_kind", k); } catch (e) { /* تجاهل */ } };
  const recall = () => { try { return localStorage.getItem("eb_kind") || ""; } catch (e) { return ""; } };

  async function call(body) {
    const { data: res, error } = await api.functions.invoke("pebook", { body });
    if (error) {
      let m = error.message;
      try { const j = await error.context.json(); m = j.error || m; } catch {}
      throw new Error(m === "not_authorized" ? "لا توجد صلاحية «حجز موعد إضافي»" : m);
    }
    if (!res || !res.ok) throw new Error((res && res.error) || "تعذر الاتصال");
    return res.data;
  }
  const esc = (v) => String(v == null ? "" : v).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
  const wd = (iso) => new Date(iso + "T12:00:00").getDay();
  const dmy = (iso) => (iso ? iso.slice(8, 10) + "/" + iso.slice(5, 7) + "/" + iso.slice(0, 4) : "");
  const toIso = (s) => { const m = String(s || "").match(/^(\d{1,2})-(\d{1,2})-(\d{4})$/); return m ? m[3] + "-" + m[2].padStart(2, "0") + "-" + m[1].padStart(2, "0") : ""; };

  /* ===== الجدول ===== */
  function buildSchedule(data) {
    SCH = data; CL = {};
    for (const x of data.SCH_DATA || []) {
      const c = (CL[x.clinic] = CL[x.clinic] || { key: x.clinic, label: AR[x.clinic] || x.clinic, docs: {} });
      /* [2026-12-29] الطبيب وعيادة الفرز الخاصة به («Dr. X (فرز)») طبيب واحد، والفرز يُكتب بجانب فترته */
      const tri = /\(فرز\)\s*$/.test(x.name || ""), base = String(x.name || "").replace(/\s*\(فرز\)\s*$/, "");
      const d = (c.docs[base] = c.docs[base] || { name: base, full: x.fullName || base, slots: {}, leaves: [] });
      d.slots[x.day + "-" + x.period] = { room: x.room || "", leave: !!x.leave, date: x.date, tri };
      const ls = toIso(x.leaveStart), le = toIso(x.leaveEnd);
      if (x.leave && ls && le && !d.leaves.some((l) => l[0] === ls && l[1] === le)) d.leaves.push([ls, le]);
    }
  }
  /* حالة الطبيب في تاريخ: الفترات، الإجازة، الغرفة. التواريخ بعد أسبوع الجدول تأخذ نفس النمط الأسبوعي */
  function docState(d, iso) {
    const w = wd(iso);
    if (w > 4) return { periods: [], leave: null, weekend: true };
    const periods = [0, 1, 2].filter((p) => d.slots[w + "-" + p]);
    let leave = d.leaves.find((l) => iso >= l[0] && iso <= l[1]) || null;
    if (!leave && SCH && SCH.WEEK && SCH.WEEK[w] === iso && periods.some((p) => d.slots[w + "-" + p].leave)) leave = ["", ""];
    return { periods, leave, rooms: Object.fromEntries(periods.map((p) => [p, d.slots[w + "-" + p].room])), tri: Object.fromEntries(periods.map((p) => [p, d.slots[w + "-" + p].tri])) };
  }
  let BLOCK = [];
  const minRR = () => OPDKit.addDays ? OPDKit.addDays(today(), 3) : new Date(Date.now() + 3 * 864e5).toISOString().slice(0, 10);
  const leaveText = (l) => (l && l[0] ? "إجازة من " + dmy(l[0]) + " إلى " + dmy(l[1]) : "إجازة");

  function fillClinics() {
    const s = $("clinic");
    s.replaceChildren(new Option("— اختر العيادة —", ""));
    Object.values(CL).sort((a, b) => a.label.localeCompare(b.label, "ar")).forEach((c) => s.add(new Option(c.label, c.key)));
    if (ENDO_DOCS && kind === "clinic") s.add(new Option("المناظير (تنسيق العمليات)", ENDO));
    s.add(new Option("أخرى (بدون جدول)", OTHER));
  }
  function refreshEndo(iso) {
    const dsel = $("doctor"), psel = $("period");
    dsel.replaceChildren(new Option("—", "")); $("docBox").classList.add("hidden");
    psel.replaceChildren(new Option("من 9:00 إلى 9:30 صباحاً", "endo")); psel.value = "endo"; psel.disabled = true; $("perLbl").textContent = "الوقت";
    BLOCK = []; const warns = [];
    if (iso && iso < today()) warns.push("التاريخ المختار قبل اليوم.");
    if (iso && wd(iso) > 4) warns.push("التاريخ المختار يوم " + DAYN[wd(iso)] + " (عطلة نهاية الأسبوع).");
    const box = $("check"); box.replaceChildren();
    if (warns.length) { const w = node("div", null, "warn"); w.innerHTML = warns.map(esc).join("<br>"); box.append(w); }
    else box.append(node("div", "حجز مناظير: الموعد من 9:00 إلى 9:30 صباحاً.", "ok"));
    $("confirmBox").classList.toggle("hidden", !warns.length);
    if (!warns.length) $("confirm").checked = false;
    box.dataset.warns = warns.join(" ");
    $("schBox").replaceChildren(); $("schInfo").textContent = "";
  }

  function refresh() {
    const key = $("clinic").value, iso = $("date").value, c = CL[key];
    $("clinicOther").classList.toggle("hidden", key !== OTHER);
    if (key === ENDO && ENDO_DOCS) return refreshEndo(iso);
    $("docBox").classList.remove("hidden"); $("period").disabled = false; $("perLbl").textContent = "الفترة";
    const dsel = $("doctor"), keepDoc = dsel.value, psel = $("period"), keepP = psel.value;
    dsel.replaceChildren(new Option(c ? "— أي طبيب في العيادة —" : "—", ""));
    const warns = []; BLOCK = [];
    if (iso && iso < today()) warns.push("التاريخ المختار قبل اليوم.");
    if (kind === "rr" && iso && iso < minRR()) BLOCK.push("يجب أن يكون موعد التحويل المرفوض بعد 3 أيام على الأقل (من " + dmy(minRR()) + ").");
    if (iso && wd(iso) > 4) warns.push("التاريخ المختار يوم " + DAYN[wd(iso)] + " (عطلة نهاية الأسبوع).");
    if (c) {
      for (const d of Object.values(c.docs)) {
        let tag = "";
        if (iso) {
          const st = docState(d, iso);
          tag = st.weekend ? "" : st.leave ? " — " + leaveText(st.leave) : st.periods.length ? " — يعمل: " + st.periods.map((p) => PER[p].n.replace("الفترة ", "") + (st.tri[p] ? " · فرز" : "") + (st.rooms[p] ? " · عيادة " + st.rooms[p] : "")).join("، ") : " — لا توجد عيادة هذا اليوم";
        }
        const o = new Option("د. " + arName(d) + tag, d.name);
        dsel.add(o);
      }
      if ([...dsel.options].some((o) => o.value === keepDoc)) dsel.value = keepDoc;
    }
    /* الفترات المتاحة */
    let avail = [0, 1, 2], rooms = {};
    const doc = c && dsel.value ? c.docs[dsel.value] : null;
    if (c && iso && wd(iso) <= 4) {
      if (doc) {
        const st = docState(doc, iso);
        if (st.leave) warns.push("د. " + arName(doc) + ": " + leaveText(st.leave) + ".");
        if (!st.periods.length) warns.push("د. " + arName(doc) + " ليست لديه عيادة يوم " + DAYN[wd(iso)] + " حسب الجدول.");
        else { avail = st.periods; rooms = st.rooms; }
      } else {
        const set = new Set();
        for (const d of Object.values(c.docs)) { const st = docState(d, iso); if (!st.leave) st.periods.forEach((p) => { set.add(p); if (!rooms[p]) rooms[p] = st.rooms[p]; }); }
        if (set.size) avail = [...set].sort();
        else warns.push("لا يوجد طبيب متاح في العيادة يوم " + DAYN[wd(iso)] + " حسب الجدول.");
      }
    }
    psel.replaceChildren(new Option("— اختر الفترة —", ""));
    avail.forEach((p) => psel.add(new Option(PER[p].n + " (" + PER[p].r + ") · الحضور " + PER[p].t, String(p))));
    if (keepP !== "" && [...psel.options].some((o) => o.value === keepP)) psel.value = keepP;
    else if (avail.length === 1) psel.value = String(avail[0]);
    /* رقم العيادة تلقائي من الجدول، وإذا ما فيه يبقى فاضي */
    if (!$("room").dataset.manual) $("room").value = psel.value !== "" ? rooms[psel.value] || "" : "";
    /* التنبيهات */
    const box = $("check");
    box.replaceChildren();
    if (BLOCK.length) { const w = node("div", null, "warn"); w.innerHTML = BLOCK.map(esc).join("<br>"); box.append(w); }
    if (warns.length) { const w = node("div", null, "warn"); w.innerHTML = warns.map(esc).join("<br>"); box.append(w); }
    else if (c && iso && psel.value !== "") box.append(node("div", "الموعد متوافق مع جدول العيادة. وقت الحضور " + PER[+psel.value].t + (($("room").value) ? " · العيادة رقم " + $("room").value : ""), "ok"));
    $("confirmBox").classList.toggle("hidden", !warns.length);
    if (!warns.length) $("confirm").checked = false;
    box.dataset.warns = warns.join(" ");
    drawSchedule(c, iso, dsel.value);
    $("schInfo").textContent = SCH ? "جدول أسبوع " + dmy(SCH.WEEK[0]) + " – " + dmy(SCH.WEEK[4]) + ". التواريخ بعده تأخذ نفس الجدول الأسبوعي، والإجازات حسب تواريخها." : "";
  }

  function drawSchedule(c, iso, docName) {
    const box = $("schBox");
    if (!c) return box.replaceChildren();
    const w = iso ? wd(iso) : -1;
    let h = '<table class="sch"><tr><th>الطبيب</th>' + [0, 1, 2, 3, 4].map((i) => "<th>" + DAYN[i] + "</th>").join("") + "</tr>";
    for (const d of Object.values(c.docs)) {
      const lv = iso ? d.leaves.find((l) => iso >= l[0] && iso <= l[1]) : null;
      h += '<tr><td class="doc">' + esc("د. " + arName(d)) + (d.leaves.length ? '<span class="lvtag">' + d.leaves.map((l) => "إجازة " + dmy(l[0]) + " – " + dmy(l[1])).map(esc).join("<br>") + "</span>" : "") + "</td>";
      for (let i = 0; i < 5; i++) {
        const cells = [0, 1, 2].filter((p) => d.slots[i + "-" + p]).map((p) => {
          const s = d.slots[i + "-" + p];
          const isLv = (i === w && lv) || (s.leave && SCH.WEEK[i] === iso);
          return '<span class="p' + (isLv ? " lv" : "") + '">' + PER[p].n.replace("الفترة ", "") + (s.tri ? " · فرز" : "") + (s.room ? " · " + esc(s.room) : "") + "</span>";
        });
        h += "<td" + (i === w && (!docName || docName === d.name) ? ' class="sel"' : "") + ">" + (cells.join("") || "—") + "</td>";
      }
      h += "</tr>";
    }
    box.innerHTML = h + "</table>";
  }

  /* ===== الحفظ ===== */
  async function save() {
    const key = $("clinic").value, c = CL[key];
    const data = {
      pt_name: $("pt_name").value.trim(), pt_id: $("pt_id").value.trim(), phone: $("phone").value.replace(/\D/g, ""),
      clinic: key === ENDO ? "المناظير" : key === OTHER ? $("clinicOther").value.trim() : c ? c.label + (c.label !== c.key ? " - " + c.key : "") : "",
      doctor: key === ENDO ? "" : c && $("doctor").value ? "د. " + arName(c.docs[$("doctor").value]) : "", date: $("date").value, room: $("room").value.trim(), reason: $("reason").value.trim(),
    };
    const p = $("period").value;
    if (kind === "rr" && !rrSel) return msg("اختر حالة التحويل المرفوض من القائمة أعلاه.");
    if (kind !== "rr" && data.pt_name.split(/\s+/).filter(Boolean).length < 3) return msg("اكتب اسم المراجع (ثلاثي على الأقل).");
    if (kind !== "rr" && data.pt_id.length < 4) return msg("اكتب رقم الهوية أو رقم الملف.");
    if (kind !== "pe" && data.reason.length < 2) return msg("اكتب سبب الحجز.");
    if (!/^05\d{8}$/.test(data.phone)) return msg("يجب أن يبدأ رقم الجوال بـ 05 ويتكون من 10 أرقام.");
    if (!data.clinic) return msg("اختر العيادة.");
    if (!data.date) return msg("اختر التاريخ.");
    if (p === "") return msg("اختر الفترة.");
    const warns = $("check").dataset.warns || "";
    if (warns && !$("confirm").checked) return msg("يوجد تنبيه على الجدول. راجعه، وإذا كان الحجز مقصوداً فعلّم «أؤكد الحجز رغم التنبيه».");
    if (BLOCK.length) return msg(BLOCK.join(" "));
    if (kind === "rr") return saveRR(data, +p);
    if (kind === "clinic") return saveClinic(data, key === ENDO ? "endo" : +p);
    const docEn = c && $("doctor").value ? c.docs[$("doctor").value].full : "";
    Object.assign(data, { period: PER[+p].n, time: PER[+p].t, note: [docEn ? "فيدا: " + docEn : "", warns].filter(Boolean).join(" · ").slice(0, 200) });
    const b = $("save"); b.disabled = true; b.textContent = "جاري الحفظ…";
    try {
      const r = await call({ action: "pbSave", data });
      msg("تم الحجز " + r.ref + " وتحوّل لسجل الرسائل.");
      for (const id of ["pt_name", "pt_id", "phone", "reason", "room", "clinicOther"]) $(id).value = "";
      delete $("room").dataset.manual;
      $("confirm").checked = false;
      refresh();
      go("msgs");
    } catch (e) { msg(e.message); }
    finally { b.disabled = false; b.textContent = "حفظ الحجز وتحويله لسجل الرسائل"; }
  }

  async function queueMsg(body) {
    const { data: res, error } = await api.functions.invoke("bookingmsg", { body });
    if (error) { let m = error.message; try { const j = await error.context.json(); m = j.error || m; } catch {} return m; }
    return res && res.ok ? "" : (res && res.error) || "تعذر الإرسال لسجل الرسائل";
  }
  const ERR = { DATE_MIN3: "يجب أن يكون الموعد بعد 3 أيام على الأقل.", MOBILE: "يجب أن يبدأ رقم الجوال بـ 05 ويتكون من 10 أرقام.", TIME: "الوقت غير صحيح.", DATE: "التاريخ قبل اليوم.", not_authorized: "لا توجد صلاحية لهذا النوع من الحجز.", "Not authorized": "لا توجد صلاحية لهذا النوع من الحجز.", "Finalized request": "هذه الحالة حُجز لها من قبل." };
  const errText = (e) => { const m = String(e && e.message || e); for (const k in ERR) if (m.includes(k)) return ERR[k]; return m; };
  function busy(on) { const b = $("save"); b.disabled = on; b.textContent = on ? "جاري الحفظ…" : saveLabel(); }
  const saveLabel = () => (kind === "pe" ? "حفظ الحجز وتحويله لسجل الرسائل" : "حفظ الحجز وإرسال الموعد لسجل الرسائل");
  function resetForm() {
    for (const id of ["pt_name", "pt_id", "phone", "reason", "room", "clinicOther"]) $(id).value = "";
    delete $("room").dataset.manual; $("confirm").checked = false; rrSel = null; refresh();
  }
  async function saveRR(data, p) {
    busy(true);
    try {
      const r = await api.rpc("opd_booking_book_rr", { p_id: rrSel.id, p_date: data.date, p_time: T24[p], p_mobile: data.phone, p_clinic: data.clinic, p_doctor: data.doctor || null });
      if (r.error) throw r.error;
      const err = await queueMsg({ id: rrSel.id });
      say(err ? "تم الحجز، لكن الرسالة ما دخلت «سجل الرسائل»: " + err : "تم الحجز ✓ ودخلت رسالة الموعد «سجل الرسائل» في الخدمات الإلكترونية.");
      if (!err) sendNow(data.phone);
      resetForm(); await loadRR();
    } catch (e) { say(errText(e)); } finally { busy(false); }
  }
  async function saveClinic(data, p) {
    busy(true);
    try {
      const r = await api.rpc("opd_clinic_extra_book", { p: { name: data.pt_name, pid: data.pt_id, mobile: data.phone, clinic: data.clinic, doctor: data.doctor, date: data.date, time: p === "endo" ? "09:00" : T24[p], period: p === "endo" ? "المناظير 9:00 – 9:30" : PER[p].n, room: data.room, reason: data.reason } });
      if (r.error) throw r.error;
      const err = await queueMsg({ extra: r.data });
      lastExtra = r.data;
      resetForm();
      go("list");
      say(err ? "تم الحجز ✓ لكن الرسالة ما دخلت «سجل الرسائل»: " + err + ". يمكنك إعادة إرسالها من الجدول أدناه." : "تم الحجز ✓ وأُضيفت رسالة الموعد إلى «سجل الرسائل» في الخدمات الإلكترونية. الحجز في أول سطر أدناه.");
      if (!err) sendNow(data.phone);
    } catch (e) { say(errText(e)); } finally { busy(false); }
  }
  /* ===== التحويل المرفوض: القائمة ===== */
  function matchClinic(name) {
    const n = String(name || "").toUpperCase();
    const hit = Object.values(CL).find((c) => n.includes(String(c.key).toUpperCase()) || (c.label && n.includes(String(c.label).toUpperCase())));
    return hit ? hit.key : "";
  }
  async function loadRR() {
    const box = $("rrList"); box.replaceChildren(node("p", "جاري التحميل…", "hint"));
    const r = await api.rpc("opd_rr_pending");
    if (r.error) return box.replaceChildren(node("p", errText(r.error), "hint"));
    RR = r.data || []; box.replaceChildren();
    if (!RR.length) return box.append(node("p", "لا توجد حالات تنتظر موعداً.", "hint"));
    for (const x of RR) {
      const it = node("div", null, "rr-item" + (rrSel && rrSel.id === x.id ? " sel" : "")), info = node("div");
      info.append(node("strong", x.patient_name + " · ملف " + x.patient_identifier), node("p", (x.clinic_name || "") + (x.doctor_name ? " · " + x.doctor_name : "") + " · سبب الرفض: " + (x.reason || "—") + (x.patient_mobile ? "" : " · الجوال غير مسجل"), "hint"));
      const b = node("button", rrSel && rrSel.id === x.id ? "مختارة" : "اختيار", rrSel && rrSel.id === x.id ? "" : "alt"); b.type = "button";
      b.onclick = () => pickRR(x);
      const lt = node("button", "خطاب الرفض", "alt"); lt.type = "button";
      lt.onclick = async () => {
        const p = await api.rpc("opd_rr_letter", { p_req: x.id });
        if (p.error || !p.data) return msg("لا يوجد خطاب رفض مرفوع لهذه الحالة.");
        const u = await api.storage.from("extref-letters").createSignedUrl(p.data, 120);
        if (u.error || !u.data) return msg("تعذّر فتح الخطاب.");
        window.open(u.data.signedUrl, "_blank", "noopener");
      };
      const acts = node("div"); acts.style.display = "flex"; acts.style.gap = "6px"; acts.append(lt, b);
      it.append(info, acts); box.append(it);
    }
  }
  function pickRR(x) {
    rrSel = x;
    $("pt_name").value = x.patient_name || ""; $("pt_id").value = x.patient_identifier || ""; $("phone").value = x.patient_mobile || "";
    $("reason").value = "تحويل مرفوض: " + (x.reason || "");
    const k = matchClinic(x.clinic_name);
    $("clinic").value = k || OTHER; if (!k) $("clinicOther").value = x.clinic_name || "";
    $("date").min = minRR(); if (!$("date").value || $("date").value < minRR()) $("date").value = "";
    delete $("room").dataset.manual; refresh(); loadRR();
    $("phone").focus();
  }
  function setKind(k) {
    kind = k; rrSel = null;
    document.querySelectorAll("#kinds button").forEach((b) => { const on = b.dataset.k === k; b.className = on ? "" : "alt"; b.setAttribute("aria-pressed", String(on)); });
    const rr = k === "rr";
    $("rrBox").classList.toggle("hidden", !rr);
    $("newTitle").textContent = rr ? "حجز موعد لتحويل مرفوض" : k === "clinic" ? "حجز إضافي للعيادات" : "حجز جديد (تجربة المريض)";
    $("reasonTitle").textContent = rr ? "سبب رفض التحويل" : "سبب الحجز";
    ["pt_name", "pt_id"].forEach((id) => { $(id).readOnly = rr; });
    $("reason").readOnly = rr;
    document.querySelector('#tabs [data-t="msgs"]').classList.toggle("hidden", k !== "pe");
    document.querySelector('#tabs [data-t="list"]').classList.toggle("hidden", k === "rr");
    $("date").min = rr ? minRR() : today();
    if (SCH || ENDO_DOCS) { const keep = $("clinic").value; fillClinics(); if ([...$("clinic").options].some((o) => o.value === keep)) $("clinic").value = keep; }
    resetForm(); busy(false); go("new");
    if (rr) loadRR();
  }
  /* ===== حجوزات العيادات ===== */
  async function loadClinicList() {
    const out = $("bookList"); out.replaceChildren(node("p", "جاري التحميل…", "hint"));
    const r = await api.rpc("opd_clinic_extra_list", { p_q: $("q").value.trim() });
    if (r.error) return out.replaceChildren(node("p", errText(r.error), "hint"));
    if (!r.data.length) return out.replaceChildren(node("p", "لا توجد حجوزات.", "hint"));
    const t = node("table", null, "lst");
    t.innerHTML = "<tr><th>الإدخال</th><th>المراجع</th><th>الهوية/الملف</th><th>العيادة</th><th>الطبيب</th><th>الموعد</th><th>الحضور</th><th>الموظف</th><th>سبب الحجز</th><th>الرسالة</th></tr>";
    for (const x of r.data) {
      const tr = node("tr");
      if (x.id === lastExtra) tr.className = "new-row";
      [String(x.created_at).slice(0, 10).split("-").reverse().join("/"), x.patient_name, x.patient_identifier, x.clinic_name + (x.room ? " (" + x.room + ")" : ""), x.doctor_name, DAYN[wd(x.booked_date)] + " " + dmy(x.booked_date), x.booked_time, x.created_by_name, x.reason].forEach((v) => tr.append(node("td", v || "—")));
      const td = node("td");
      if (x.msg_status === "queued") { td.append(node("span", "في سجل الرسائل · ")); const a = node("a", "إرسال الآن 📲"); a.href = msgsUrl(x.patient_mobile); td.append(a); }
      else {
        const b = node("button", "إعادة الإرسال", "alt"); b.type = "button";
        b.onclick = async () => { b.disabled = true; const e = await queueMsg({ extra: x.id }); say(e ? "ما دخلت الرسالة: " + e : "دخلت الرسالة «سجل الرسائل» ✓"); if (!e) loadClinicList(); else b.disabled = false; };
        td.append(node("span", "لم تدخل "), b);
      }
      tr.append(td);
      t.append(tr);
    }
    out.replaceChildren(t);
  }

  /* ===== البطاقة: assets/appt-card.js ===== */
  const { file: cardFile, download, waLink } = window.OPDCard;
  /* ===== سجل الرسائل ===== */
  async function loadMsgs() {
    const box = $("msgList");
    box.replaceChildren(node("p", "جاري التحميل…", "hint"));
    try { MSGS = (await call({ action: "pbMsgs" })).rows || []; } catch (e) { return box.replaceChildren(node("p", e.message, "hint")); }
    const pending = MSGS.filter((m) => m.status !== "تم الإرسال").length;
    document.querySelector('#tabs [data-t="msgs"]').textContent = "سجل الرسائل" + (pending ? " (" + pending + ")" : "");
    box.replaceChildren();
    if (!MSGS.length) return box.append(node("p", "لا توجد رسائل.", "hint"));
    for (const m of MSGS) {
      const k = Object.assign({ ref: m.ref, name: m.name, phone: m.phone }, m.booking || {});
      const sent = m.status === "تم الإرسال";
      const el = node("div", null, "msg" + (sent ? " sent" : ""));
      const top = node("div", null, "top");
      top.append(node("strong", m.name + " · " + m.ref), node("span", m.status, "st"));
      el.append(top);
      el.append(node("p", (k.clinic || "") + (k.room ? " · العيادة " + k.room : "") + " · " + (k.day || "") + " " + dmy(k.date) + " · الحضور " + (k.time || "") + (sent ? " — أرسلها " + m.sent_by + " " + m.sent_at : ""), "hint"));
      if (!sent && m.fail_by) el.append(node("p", "محاولة لم تتم: " + m.fail_by + " " + (m.fail_at || ""), "hint fail"));
      const text = OPDCard.withLink(k.clinic && /^\d{4}-\d{2}-\d{2}$/.test(k.date || "") && k.time ? OPDCard.bookingText(k) : m.text);
      const pre = node("pre", text); el.append(pre);
      const act = node("div", null, "act");
      const bSend = node("button", "إرسال بالواتساب"); bSend.type = "button";
      const bDl = node("button", "تنزيل البطاقة", "alt"); bDl.type = "button";
      act.append(bSend, bDl); el.append(act);
      /* بعد محاولة الإرسال بس: «تم الإرسال» أو «لم يتم» */
      const done = node("div", null, "act done hidden");
      const bDone = node("button", "تم الإرسال"); bDone.type = "button";
      const bFail = node("button", "لم يتم", "alt"); bFail.type = "button";
      done.append(node("span", "أرسلت الرسالة؟", "hint"), bDone, bFail);
      if (!sent) el.append(done);
      const showDone = () => done.classList.remove("hidden");
      const getFile = OPDCard.fileGetter(k);
      bDl.onclick = async () => { try { download(await getFile(bDl)); } catch (e) { msg("تعذر تجهيز البطاقة: " + e.message); } };
      if (sent) { bSend.textContent = "إعادة الإرسال"; }
      OPDCard.sendButton(bSend, getFile, waLink(m.phone, text), text, msg, sent ? null : showDone, { urlFor: (t) => waLink(m.phone, t), date: k.date, key: "PE#" + m.ref });
      bDone.onclick = async () => {
        bDone.disabled = true;
        try { await call({ action: "pbSent", ref: m.ref }); await loadMsgs(); } catch (e) { msg(e.message); bDone.disabled = false; }
      };
      bFail.onclick = async () => {
        bFail.disabled = bDone.disabled = true;
        try { await call({ action: "pbFail", ref: m.ref }); msg("سُجلت محاولة لم تتم، والرسالة باقية في القائمة."); await loadMsgs(); } catch (e) { msg(e.message); bFail.disabled = bDone.disabled = false; }
      };
      box.append(el);
    }
  }

  /* ===== الحجوزات ===== */
  async function loadList() {
    if (kind === "clinic") return loadClinicList();
    const out = $("bookList");
    out.replaceChildren(node("p", "جاري التحميل…", "hint"));
    try {
      const r = await call({ action: "pbList", q: $("q").value.trim() });
      if (!r.rows.length) return out.replaceChildren(node("p", "لا توجد حجوزات.", "hint"));
      const t = node("table", null, "lst");
      t.innerHTML = "<tr><th>رقم الحجز</th><th>الإدخال</th><th>المراجع</th><th>الهوية/الملف</th><th>العيادة</th><th>الطبيب</th><th>الموعد</th><th>الحضور</th><th>الموظف</th><th>سبب الحجز</th></tr>";
      for (const x of r.rows) {
        const tr = node("tr");
        [x.ref, x.at, x.name, x.pid, x.clinic + (x.room ? " (" + x.room + ")" : ""), x.doctor, (x.day || "") + " " + dmy(x.date), x.time, x.by, x.reason].forEach((v) => tr.append(node("td", v || "—")));
        t.append(tr);
      }
      out.replaceChildren(t);
      if (r.total > r.rows.length) out.append(node("p", "يظهر آخر " + r.rows.length + " من " + r.total + ".", "hint"));
    } catch (e) { out.replaceChildren(node("p", e.message, "hint")); }
  }

  function go(t) {
    document.querySelectorAll("#tabs button").forEach((b) => b.setAttribute("aria-pressed", String(b.dataset.t === t)));
    ["new", "msgs", "list"].forEach((v) => $("v-" + v).classList.toggle("hidden", v !== t));
    if (t === "msgs") loadMsgs();
    if (t === "list") loadList();
  }

  start({
    onReady: async () => {
      const checks = await Promise.all(Object.entries(KINDS).map(async ([k, v]) => [k, (await api.rpc("opd_has_perm", { p: v[1] })).data === true]));
      ALLOWED = checks.filter((c) => c[1]).map((c) => c[0]);
      /* التحويل المرفوض يحجزه أيضاً صاحب الحجز الإضافي للعيادات (قرار 31-12-2026) */
      if (!ALLOWED.includes("rr") && ALLOWED.includes("clinic")) ALLOWED.unshift("rr");
      if (ALLOWED.includes("pe")) { try { me = await call({ action: "pbMe" }); } catch (e) { ALLOWED = ALLOWED.filter((k) => k !== "pe"); } }
      if (!ALLOWED.length) { OPDKit.hide("app", false); OPDKit.hide("noaccess", true); return; }
      for (const k of ALLOWED) { const b = node("button", KINDS[k][0], "alt"); b.type = "button"; b.dataset.k = k; b.onclick = () => { remember(k); setKind(k); }; $("kinds").append(b); }
      if (ALLOWED.includes("clinic")) { const e = await api.rpc("opd_endo_doctors"); ENDO_DOCS = Array.isArray(e.data) && e.data.length ? e.data : null; }
      const s = await api.rpc("opd_clinic_schedule_get");
      if (s.data) buildSchedule(s.data);
      else msg("تعذّر تحميل جدول العيادات. يمكنك إكمال الحجز دون الجدول.");
      fillClinics();
      $("date").min = today();
      ["clinic", "date", "doctor", "period"].forEach((id) => $(id).addEventListener("change", () => { if (id !== "period") delete $("room").dataset.manual; refresh(); }));
      $("room").addEventListener("input", () => { $("room").dataset.manual = "1"; });
      $("save").onclick = save;
      $("qGo").onclick = loadList;
      $("q").onkeydown = (e) => { if (e.key === "Enter") loadList(); };
      document.querySelectorAll("#tabs button").forEach((b) => (b.onclick = () => go(b.dataset.t)));
      const last = recall();
      setKind(ALLOWED.includes(last) ? last : ALLOWED.includes("clinic") ? "clinic" : ALLOWED[0]);
      if (kind === "pe") loadMsgs();
      /* [2027-01-01] من «الخدمات الإلكترونية ← تحويل مرفوض»: ?rr=رقم الطلب يفتح حجزه مباشرة */
      const rrId = new URLSearchParams(location.search).get("rr");
      if (rrId && ALLOWED.includes("rr")) {
        setKind("rr");
        loadRR().then(() => { const x = (RR || []).find((y) => y.id === rrId); if (x) pickRR(x); else msg("هذه الحالة حُجزت أو لم تعد بانتظار موعد."); });
      }
    },
  });
})();
