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
  const MON = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"];
  const STEPS = ["احضر قبل موعدك بـ 15 دقيقة", "توجّه للاستقبال لتسجيل الوصول", "ثم إلى العلامات الحيوية", "انتظر عند باب العيادة {room} وسيتم خدمتك"];
  const SERV = ["طلب موعد أو تأجيله أو تقديمه", "توصيل الأدوية", "حجز البرامج العلاجية", "تأجيل أو إلغاء العمليات", "أرقام واتساب الأقسام"];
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

  /* ===== البطاقة (صفحة A4 794×1123) ===== */
  function cardHtml(k) {
    const iso = k.date || "", room = k.room || "";
    /* قوائم مرسومة يدوياً (أرقام ونقاط) لأن ترقيم القوائم ينعكس في الصورة */
    const steps = STEPS.map((s, i) => '<div style="display:flex;gap:10px;align-items:flex-start;margin:8px 0"><span style="flex:none;width:26px;height:26px;border-radius:50%;background:#0f3a57;color:#fff;font-size:14px;font-weight:700;display:flex;align-items:center;justify-content:center">' + (i + 1) + "</span><span>" + esc(s.replace("{room}", room ? "رقم " + room : "")) + "</span></div>").join("");
    const serv = SERV.map((s) => '<div style="display:flex;gap:8px;align-items:center;margin:4px 0"><span style="flex:none;width:7px;height:7px;border-radius:50%;background:#1691cf"></span><span>' + esc(s) + "</span></div>").join("");
    const row = (l, v) => '<div style="display:flex;justify-content:space-between;gap:12px;padding:9px 0;border-bottom:1px solid #dbe4ea"><span style="color:#4f6b80;font-size:15px">' + l + '</span><span style="font-weight:600;font-size:17px;text-align:left">' + esc(v || "—") + "</span></div>";
    return '<div style="width:794px;height:1123px;box-sizing:border-box;background:#fff;padding:40px 48px;display:flex;flex-direction:column;gap:16px;font-family:\'IBM Plex Sans Arabic\',Tahoma,sans-serif;color:#12324a;direction:rtl">' +
      '<div style="display:flex;justify-content:center;border-bottom:3px solid #0f3a57;padding-bottom:14px"><img src="../assets/logo-full.png" alt="" style="width:400px;height:auto"></div>' +
      '<div style="background:#0f3a57;color:#fff;text-align:center;border-radius:10px;padding:10px;font-weight:700;font-size:20px">بطاقة موعد | Appointment Card</div>' +
      '<div style="display:flex;gap:20px;align-items:stretch">' +
      '<div style="width:160px;flex:none;border-radius:16px;overflow:hidden;border:1px solid #dbe4ea;text-align:center;display:flex;flex-direction:column"><div style="background:#0f3a57;color:#fff;font-size:15px;padding:6px">' + (iso ? MON[+iso.slice(5, 7) - 1] + " " + iso.slice(0, 4) : "") + '</div><div style="font-size:72px;font-weight:700;color:#0f3a57;line-height:1.15;flex:1;display:flex;align-items:center;justify-content:center">' + iso.slice(8, 10) + '</div><div style="font-size:17px;font-weight:600;padding-bottom:8px">' + esc(k.day || (iso ? DAYN[wd(iso)] : "")) + "</div></div>" +
      '<div style="width:190px;flex:none;background:#e8f3fa;border-radius:16px;padding:14px;display:flex;flex-direction:column;justify-content:center;gap:6px"><div style="font-size:14px;color:#4f6b80">وقت الحضور</div><div style="font-weight:700;font-size:34px;color:#0f3a57;white-space:nowrap">' + esc(k.time) + '</div><div style="font-size:14px;color:#4f6b80">العيادة رقم</div><div style="font-weight:700;font-size:34px;color:#0f3a57">' + esc(room || "—") + "</div></div>" +
      '<div style="flex:1;min-width:0">' + row("الاسم", k.name) + row("رقم الهوية / الملف", k.pid) + row("العيادة", k.clinic) + row("الطبيب", k.doctor) + row("التاريخ", (k.day || "") + " " + dmy(iso)) + "</div></div>" +
      '<div style="display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px">' +
      '<div style="background:#e8f3fa;border-radius:16px;padding:16px 18px"><div style="font-weight:700;font-size:18px;color:#0f3a57">يوم الموعد</div><div style="margin-top:6px;font-size:16px;line-height:1.5">' + steps + "</div></div>" +
      '<div style="border:1px solid #dbe4ea;border-radius:16px;padding:16px 18px;display:flex;gap:14px;align-items:center"><img src="../assets/eservices-qr.png" alt="" style="width:130px;height:130px;flex:none"><div><div style="font-weight:700;font-size:18px;color:#0f3a57">خدماتنا الإلكترونية</div><div style="font-size:13px;color:#4f6b80">امسح الرمز للوصول إليها</div><div style="margin-top:6px;font-size:14.5px;line-height:1.4">' + serv + "</div></div></div></div>" +
      '<div style="margin-top:auto;text-align:center;border-top:1px solid #dbe4ea;padding-top:16px"><div style="font-weight:700;font-size:21px;color:#0f3a57">نتمنى لكم دوام الصحة والعافية</div><div style="font-size:17px;color:#4f6b80;margin-top:4px">العيادات الخارجية</div></div></div>';
  }
  async function cardFile(k) {
    const st = $("stage");
    st.innerHTML = cardHtml(k);
    const el = st.firstChild;
    try { await document.fonts.ready; } catch {}
    await Promise.all([...el.querySelectorAll("img")].map((im) => (im.complete ? 0 : new Promise((r) => { im.onload = im.onerror = r; }))));
    const cv = await window.html2canvas(el, { scale: 1.5, backgroundColor: "#ffffff", logging: false, width: 794, height: 1123, windowWidth: 1000 });
    st.innerHTML = "";
    const blob = await new Promise((r) => cv.toBlob(r, "image/jpeg", 0.9));
    return new File([blob], "بطاقة-موعد-" + k.ref + ".jpg", { type: "image/jpeg" });
  }
  async function toPng(file) {
    const bmp = await createImageBitmap(file);
    const c = document.createElement("canvas"); c.width = bmp.width; c.height = bmp.height;
    c.getContext("2d").drawImage(bmp, 0, 0);
    return new Promise((r) => c.toBlob(r, "image/png"));
  }
  const download = (f) => { const a = document.createElement("a"); a.href = URL.createObjectURL(f); a.download = f.name; document.body.append(a); a.click(); setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 1500); };
  const waLink = (phone, text) => "https://wa.me/966" + String(phone).replace(/\D/g, "").replace(/^0/, "") + "?text=" + encodeURIComponent(text);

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
      const pre = node("pre", m.text); el.append(pre);
      const act = node("div", null, "act");
      const bSend = node("button", "إرسال بالواتساب"); bSend.type = "button";
      const bDl = node("button", "تنزيل البطاقة", "alt"); bDl.type = "button";
      const bDone = node("button", sent ? "تم الإرسال" : "تم الإرسال ✓", "alt"); bDone.type = "button"; bDone.disabled = sent;
      act.append(bSend, bDl, bDone); el.append(act);
      let file = null;
      const getFile = async (btn) => { if (file) return file; const t = btn.textContent; btn.disabled = true; btn.textContent = "جاري تجهيز البطاقة…"; try { file = await cardFile(k); } finally { btn.disabled = false; btn.textContent = t; } return file; };
      bDl.onclick = async () => { try { download(await getFile(bDl)); } catch (e) { msg("تعذر تجهيز البطاقة: " + e.message); } };
      bSend.onclick = async () => {
        /* الكمبيوتر: رابط واتساب ما يرفق صور. الضغطة الأولى تنسخ البطاقة، والثانية تفتح المحادثة والموظف يلصق Ctrl+V */
        if (!/Android|iPhone|iPad|iPod/i.test(navigator.userAgent)) {
          if (bSend.dataset.copied) {
            window.open(waLink(m.phone, m.text), "_blank", "noopener");
            msg("في محادثة المراجع اضغط Ctrl+V لتلصق البطاقة، ثم أرسل، وبعدها «تم الإرسال».");
            return;
          }
          try {
            const f = await getFile(bSend);
            const png = await toPng(f);
            await navigator.clipboard.write([new ClipboardItem({ "image/png": png })]);
            bSend.dataset.copied = "1";
            bSend.textContent = "فتح المحادثة (ثم الصق Ctrl+V)";
            msg("نُسخت البطاقة. اضغط «فتح المحادثة» والصقها بـ Ctrl+V.");
          } catch (e) {
            window.open(waLink(m.phone, m.text), "_blank", "noopener");
            try { download(await getFile(bSend)); } catch {}
            msg("ما قدرت أنسخ البطاقة، فنزلت كملف. أرفقها في المحادثة ثم اضغط «تم الإرسال».");
          }
          return;
        }
        try {
          const f = await getFile(bSend);
          if (navigator.canShare && navigator.canShare({ files: [f] })) {
            try { await navigator.share({ files: [f], text: m.text }); } catch (e) { if (e.name !== "AbortError") throw e; }
          } else {
            download(f);
            window.open(waLink(m.phone, m.text), "_blank", "noopener");
            msg("نزلت البطاقة وانفتحت محادثة المراجع. أرفق الصورة في المحادثة ثم اضغط «تم الإرسال».");
          }
        } catch (e) { msg("تعذر الإرسال: " + e.message); }
      };
      bDone.onclick = async () => {
        bDone.disabled = true;
        try { await call({ action: "pbSent", ref: m.ref }); await loadMsgs(); } catch (e) { msg(e.message); bDone.disabled = false; }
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
