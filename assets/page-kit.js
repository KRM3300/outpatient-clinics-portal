/* أدوات مشتركة للصفحات الجديدة (صفحتي، المهام، قوائم التحقق، التقويم) — 1 ديسمبر 2026
   تتطلب: مكتبة Supabase ثم auth-otp.js. الصفحة فيها #message و#login و#noaccess و#app. */
(function () {
  const $ = (id) => document.getElementById(id);
  const api = window.supabase.createClient("https://omugonzzrulsdpnycact.supabase.co", "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs");
  const node = (t, text, cls) => { const e = document.createElement(t); if (text !== undefined && text !== null) e.textContent = text; if (cls) e.className = cls; return e; };
  const msg = (t) => { const m = $("message"); if (m) m.textContent = t || ""; };
  const hide = (id, show) => { const e = $(id); if (e) e.classList.toggle("hidden", !show); };
  const today = () => new Date().toLocaleDateString("en-CA", { timeZone: "Asia/Riyadh" });
  const addDays = (s, n) => { const d = new Date(s + "T12:00:00"); d.setDate(d.getDate() + n); return d.toLocaleDateString("en-CA"); };
  const fmtDate = (s) => (s ? s.slice(8, 10) + "/" + s.slice(5, 7) + "/" + s.slice(0, 4) : "");
  const fmt = (iso) => iso ? new Date(iso).toLocaleString("en-GB", { timeZone: "Asia/Riyadh", year: "numeric", month: "2-digit", day: "2-digit", hour: "2-digit", minute: "2-digit", hour12: false }) : "";
  const DAYS = ["الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"];

  function loginUI() {
    const box = $("login");
    if (!box || box.dataset.ready) return;
    box.dataset.ready = "1";
    box.innerHTML = '<h2>تسجيل الدخول</h2><label for="kit-email">البريد الإلكتروني</label><input id="kit-email" type="email" autocomplete="email" dir="ltr" /><button id="kit-send" type="button">إرسال رمز الدخول</button><div id="kit-verify" class="hidden"><label for="kit-code" style="margin-top:16px">رمز التحقق</label><input id="kit-code" inputmode="numeric" autocomplete="one-time-code" maxlength="8" dir="ltr" /><button id="kit-ok" type="button">تحقق</button><p class="muted" style="margin:8px 0 0">لم يصلك الرمز؟ تحقق من مجلد البريد غير المرغوب. وإذا طلبت الرمز أكثر من مرة فاكتب آخر رمز وصلك.</p></div>';
    $("kit-send").onclick = async () => {
      const email = $("kit-email").value.trim();
      if (!email) return;
      const { error } = await api.auth.signInWithOtp({ email, options: { emailRedirectTo: location.origin + location.pathname } });
      if (error) return msg(error.message);
      hide("kit-verify", true); $("kit-code").focus(); msg("تم إرسال رمز التحقق إلى بريدك الإلكتروني.");
    };
    $("kit-ok").onclick = async () => {
      const { error } = await api.auth.verifyOtp({ email: $("kit-email").value.trim(), token: $("kit-code").value.trim(), type: "email" });
      if (error) return msg(error.message);
      msg(""); location.reload();
    };
  }

  /* start({perm, onReady}) — perm اختياري: صلاحية مطلوبة؛ بدونها يكفي حساب معتمد */
  async function start(opt) {
    const { data: { user } } = await api.auth.getUser();
    hide("login", !user);
    if (!user) { loginUI(); return; }
    const ok = opt.perm ? await api.rpc("opd_has_perm", { p: opt.perm }) : await api.rpc("opd_is_approved");
    if (ok.data !== true) { hide("noaccess", true); return; }
    hide("app", true);
    const who = $("identity"); if (who) who.textContent = user.email;
    const out = $("logout"); if (out) out.onclick = async () => { await api.auth.signOut({ scope: "local" }); location.reload(); };
    api.auth.onAuthStateChange((ev) => { if (ev === "SIGNED_OUT") location.reload(); });
    await opt.onReady(user);
  }

  function table(head, rows, cellFn) {
    const w = node("div", null, "tw"), t = node("table", null, "t"), tr = node("tr");
    head.forEach((h) => tr.append(node("th", h)));
    const thead = node("thead"); thead.append(tr);
    const tb = node("tbody");
    rows.forEach((r) => { const row = node("tr"); r.forEach((c, j) => { const td = node("td"); if (c instanceof Node) td.append(c); else td.textContent = c == null ? "" : c; if (cellFn) cellFn(td, r, j); row.append(td); }); tb.append(row); });
    t.append(thead, tb); w.append(t); return w;
  }

  let names = null;
  async function memberNames() {
    if (names) return names;
    const { data } = await api.rpc("opd_member_names");
    names = data || [];
    return names;
  }

  window.OPDKit = { api, $, node, msg, hide, today, addDays, fmtDate, fmt, DAYS, start, table, memberNames };
})();
