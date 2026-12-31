/* [2027-01-01] الشريط المتحرك أعلى الصفحات (الشكل 7 المعتمد، تجربة على حساب المدير).
   المصدر: opd_my_ticker() (مهامي الجديدة والمتأخرة، والتعاميم الموجهة لي) + «آخر التحديثات» في الدليل (آخر 7 أيام).
   القاعدة ترجع null لغير المشمول بالتجربة (opd_ping_settings.ticker_all)، فلا يظهر شيء.
   يُحمَّل من assets/auth-otp.js، ويتحدث مع حدث opd:tasks (وصول المهام لحظياً) وكل دقيقتين وعند الرجوع للصفحة. */
(function () {
  if (window.OPDTicker) return;
  const BASE = "/outpatient-clinics-portal/";
  const GKEY = "opd_ticker_guide_v2";
  let client = null, bar = null, panel = null, busy = false, lastSig = "";
  const css = `
#opd-ticker{direction:rtl;display:flex;align-items:center;gap:8px;padding:3px 10px;background:#f3f8fc;border-bottom:1px solid #d6e4f0;font:14px/1.6 Tajawal,system-ui,sans-serif;color:#0f3a57;position:relative}
#opd-ticker .tk-bell{position:relative;display:inline-flex;align-items:center;justify-content:center;min-width:32px;height:32px;border:0;background:transparent;color:#185fa5;cursor:pointer;border-radius:8px}
#opd-ticker .tk-bell svg{width:20px;height:20px}
#opd-ticker .tk-n{position:absolute;top:0;left:0;min-width:18px;height:18px;padding:0 5px;border-radius:9px;background:#c0392b;color:#fff;font-size:12px;line-height:18px;font-weight:700}
#opd-ticker .tk-vp{flex:1;min-width:0;overflow:hidden;direction:ltr;white-space:nowrap;mask-image:linear-gradient(90deg,transparent,#000 24px,#000 calc(100% - 24px),transparent)}
#opd-ticker .tk-tr{display:inline-flex;gap:32px;padding-inline:16px;animation:opdtk var(--tk-dur,30s) linear infinite}
#opd-ticker .tk-vp:hover .tk-tr,#opd-ticker .tk-vp:focus-within .tk-tr{animation-play-state:paused}
#opd-ticker .tk-tr a{direction:rtl;color:#0f3a57;text-decoration:none}
#opd-ticker .tk-tr a:hover,#opd-ticker .tk-tr a:focus{text-decoration:underline}
#opd-ticker .tk-tag{display:inline-block;border-radius:6px;padding:0 6px;margin-inline-end:6px;font-size:12px}
#opd-ticker .tk-all{min-height:32px;padding:0 12px;border:1px solid #9cc1e3;border-radius:8px;background:#fff;color:#185fa5;font:inherit;font-size:13px;cursor:pointer;white-space:nowrap}
#opd-ticker-panel{direction:rtl;background:#fff;border-bottom:1px solid #d6e4f0;padding:8px 12px 10px;font:14px/1.7 Tajawal,system-ui,sans-serif;color:#0f3a57}
#opd-ticker-panel ul{list-style:none;margin:0;padding:0}
#opd-ticker-panel li{padding:6px 0;border-bottom:1px solid #eef3f8;overflow-wrap:anywhere}
#opd-ticker-panel li:last-child{border-bottom:0}
#opd-ticker-panel a{color:#0f3a57}
@keyframes opdtk{from{transform:translateX(-50%)}to{transform:translateX(0)}}
@media (prefers-reduced-motion:reduce){#opd-ticker .tk-tr{animation:none}#opd-ticker .tk-vp{overflow-x:auto}}
@media print{#opd-ticker,#opd-ticker-panel{display:none!important}}`;
  const TAG = {
    task: ["مهمة", "#e8f1fb", "#0c447c"],
    late: ["متأخرة", "#fcebeb", "#791f1f"],
    circ: ["تعميم", "#eeedfe", "#3c3489"],
    upd: ["تحديث", "#e1f5ee", "#085041"],
    work: ["شغلك", "#faeeda", "#633806"],
    team: ["فريقك", "#faeeda", "#633806"],
    admin: ["المدير", "#fcebeb", "#791f1f"],
  };
  const reduce = () => document.documentElement.hasAttribute("data-reduce-motion") || (window.matchMedia && matchMedia("(prefers-reduced-motion: reduce)").matches);
  function node(tag, text, cls) { const e = document.createElement(tag); if (text != null) e.textContent = text; if (cls) e.className = cls; return e; }

  async function guideUpdates(isAdmin, roles) {
    let g = null;
    try { g = JSON.parse(sessionStorage.getItem(GKEY) || "null"); } catch (e) {}
    if (!g || Date.now() - g.at > 30 * 60 * 1000) {
      try {
        const html = await (await fetch(BASE + "guide/index.html", { cache: "no-cache" })).text();
        const ups = [], titles = {}, who = {};
        const ui = html.indexOf("const UPDATES = ["), ue = html.indexOf("\n        ];", ui);
        const block = ui > 0 && ue > ui ? html.slice(ui, ue) : "";
        const re = /\["(\d{4}-\d{2}-\d{2})", "([A-Za-z0-9_]+)", "((?:[^"\\]|\\.)*)"\]/g;
        let m; while ((m = re.exec(block)) && ups.length < 40) ups.push([m[1], m[2], m[3].replace(/\\"/g, '"')]);
        const rt = /id: "([A-Za-z0-9_]+)",\s*title: "((?:[^"\\]|\\.)*)",\s*who: (ALL|\[[^\]]*\])/g;
        while ((m = rt.exec(html))) { titles[m[1]] = m[2]; who[m[1]] = m[3] === "ALL" ? "ALL" : (m[3].match(/"([a-z_]+)"/g) || []).map((x) => x.replace(/"/g, "")); }
        g = { at: Date.now(), ups, titles, who };
        try { sessionStorage.setItem(GKEY, JSON.stringify(g)); } catch (e) {}
      } catch (e) { return []; }
    }
    const since = new Date(Date.now() - 7 * 864e5).toISOString().slice(0, 10);
    /* كل فئة ترى تحديثات خدماتها فقط (أدوار الدليل)، ولا تظهر تحديثات أقسام المدير لغيره */
    const mine = (id) => { const w = g.who[id]; if (isAdmin) return true; if (!w) return false; if (w === "ALL") return true; return w.some((r) => r !== "admin" && (roles || []).includes(r)); };
    return g.ups.filter((u) => u[0] >= since && mine(u[1]) && (isAdmin || !/(^|[\s«(])للمدير([\s:،)»]|$)/.test(u[2]))).slice(0, 6).map((u) => {
      const t = g.titles[u[1]] || "المنصة", txt = u[2].length > 90 ? u[2].slice(0, 88) + "…" : u[2];
      return { kind: "upd", text: t + ": " + txt, full: t + ": " + u[2], href: BASE + "guide/#" + u[1] };
    });
  }

  function build(items, count) {
    if (!bar) {
      if (!document.getElementById("opd-ticker-css")) { const s = node("style", css); s.id = "opd-ticker-css"; document.head.appendChild(s); }
      bar = node("div"); bar.id = "opd-ticker"; bar.setAttribute("role", "region"); bar.setAttribute("aria-label", "تنبيهات وتحديثات المنصة");
      const head = document.querySelector("header.site-header");
      if (head && head.parentNode) head.insertAdjacentElement("afterend", bar); else document.body.prepend(bar);
    }
    bar.replaceChildren();
    const bell = node("button", null, "tk-bell"); bell.type = "button";
    bell.setAttribute("aria-label", count ? "عندك " + count + " تنبيهات تحتاج إجراء" : "التنبيهات");
    bell.innerHTML = '<svg viewBox="0 0 24 24" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" aria-hidden="true"><path d="M10 5a2 2 0 1 1 4 0a7 7 0 0 1 4 6v3a4 4 0 0 0 2 3h-16a4 4 0 0 0 2 -3v-3a7 7 0 0 1 4 -6"/><path d="M9 17v1a3 3 0 0 0 6 0v-1"/></svg>';
    if (count) bell.append(node("span", count > 99 ? "99+" : String(count), "tk-n"));
    bell.onclick = togglePanel;
    const vp = node("div", null, "tk-vp"), tr = node("div", null, "tk-tr");
    const one = (it, hidden) => {
      const a = node("a"); a.href = it.href; if (it.full && it.full !== it.text) a.title = it.full;
      const tg = TAG[it.kind]; const sp = node("span", tg[0], "tk-tag"); sp.style.background = tg[1]; sp.style.color = tg[2];
      a.append(sp, document.createTextNode(it.text));
      if (hidden) { a.setAttribute("aria-hidden", "true"); a.tabIndex = -1; }
      return a;
    };
    items.forEach((it) => tr.append(one(it)));
    if (!reduce()) items.forEach((it) => tr.append(one(it, true)));
    tr.style.setProperty("--tk-dur", Math.max(20, items.length * 9) + "s");
    vp.append(tr);
    const all = node("button", "الكل", "tk-all"); all.type = "button"; all.setAttribute("aria-expanded", "false"); all.onclick = togglePanel;
    bar.append(bell, vp, all);
    bar._items = items;
    if (panel) drawPanel();
  }
  function drawPanel() {
    const ul = node("ul");
    for (const it of bar._items || []) {
      const li = node("li"); const tg = TAG[it.kind];
      const sp = node("span", tg[0]); sp.style.cssText = "display:inline-block;border-radius:6px;padding:0 6px;margin-inline-end:6px;font-size:12px;background:" + tg[1] + ";color:" + tg[2];
      const a = node("a", it.full || it.text); a.href = it.href; li.append(sp, a); ul.append(li);
    }
    panel.replaceChildren(ul);
  }
  function togglePanel() {
    const btn = bar && bar.querySelector(".tk-all");
    if (panel) { panel.remove(); panel = null; if (btn) btn.setAttribute("aria-expanded", "false"); return; }
    panel = node("div"); panel.id = "opd-ticker-panel"; drawPanel();
    bar.insertAdjacentElement("afterend", panel); if (btn) btn.setAttribute("aria-expanded", "true");
  }
  function clear() { if (panel) { panel.remove(); panel = null; } if (bar) { bar.remove(); bar = null; } lastSig = ""; }

  async function refresh() {
    if (!client || busy) return;
    busy = true;
    try {
      let r; try { r = await client.rpc("opd_my_ticker"); } catch (e) { return; }
      const d = r && r.data;
      if (!d || typeof d !== "object") return clear();
      const items = [];
      const lateN = Number(d.late_n) || 0;
      if (lateN) items.push({ kind: "late", text: lateN === 1 && d.late_top[0] ? "متأخرة: " + d.late_top[0].title : "عندك " + lateN + (lateN <= 10 ? " مهام متأخرة" : " مهمة متأخرة"), href: BASE + "tasks/" + (lateN === 1 && d.late_top[0] ? "#" + d.late_top[0].id : "") });
      let workN = 0;
      for (const x of d.work || []) { workN += Number(x.n) || 0; items.push({ kind: TAG[x.k] ? x.k : "work", text: x.t, href: BASE + x.h }); }
      for (const t of d.new_tasks || []) items.push({ kind: "task", text: "جديدة: " + t.title, href: BASE + "tasks/#" + t.id });
      let unread = 0;
      for (const c of d.circulars || []) { if (c.unread) unread++; items.push({ kind: "circ", text: (c.unread ? "بانتظار اطلاعك: " : "") + c.title, href: BASE + "circulars/" }); }
      /* [2027-01-01] قرار خالد: التحديثات والتنبيهات النصية لا تصل للموظفين إلا بعد اعتماده، فتحديثات الدليل للمدير فقط حالياً */
      if (d.admin) items.push(...(await guideUpdates(true, d.roles || [])));
      const count = lateN + (d.new_tasks || []).length + unread + workN;
      if (!items.length) items.push({ kind: "upd", text: "لا توجد تنبيهات جديدة. يومك سعيد.", href: BASE + "guide/#updates" });
      const sig = JSON.stringify([items, count]);
      if (sig !== lastSig || !bar || !bar.isConnected) { lastSig = sig; build(items, count); }
    } finally { busy = false; }
  }

  window.OPDTicker = {
    start(c) {
      if (client) return; client = c;
      const go = () => { if (document.querySelector("header.site-header") || document.body) refresh(); };
      if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", go, { once: true }); else go();
      window.addEventListener("opd:tasks", () => setTimeout(refresh, 300));
      setInterval(() => { if (!document.hidden) refresh(); }, 120000);
      document.addEventListener("visibilitychange", () => { if (!document.hidden) refresh(); });
    },
    refresh, clear,
  };
})();
