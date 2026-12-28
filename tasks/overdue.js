/* مواعيد تحتاج حجز — قسم في صفحة المهام — 3 ديسمبر 2026
   الحالات في شيت «مواعيد تحتاج حجز» عبر دالة overdue. الاستيراد للمدير (تستخدمه المهمة المسائية):
   #overdue-file · #overdue-import · #overdue-msg · body.dataset.overdueImport */
window.OPDOverdue = (() => {
  const { api, $, node, msg } = OPDKit;
  const PRI = { "عاجل": "u", "قريب": "n", "متاح": "a" };
  let me = null, rows = [];

  async function call(body) {
    const { data: res, error } = await api.functions.invoke("overdue", { body });
    if (error) {
      let m = error.message;
      try { const j = await error.context.json(); m = j.error || m; } catch {}
      throw new Error(m === "not_authorized" ? "لا توجد صلاحية" : m);
    }
    if (!res || !res.ok) throw new Error((res && res.error) || "تعذر الاتصال");
    return res.data;
  }

  async function load() {
    const box = $("ovdList");
    box.replaceChildren(node("p", "جاري التحميل…", "muted"));
    try { rows = (await call({ action: "ovdList" })).rows || []; draw(); }
    catch (e) { box.replaceChildren(node("p", e.message, "muted")); }
  }

  function kv(lab, val, cls) { const d = node("div", null, cls || ""); d.append(node("span", lab), node("b", val || "—")); return d; }

  function draw() {
    const box = $("ovdList"), f = $("ovdFilter").value, q = $("ovdQ").value.trim();
    const open = rows.filter((r) => r.status === "مفتوح" || r.status === "تعذر");
    $("ovdCounts").textContent = "المفتوح " + open.length + " · عاجل " + open.filter((r) => r.priority === "عاجل").length + " · تعذر " + open.filter((r) => r.status === "تعذر").length;
    let list = f === "open" ? open : f === "closed" ? rows.filter((r) => open.indexOf(r) === -1) : rows;
    if (q) list = list.filter((r) => [r.name, r.reg, r.pid, r.phone, r.clinic, r.mid].join(" ").includes(q));
    box.replaceChildren();
    if (!list.length) return box.append(node("p", f === "open" ? "لا توجد مواعيد تحتاج إلى حجز الآن." : "لا توجد حالات.", "muted"));
    for (const r of list) box.append(card(r));
  }

  function card(r) {
    const isOpen = r.status === "مفتوح" || r.status === "تعذر";
    const el = node("article", null, "ovd " + (isOpen ? "p-" + (PRI[r.priority] || "a") : "closed"));
    const top = node("div", null, "ovd-top");
    top.append(node("strong", r.clinic || "—"), node("span", isOpen ? r.priority || "—" : r.status, "ovd-pri"));
    if (r.status === "تعذر") top.append(node("span", "تعذر", "ovd-fail"));
    el.append(top);
    const g = node("div", null, "ovd-g");
    const tel = node("div"); tel.append(node("span", "الجوال"));
    if (r.phone) { const a = node("a", r.phone); a.href = "tel:" + r.phone.replace(/[^0-9+]/g, ""); a.dir = "ltr"; tel.append(a); } else tel.append(node("b", "—"));
    g.append(kv("الاسم", r.name), kv("السجل المدني", r.reg || r.pid), tel, kv("يوم الحجز", r.book), kv("الموعد الحالي", r.appt),
      kv("آخر تاريخ مفروض", r.due), kv("الباقي (يوم)", r.remaining), kv("رقم الموعد", r.mid));
    el.append(g);
    if (r.status === "تعذر" && r.reason) el.append(node("p", "سبب التعذر: " + r.reason + (r.employee ? " — " + r.employee : ""), "ovd-note"));
    if (!isOpen) { el.append(node("p", r.status + (r.new_appt ? " · الموعد الجديد " + r.new_appt : "") + (r.employee ? " · " + r.employee : "") + (r.closed ? " · " + r.closed : ""), "ovd-note")); return el; }

    const acts = node("div", null, "ovd-acts");
    const done = node("button", "تم تقديم الموعد"); done.type = "button";
    const fail = node("button", "تعذر", "alt"); fail.type = "button";
    acts.append(done, fail); el.append(acts);
    const form = node("div", null, "ovd-form hidden"); el.append(form);

    done.onclick = () => {
      form.replaceChildren(); form.classList.remove("hidden");
      const l = node("label", "تاريخ الموعد الجديد"); const d = node("input"); d.type = "date"; l.append(d);
      const warn = node("p", "", "ovd-warn hidden");
      const save = node("button", "حفظ"); save.type = "button";
      const cancel = node("button", "إلغاء", "alt"); cancel.type = "button";
      const row = node("div", null, "ovd-acts"); row.append(save, cancel);
      form.append(l, warn, row);
      let confirmed = false;
      d.onchange = () => { confirmed = false; const late = /^\d{4}-\d{2}-\d{2}$/.test(r.due) && d.value > r.due; warn.textContent = late ? "التاريخ بعد آخر تاريخ مفروض (" + r.due + "). اضغط «حفظ» مرة أخرى للتأكيد." : ""; warn.classList.toggle("hidden", !late); };
      cancel.onclick = () => form.classList.add("hidden");
      save.onclick = async () => {
        if (!d.value) return msg("اختر تاريخ الموعد الجديد.");
        if (/^\d{4}-\d{2}-\d{2}$/.test(r.due) && d.value > r.due && !confirmed) { confirmed = true; warn.classList.remove("hidden"); return; }
        save.disabled = true;
        try { await call({ action: "ovdDone", mid: r.mid, new_appt: d.value }); msg("تم. أُضيفت رسالة للمريض في سجل رسائل العمليات."); await load(); }
        catch (e) { msg(e.message); save.disabled = false; }
      };
    };
    fail.onclick = () => {
      form.replaceChildren(); form.classList.remove("hidden");
      const l = node("label", "سبب التعذر"); const t = node("input"); t.maxLength = 300; t.placeholder = "مثل: لا يوجد موعد أقرب، المريض لا يرد"; l.append(t);
      const save = node("button", "حفظ"); save.type = "button";
      const cancel = node("button", "إلغاء", "alt"); cancel.type = "button";
      const row = node("div", null, "ovd-acts"); row.append(save, cancel);
      form.append(l, row);
      cancel.onclick = () => form.classList.add("hidden");
      save.onclick = async () => {
        if (t.value.trim().length < 3) return msg("اكتب سبب التعذر.");
        save.disabled = true;
        try { await call({ action: "ovdFail", mid: r.mid, reason: t.value.trim() }); await load(); }
        catch (e) { msg(e.message); save.disabled = false; }
      };
    };
    return el;
  }

  function importer() {
    const out = $("overdue-msg");
    $("overdue-import").onclick = async () => {
      const f = $("overdue-file").files[0];
      if (!f) { out.textContent = "اختر ملف الاستيراد."; return; }
      let file;
      try { file = JSON.parse(await f.text()); } catch { out.textContent = "الملف ليس بصيغة JSON صحيحة."; return; }
      if (!file || !Array.isArray(file.open) || !Array.isArray(file.closed)) { out.textContent = "صيغة الملف غير صحيحة (open و closed)."; return; }
      $("overdue-import").disabled = true; out.textContent = "جاري الاستيراد…";
      try {
        const r = await call({ action: "ovdImport", file });
        out.textContent = "تمت إضافة " + r.added + "، تحديث " + r.updated + "، إقفال " + r.closed;
        document.body.dataset.overdueImport = r.at;
        $("overdue-file").value = "";
        await load();
      } catch (e) { out.textContent = "تعذر الاستيراد: " + e.message; }
      finally { $("overdue-import").disabled = false; }
    };
  }

  async function init() {
    // فحص الصلاحية قبل طلب الدالة حتى لا يُرسل طلب مرفوض لكل من يفتح صفحة المهام (فحص الجودة 29-12-2026)
    try {
      const chk = await Promise.all([api.rpc("opd_kpi_is_admin"), api.rpc("opd_has_perm", { p: "overdue_book" }), api.rpc("opd_has_perm", { p: "overdue_supervise" })]);
      if (!chk.some((r) => r.data === true)) return;
    } catch { return; }
    try { me = await call({ action: "ovdMe" }); } catch { return; }
    $("ovdCard").classList.remove("hidden");
    if (me.admin) { $("ovdImportBox").classList.remove("hidden"); importer(); document.body.dataset.overdueReady = "1"; }
    $("ovdFilter").onchange = draw; $("ovdQ").oninput = draw; $("ovdReload").onclick = load;
    await load();
  }
  return { init };
})();
