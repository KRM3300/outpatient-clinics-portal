/* حجز موعد إضافي (تجربة المريض) — 5 ديسمبر 2026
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
  /* اسم الطبيب بالعربي: الاسم الكامل من فيدا، وإلا الاسم الأول بالعربي */
  const DAR = window.OPD_DOCTOR_AR || {}, FAR = window.OPD_FIRST_AR || {};
  function arName(d) {
    const full = String(d.full || "").toUpperCase().replace(/\s+/g, " ").trim();
    if (DAR[full]) return DAR[full];
    const first = (full || String(d.name || "").replace(/^DR\.?\s*/i, "").toUpperCase()).split(" ")[0];
    return FAR[first] || String(d.name || "").replace(/^Dr\.?\s*/i, "");
  }
  let SCH = null, CL = {}, me = null, MSGS = [];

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
      const d = (c.docs[x.name] = c.docs[x.name] || { name: x.name, full: x.fullName || x.name, slots: {}, leaves: [] });
      d.slots[x.day + "-" + x.period] = { room: x.room || "", leave: !!x.leave, date: x.date };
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
    return { periods, leave, rooms: Object.fromEntries(periods.map((p) => [p, d.slots[w + "-" + p].room])) };
  }
  const leaveText = (l) => (l && l[0] ? "إجازة من " + dmy(l[0]) + " إلى " + dmy(l[1]) : "إجازة");

  function fillClinics() {
    const s = $("clinic");
    s.replaceChildren(new Option("— اختر العيادة —", ""));
    Object.values(CL).sort((a, b) => a.label.localeCompare(b.label, "ar")).forEach((c) => s.add(new Option(c.label, c.key)));
    s.add(new Option("أخرى (بدون جدول)", OTHER));
  }

  function refresh() {
    const key = $("clinic").value, iso = $("date").value, c = CL[key];
    $("clinicOther").classList.toggle("hidden", key !== OTHER);
    const dsel = $("doctor"), keepDoc = dsel.value, psel = $("period"), keepP = psel.value;
    dsel.replaceChildren(new Option(c ? "— أي طبيب في العيادة —" : "—", ""));
    const warns = [];
    if (iso && iso < today()) warns.push("التاريخ المختار قبل اليوم.");
    if (iso && wd(iso) > 4) warns.push("التاريخ المختار يوم " + DAYN[wd(iso)] + " (عطلة نهاية الأسبوع).");
    if (c) {
      for (const d of Object.values(c.docs)) {
        let tag = "";
        if (iso) {
          const st = docState(d, iso);
          tag = st.weekend ? "" : st.leave ? " — " + leaveText(st.leave) : st.periods.length ? " — يعمل: " + st.periods.map((p) => PER[p].n.replace("الفترة ", "") + (st.rooms[p] ? " · عيادة " + st.rooms[p] : "")).join("، ") : " — لا توجد عيادة هذا اليوم";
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
        if (!st.periods.length) warns.push("د. " + arName(doc) + " ما عنده عيادة يوم " + DAYN[wd(iso)] + " حسب الجدول.");
        else { avail = st.periods; rooms = st.rooms; }
      } else {
        const set = new Set();
        for (const d of Object.values(c.docs)) { const st = docState(d, iso); if (!st.leave) st.periods.forEach((p) => { set.add(p); if (!rooms[p]) rooms[p] = st.rooms[p]; }); }
        if (set.size) avail = [...set].sort();
        else warns.push("ما فيه طبيب متاح في العيادة يوم " + DAYN[wd(iso)] + " حسب الجدول.");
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
          return '<span class="p' + (isLv ? " lv" : "") + '">' + PER[p].n.replace("الفترة ", "") + (s.room ? " · " + esc(s.room) : "") + "</span>";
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
      clinic: key === OTHER ? $("clinicOther").value.trim() : c ? c.label + (c.label !== c.key ? " - " + c.key : "") : "",
      doctor: c && $("doctor").value ? "د. " + arName(c.docs[$("doctor").value]) : "", date: $("date").value, room: $("room").value.trim(), reason: $("reason").value.trim(),
    };
    const p = $("period").value;
    if (data.pt_name.split(/\s+/).filter(Boolean).length < 3) return msg("اكتب اسم المراجع (ثلاثي على الأقل).");
    if (data.pt_id.length < 4) return msg("اكتب رقم الهوية أو رقم الملف.");
    if (!/^05\d{8}$/.test(data.phone)) return msg("رقم الجوال لازم يبدأ بـ 05 ويتكون من 10 أرقام.");
    if (!data.clinic) return msg("اختر العيادة.");
    if (!data.date) return msg("اختر التاريخ.");
    if (p === "") return msg("اختر الفترة.");
    const warns = $("check").dataset.warns || "";
    if (warns && !$("confirm").checked) return msg("فيه تنبيه على الجدول. راجعه، وإذا الحجز مقصود علّم «أؤكد الحجز رغم التنبيه».");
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
    if (!MSGS.length) return box.append(node("p", "ما فيه رسائل.", "hint"));
    for (const m of MSGS) {
      const k = Object.assign({ ref: m.ref, name: m.name, phone: m.phone }, m.booking || {});
      const sent = m.status === "تم الإرسال";
      const el = node("div", null, "msg" + (sent ? " sent" : ""));
      const top = node("div", null, "top");
      top.append(node("strong", m.name + " · " + m.ref), node("span", m.status, "st"));
      el.append(top);
      el.append(node("p", (k.clinic || "") + (k.room ? " · العيادة " + k.room : "") + " · " + (k.day || "") + " " + dmy(k.date) + " · الحضور " + (k.time || "") + (sent ? " — أرسلها " + m.sent_by + " " + m.sent_at : ""), "hint"));
      if (!sent && m.fail_by) el.append(node("p", "محاولة لم تتم: " + m.fail_by + " " + (m.fail_at || ""), "hint fail"));
      const text = OPDCard.withLink(m.text);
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
      OPDCard.sendButton(bSend, getFile, waLink(m.phone, text), text, msg, sent ? null : showDone);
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
      try { me = await call({ action: "pbMe" }); }
      catch (e) { OPDKit.hide("app", false); OPDKit.hide("noaccess", true); return; }
      const s = await api.rpc("opd_clinic_schedule_get");
      if (s.data) buildSchedule(s.data);
      else msg("تعذر تحميل جدول العيادات. تقدر تكمل الحجز بدون الجدول.");
      fillClinics();
      $("date").min = today();
      ["clinic", "date", "doctor", "period"].forEach((id) => $(id).addEventListener("change", () => { if (id !== "period") delete $("room").dataset.manual; refresh(); }));
      $("room").addEventListener("input", () => { $("room").dataset.manual = "1"; });
      $("save").onclick = save;
      $("qGo").onclick = loadList;
      $("q").onkeydown = (e) => { if (e.key === "Enter") loadList(); };
      document.querySelectorAll("#tabs button").forEach((b) => (b.onclick = () => go(b.dataset.t)));
      refresh();
      loadMsgs();
    },
  });
})();
