/* دخول المنصة برمز البريد: تنظيف الرمز والبريد ورسائل خطأ واضحة بالعربي (2026-11-18)
   - يحوّل الأرقام العربية (٠-٩) ويحذف المسافات من الرمز.
   - يترجم: «طلب رمز قبل انتهاء الدقيقة» و«رمز قديم أو غير صحيح».
   يُحمَّل بعد مكتبة Supabase، ويغلّف createClient تلقائياً لكل الصفحات.
   (2026-12-01) إضافات:
   - التحقق الثنائي: من فعّله يُطلب منه رقم التطبيق بعد رمز البريد، في أي صفحة.
   - خروج تلقائي بعد 30 دقيقة بدون استخدام (لأجهزة الاستقبال المشتركة)، مع تنبيه قبله بدقيقتين. */
(function () {
  if (!window.supabase || window.supabase.__opdOtp) return;
  const AR = "٠١٢٣٤٥٦٧٨٩", FA = "۰۱۲۳۴۵۶۷۸۹";
  const digits = (s) => String(s || "").replace(/[٠-٩]/g, (d) => AR.indexOf(d)).replace(/[۰-۹]/g, (d) => FA.indexOf(d)).replace(/\D/g, "");
  const email = (s) => String(s || "").trim().toLowerCase();
  const english = () => document.documentElement.lang === "en";
  const T = (ar, en) => (english() ? en : ar);
  const TOKEN_KEY = "sb-omugonzzrulsdpnycact-auth-token";
  const clients = [];

  function localizeError(e) {
    if (!e) return e;
    const m = String(e.message || "");
    const wait = m.match(/after (\d+) second/i);
    let t = m;
    if (wait || /rate limit|over_email_send_rate_limit|too many/i.test(m) || e.status === 429) {
      t = english()
        ? "A code was sent recently. Enter that code or wait " + (wait ? wait[1] + " seconds" : "a minute") + " before requesting another."
        : "أُرسل إليك رمز قبل قليل. اكتب الرمز الذي وصلك في خانة رمز التحقق" + (wait ? "، أو انتظر " + wait[1] + " ثانية إذا أردت رمزاً جديداً." : "، أو انتظر دقيقة إذا أردت رمزاً جديداً.");
    } else if (/expired|invalid/i.test(m) && /token|otp|code/i.test(m)) {
      t = T("الرمز غير صحيح أو قديم. اكتب آخر رمز وصلك فقط؛ فكل رمز جديد يلغي ما قبله.", "This code is invalid or has expired. Enter the latest code you received.");
    } else if (/email/i.test(m) && /invalid/i.test(m)) {
      t = T("البريد الإلكتروني غير صحيح.", "Enter a valid email address.");
    }
    try { e.message = t; return e; } catch (x) { const n = new Error(t); n.status = e.status; return n; }
  }

  /* ===== نافذة بسيطة ===== */
  function modal(title, build) {
    const back = document.createElement("div");
    back.setAttribute("role", "dialog");
    back.setAttribute("aria-modal", "true");
    back.style.cssText = "position:fixed;inset:0;background:rgba(15,58,87,.55);z-index:100000;display:flex;align-items:center;justify-content:center;padding:16px";
    const box = document.createElement("div");
    box.dir = english() ? "ltr" : "rtl";
    box.style.cssText = "background:#fff;color:#1f2a27;border-radius:12px;max-width:420px;width:100%;padding:20px;box-shadow:0 10px 30px rgba(0,0,0,.25);font:inherit;line-height:1.7";
    const h = document.createElement("h2");
    h.textContent = title;
    h.style.cssText = "margin:0 0 10px;font-size:18px";
    box.append(h);
    back.append(box);
    document.body.append(back);
    build(box, () => back.remove());
    return back;
  }
  function field(box, placeholder) {
    const i = document.createElement("input");
    i.inputMode = "numeric";
    i.autocomplete = "one-time-code";
    i.maxLength = 8;
    i.dir = "ltr";
    i.placeholder = placeholder;
    i.style.cssText = "width:100%;box-sizing:border-box;font-size:22px;letter-spacing:.3em;text-align:center;padding:10px;border:1px solid #9aa8b3;border-radius:8px;margin:8px 0";
    box.append(i);
    return i;
  }
  function btn(box, text, primary) {
    const b = document.createElement("button");
    b.type = "button";
    b.textContent = text;
    b.style.cssText = "min-height:42px;padding:8px 16px;border-radius:8px;margin:4px;font:inherit;cursor:pointer;" +
      (primary ? "background:#0f3a57;color:#fff;border:0" : "background:#fff;color:#0f3a57;border:1px solid #0f3a57");
    box.append(b);
    return b;
  }
  function note(box, text, color) {
    const p = document.createElement("p");
    p.textContent = text;
    p.style.cssText = "margin:6px 0;font-size:14px;color:" + (color || "#4a5a66");
    box.append(p);
    return p;
  }

  /* ===== التحقق الثنائي: طلب الرقم بعد الدخول ===== */
  let asking = false;
  async function checkMfa(client) {
    if (asking || !client || !client.auth || !client.auth.mfa) return;
    try {
      const { data } = await client.auth.mfa.getAuthenticatorAssuranceLevel();
      if (!data || data.currentLevel !== "aal1" || data.nextLevel !== "aal2") return;
      const f = await client.auth.mfa.listFactors();
      const factor = ((f.data && f.data.totp) || []).find((x) => x.status === "verified");
      if (!factor) return;
      asking = true;
      modal(T("التحقق الثنائي", "Two-step verification"), (box, close) => {
        note(box, T("اكتب الرقم المكوّن من 6 خانات من تطبيق التحقق في جوالك.", "Enter the 6-digit code from your authenticator app."));
        const i = field(box, "000000");
        const msg = note(box, "", "#b3261e");
        const ok = btn(box, T("تحقق", "Verify"), true);
        const out = btn(box, T("تسجيل الخروج", "Sign out"));
        const go = async () => {
          const code = digits(i.value);
          if (code.length !== 6) { msg.textContent = T("الرقم 6 خانات.", "The code has 6 digits."); return; }
          ok.disabled = true;
          const r = await client.auth.mfa.challengeAndVerify({ factorId: factor.id, code });
          ok.disabled = false;
          if (r.error) { msg.textContent = T("الرقم غير صحيح أو انتهى وقته، اكتب الرقم الحالي من التطبيق.", "Incorrect or expired code. Enter the current code."); i.select(); return; }
          close();
          asking = false;
          location.reload();
        };
        ok.onclick = go;
        i.onkeydown = (e) => { if (e.key === "Enter") go(); };
        out.onclick = async () => { await client.auth.signOut({ scope: "local" }); location.reload(); };
        setTimeout(() => i.focus(), 50);
      });
    } catch (e) { asking = false; }
  }

  /* لوحة التفعيل والإدارة (تُعرض في الصفحة الرئيسية لحساب المستخدم) */
  async function mfaPanel(client, root) {
    const tok = (root.__tok = (root.__tok || 0) + 1);
    const f = await client.auth.mfa.listFactors();
    if (root.__tok !== tok) return; // استدعاء أحدث بدأ بعد هذا
    root.replaceChildren();
    const factors = ((f.data && f.data.totp) || []).filter((x) => x.status === "verified");
    const h = document.createElement("h3");
    h.textContent = T("التحقق الثنائي", "Two-step verification");
    h.style.margin = "0 0 6px";
    root.append(h);
    if (factors.length) {
      note(root, T("مفعّل على " + factors.length + " جهاز. كل دخول جديد يطلب رقم التطبيق بعد رمز البريد.", "Enabled on " + factors.length + " device(s)."), "#1e6b3a");
      for (const x of factors) {
        const row = document.createElement("div");
        row.style.cssText = "display:flex;gap:8px;align-items:center;flex-wrap:wrap";
        const s = document.createElement("span");
        s.textContent = x.friendly_name || T("جهاز", "Device");
        row.append(s);
        root.append(row);
        const rm = btn(row, T("إزالة", "Remove"));
        rm.onclick = async () => {
          if (factors.length === 1 && !confirmBox()) return;
          const r = await client.auth.mfa.unenroll({ factorId: x.id });
          if (r.error) alertMsg(root, r.error.message); else mfaPanel(client, root);
        };
      }
    } else {
      note(root, T("غير مفعّل. ننصح بتفعيله لحساب المدير، وتسجيل جهازين حتى لو ضاع واحد.", "Not enabled. Recommended for administrators; register two devices."));
    }
    const add = btn(root, factors.length ? T("إضافة جهاز ثانٍ", "Add another device") : T("تفعيل التحقق الثنائي", "Enable"), true);
    add.onclick = async () => {
      const name = (factors.length ? T("جهاز ", "Device ") + (factors.length + 1) : T("الجوال", "Phone")) + " " + new Date().toISOString().slice(0, 10);
      // إزالة أي تسجيل سابق لم يكتمل
      for (const x of ((f.data && f.data.totp) || []).filter((y) => y.status !== "verified")) await client.auth.mfa.unenroll({ factorId: x.id });
      const r = await client.auth.mfa.enroll({ factorType: "totp", friendlyName: name });
      if (r.error) return alertMsg(root, r.error.message);
      modal(T("ربط تطبيق التحقق", "Link your authenticator app"), (box, close) => {
        note(box, T("1) افتح Google Authenticator أو Microsoft Authenticator وامسح الرمز.", "1) Scan this code with Google or Microsoft Authenticator."));
        const img = document.createElement("img");
        img.src = r.data.totp.qr_code;
        img.alt = "QR";
        img.style.cssText = "display:block;width:200px;height:200px;margin:6px auto;background:#fff";
        box.append(img);
        note(box, T("أو اكتب هذا المفتاح يدوياً:", "Or enter this key manually:"));
        const k = document.createElement("code");
        k.textContent = r.data.totp.secret;
        k.dir = "ltr";
        k.style.cssText = "display:block;word-break:break-all;background:#f3f6f8;padding:6px;border-radius:6px;font-size:13px";
        box.append(k);
        note(box, T("2) اكتب الرقم الذي يظهر في التطبيق:", "2) Enter the code shown in the app:"));
        const i = field(box, "000000");
        const msg = note(box, "", "#b3261e");
        const ok = btn(box, T("تأكيد التفعيل", "Confirm"), true);
        const cancel = btn(box, T("إلغاء", "Cancel"));
        ok.onclick = async () => {
          const code = digits(i.value);
          if (code.length !== 6) { msg.textContent = T("الرقم 6 خانات.", "The code has 6 digits."); return; }
          ok.disabled = true;
          const v = await client.auth.mfa.challengeAndVerify({ factorId: r.data.id, code });
          ok.disabled = false;
          if (v.error) { msg.textContent = T("الرقم غير صحيح، اكتب الرقم الحالي.", "Incorrect code."); return; }
          close();
          mfaPanel(client, root);
        };
        cancel.onclick = async () => { await client.auth.mfa.unenroll({ factorId: r.data.id }); close(); };
        setTimeout(() => i.focus(), 50);
      });
    };
  }
  function confirmBox() {
    return window.confirm(T("بإزالة آخر جهاز يتوقف التحقق الثنائي لحسابك. متأكد؟", "Removing the last device turns off two-step verification. Continue?"));
  }
  function alertMsg(root, t) { note(root, t, "#b3261e"); }

  /* ===== الخروج التلقائي بعد عدم الاستخدام (الكمبيوتر فقط) =====
     الجوال والآيباد والمنصة المثبتة كتطبيق تبقى داخلة لين يطلع المستخدم بنفسه. */
  const ON_PHONE = (() => {
    try {
      const ua = navigator.userAgent || "";
      if (/Android|iPhone|iPad|iPod|Mobile/i.test(ua)) return true;
      if (/Macintosh/.test(ua) && navigator.maxTouchPoints > 1) return true;
      if (window.matchMedia("(display-mode: standalone)").matches || navigator.standalone) return true;
      return window.matchMedia("(pointer: coarse)").matches && !window.matchMedia("(any-pointer: fine)").matches;
    } catch (e) { return false; }
  })();
  /* «جهازي الشخصي»: يختاره الموظف بعد الدخول (أو من «تحديث بياناتي») على متصفح جهازه الخاص، فلا يُسجَّل خروجه تلقائياً.
     يخص هذا المتصفح فقط؛ بقية الأجهزة تخرج بعد 30 دقيقة بدون استخدام. كل تفعيل أو إلغاء يُسجَّل في سجل التدقيق. */
  const TRUSTED = "opd_trusted_device", ASKED = "opd_trust_asked";
  /* «جهازي الشخصي» والجوال: الدخول يبقى 30 يوم بحد أقصى، ثم يُطلب الدخول من جديد (قرار 22 ديسمبر 2026) */
  const SINCE = "opd_trust_since", MAX_KEEP_MS = 30 * 24 * 60 * 60 * 1000;
  const isTrusted = () => { try { return localStorage.getItem(TRUSTED) === "1"; } catch (e) { return false; } };
  function setTrusted(on) {
    try {
      if (on) { localStorage.setItem(TRUSTED, "1"); localStorage.setItem(SINCE, String(Date.now())); }
      else { localStorage.removeItem(TRUSTED); localStorage.removeItem(SINCE); }
      localStorage.setItem(ASKED, "1");
      localStorage.setItem("opd_last_active", String(Date.now()));
    } catch (e) {}
    const c = clients[clients.length - 1];
    if (c && c.rpc) c.rpc("opd_device_trust_log", { p_on: !!on }).then(() => {}, () => {});
  }
  function trustPanel(root) {
    root.replaceChildren();
    if (ON_PHONE) return;
    const h = document.createElement("h3");
    h.textContent = T("هذا الجهاز", "This device");
    h.style.margin = "0 0 6px";
    root.append(h);
    const on = isTrusted();
    note(root, on
      ? T("جهازي الشخصي: لا يُسجَّل الخروج عند عدم الاستخدام، ويُطلب الدخول من جديد كل 30 يوماً.", "Personal device: no idle sign-out; sign in again every 30 days.")
      : T("يُسجَّل الخروج تلقائياً بعد 30 دقيقة بدون استخدام. إذا كان الجهاز لك وحدك في مكتبك فيمكنك جعله «جهازي الشخصي». لا تفعّله على أجهزة الاستقبال المشتركة.", "Signs out after 30 minutes of inactivity."), on ? "#1e6b3a" : "");
    const b = document.createElement("button");
    b.type = "button";
    if (!on) b.className = "alt";
    b.textContent = on ? T("إلغاء «جهازي الشخصي»", "Remove personal device") : T("هذا جهازي الشخصي", "This is my personal device");
    b.onclick = () => { setTrusted(!on); trustPanel(root); };
    root.append(b);
  }
  /* بعد الدخول من الكمبيوتر: يسأل مرة وحدة على هذا المتصفح. الافتراضي «جهاز مشترك». */
  function askTrust() {
    if (ON_PHONE || isTrusted()) return;
    try { if (localStorage.getItem(ASKED)) return; } catch (e) { return; }
    if (asking || document.querySelector('[role="dialog"][aria-modal="true"]')) { setTimeout(askTrust, 1500); return; }
    modal(T("هل هذا جهازك الشخصي؟", "Is this your personal device?"), (box, close) => {
      note(box, T("إذا كان الجهاز لك وحدك في مكتبك، فاختر «جهازي الشخصي» ولن يُسجَّل خروجك تلقائياً.", "If only you use this computer, choose personal device and you won't be signed out automatically."));
      note(box, T("أجهزة الاستقبال والأجهزة المشتركة: اختر «جهاز مشترك»، ويُسجَّل الخروج بعد 30 دقيقة بدون استخدام لحماية حسابك.", "Shared computers: choose shared; you'll be signed out after 30 minutes of inactivity."), "#7a4a00");
      btn(box, T("جهاز مشترك", "Shared device"), true).onclick = () => { try { localStorage.setItem(ASKED, "1"); } catch (e) {} close(); };
      btn(box, T("جهازي الشخصي", "My personal device"), false).onclick = () => { setTrusted(true); close(); };
      note(box, T("يمكنك تغيير هذا لاحقاً من «تحديث بياناتي».", "You can change this later."), "#6b7a85");
    });
  }
  const IDLE_MS = 30 * 60 * 1000, WARN_MS = 2 * 60 * 1000, LAST = "opd_last_active";
  const now = () => Date.now();
  const getLast = () => { try { return Number(localStorage.getItem(LAST)) || 0; } catch (e) { return 0; } };
  const setLast = () => { try { localStorage.setItem(LAST, String(now())); } catch (e) {} };
  const hasSession = () => { try { return !!localStorage.getItem(TOKEN_KEY); } catch (e) { return false; } };
  let lastWrite = 0, banner = null;
  function activity() {
    if (now() - lastWrite > 15000) { lastWrite = now(); setLast(); }
    if (banner) { banner.remove(); banner = null; }
  }
  if (!ON_PHONE) ["pointerdown", "keydown", "touchstart", "wheel", "mousemove"].forEach((ev) => window.addEventListener(ev, activity, { passive: true }));
  async function signOutAll() {
    for (const c of clients) { try { await c.auth.signOut({ scope: "local" }); } catch (e) {} }
    try { localStorage.removeItem(TOKEN_KEY); } catch (e) {}
    try { sessionStorage.setItem("opd_idle_out", "1"); } catch (e) {}
    location.reload();
  }
  function tick() {
    if (!hasSession()) return;
    let last = getLast();
    if (!last) { setLast(); return; }
    const idle = now() - last;
    if (idle >= IDLE_MS) { signOutAll(); return; }
    if (idle >= IDLE_MS - WARN_MS && !banner) {
      banner = document.createElement("div");
      banner.setAttribute("role", "alert");
      banner.textContent = T("سيتم تسجيل خروجك بعد دقيقتين لعدم الاستخدام. حرّك الفأرة أو المس الشاشة للبقاء.", "You will be signed out in 2 minutes due to inactivity. Move the mouse or tap to stay.");
      banner.style.cssText = "position:fixed;left:12px;right:12px;bottom:12px;z-index:100001;background:#fff4e5;color:#7a4a00;border:1px solid #e69138;border-radius:10px;padding:12px 14px;font-weight:600;text-align:center";
      document.body.append(banner);
    }
  }
  /* الجهاز الموثوق أو الجوال: أول مرة تُسجَّل بداية المدة، وبعد 30 يوم يُسجَّل الخروج */
  function keepLimit() {
    if (!hasSession() || !(ON_PHONE || isTrusted())) return false;
    let since = 0;
    try { since = Number(localStorage.getItem(SINCE)) || 0; } catch (e) {}
    if (!since) { try { localStorage.setItem(SINCE, String(now())); } catch (e) {} return false; }
    if (now() - since < MAX_KEEP_MS) return false;
    try { localStorage.removeItem(SINCE); localStorage.removeItem(TRUSTED); localStorage.removeItem(ASKED); sessionStorage.setItem("opd_keep_out", "1"); } catch (e) {}
    for (const c of clients) { try { c.auth.signOut({ scope: "local" }); } catch (e) {} }
    try { localStorage.removeItem(TOKEN_KEY); } catch (e) {}
    location.reload();
    return true;
  }
  if (!ON_PHONE) setInterval(() => { if (!isTrusted()) tick(); }, 20000);
  setInterval(keepLimit, 10 * 60 * 1000);
  window.addEventListener("load", () => {
    if (keepLimit()) return;
    if (!ON_PHONE && !isTrusted()) tick();
    if (!ON_PHONE && hasSession()) setTimeout(askTrust, 2500);
    try {
      if (sessionStorage.getItem("opd_keep_out")) {
        sessionStorage.removeItem("opd_keep_out");
        modal(T("سجّل دخولك من جديد", "Please sign in again"), (box, close) => {
          note(box, T("مرّ 30 يوم على آخر دخول بهذا الجهاز، فسُجّل خروجك لحماية حسابك. سجّل دخولك برمز البريد، ويمكنك اختيار «جهازي الشخصي» من جديد.", "It's been 30 days since you signed in on this device. Please sign in again."));
          btn(box, T("حسناً", "OK"), true).onclick = close;
        });
      }
      if (sessionStorage.getItem("opd_idle_out")) {
        sessionStorage.removeItem("opd_idle_out");
        modal(T("تم تسجيل الخروج", "Signed out"), (box, close) => {
          note(box, T("سُجّل خروجك تلقائياً بعد 30 دقيقة بدون استخدام لحماية البيانات. سجّل دخولك من جديد.", "You were signed out after 30 minutes of inactivity. Please sign in again."));
          btn(box, T("حسناً", "OK"), true).onclick = close;
        });
      }
    } catch (e) {}
  });

  function wrap(client) {
    const a = client && client.auth;
    if (!a || a.__opdOtp) return client;
    a.__opdOtp = true;
    clients.push(client);
    const send = a.signInWithOtp.bind(a), verify = a.verifyOtp.bind(a);
    a.signInWithOtp = async (p) => {
      const r = await send(p && p.email ? Object.assign({}, p, { email: email(p.email) }) : p);
      if (r && r.error) r.error = localizeError(r.error);
      return r;
    };
    a.verifyOtp = async (p) => {
      const q = p && p.token ? Object.assign({}, p, { token: digits(p.token), email: p.email ? email(p.email) : p.email }) : p;
      const r = await verify(q);
      if (r && r.error) r.error = localizeError(r.error);
      else { setLast(); try { localStorage.setItem(SINCE, String(now())); } catch (e) {} setTimeout(() => checkMfa(client), 300); setTimeout(askTrust, 1500); }
      return r;
    };
    // جلسة محفوظة من قبل وتحتاج الرقم الثاني
    setTimeout(() => { if (hasSession()) checkMfa(client); }, 1200);
    pingStart(client);
    return client;
  }
  /* تنبيه صوتي داخل المنصة (23 ديسمبر 2026): كل دقيقتين من أي صفحة مفتوحة يقرأ أعداد الموظف (opd_my_ping)،
     وإذا زاد أي عدد (مهمة، مواعيد لم تُحجز مسندة له، طلبات حجز، تحويل مرفوض، تحويل خارجي جديد) يصدر صوت قصير.
     التجربة للمدير فقط (الدالة ترجع فاضي لغيره). الكتم من «تحديث بياناتي» (لهذا المتصفح). */
  const PING_LAST = "opd_ping_last", PING_MUTE = "opd_ping_mute";
  let pingCtx = null, pingTimer = null;
  const pingMuted = () => { try { return localStorage.getItem(PING_MUTE) === "1"; } catch (e) { return false; } };
  function pingUnlock() { try { pingCtx = pingCtx || new (window.AudioContext || window.webkitAudioContext)(); if (pingCtx.state === "suspended") pingCtx.resume(); } catch (e) {} }
  function pingSound() {
    pingUnlock(); if (!pingCtx) return;
    [[784, 0, 0.5], [622, 0.45, 0.7]].forEach(([f, t, d]) => {
      const o = pingCtx.createOscillator(), g = pingCtx.createGain(), st = pingCtx.currentTime + t;
      o.frequency.value = f; o.connect(g); g.connect(pingCtx.destination);
      g.gain.setValueAtTime(0.0001, st); g.gain.exponentialRampToValueAtTime(0.35, st + 0.02); g.gain.exponentialRampToValueAtTime(0.0001, st + d);
      o.start(st); o.stop(st + d + 0.05);
    });
  }
  /* [2026-12-26] التنبيه للجميع: صوت والمنصة قدامك، وإشعار على الجهاز (إذا الموظف فعّله) والمنصة بالخلفية */
  const PING_LABEL = { tasks: "مهمة جديدة لك", tstuck: "مهمة أسندتها ما بدأت أو الموظف مشغول", tlate: "مهمة متأخرة", tcancel: "أُلغيت مهمة أنشأتها", fu: "حالة متابعة مسندة لك", dist: "طلب جديد عليك", clrev: "حالة إحالة عكسية مسندة لك", clrev_new: "حالات إحالة عكسية جديدة تحتاج توزيع", fubook: "حالة متابعة تحتاج حجز",
    fulate: "متابعة متأخرة", distnone: "طلب لم يُوزَّع", booking: "طلب حجز جديد", rr: "إحالة مرفوضة تحتاج حجز", extref: "تحويل خارجي جديد" };
  function pingNotify(keys) {
    try {
      if (!("Notification" in window) || Notification.permission !== "granted") return;
      const body = keys.map((k) => PING_LABEL[k] || (k.startsWith("cor_") ? "طلب تشغيل عيادات" : "تحديث جديد")).filter((v, i, a) => a.indexOf(v) === i).join("، ");
      const opt = { body, icon: "/outpatient-clinics-portal/assets/app-icon-192.png", dir: "rtl", lang: "ar", tag: "opd-ping", renotify: true, data: { url: "/outpatient-clinics-portal/" } };
      if (navigator.serviceWorker && navigator.serviceWorker.getRegistration) navigator.serviceWorker.getRegistration().then((reg) => { if (reg) reg.showNotification("منصة العيادات الخارجية", opt); else new Notification("منصة العيادات الخارجية", opt); }).catch(() => {});
      else new Notification("منصة العيادات الخارجية", opt);
    } catch (e) {}
  }
  function rollNotice(n, client) {
    const msg = "رُحّل منك " + n + " " + (n === 1 ? "طلب" : n <= 10 ? "طلبات" : "طلب") + " لم تنتهِ في فترتك، ونُقلت إلى موظفي الفترة التالية.";
    if (document.hidden) { try { if ("Notification" in window && Notification.permission === "granted") {
      const opt = { body: msg, icon: "/outpatient-clinics-portal/assets/app-icon-192.png", dir: "rtl", lang: "ar", tag: "opd-roll" };
      if (navigator.serviceWorker && navigator.serviceWorker.getRegistration) navigator.serviceWorker.getRegistration().then((reg) => { if (reg) reg.showNotification("منصة العيادات الخارجية", opt); else new Notification("منصة العيادات الخارجية", opt); }).catch(() => {});
      else new Notification("منصة العيادات الخارجية", opt); } } catch (e) {} }
    try {
      const box = document.createElement("div");
      box.setAttribute("role", "alert"); box.dir = "rtl";
      box.style.cssText = "position:fixed;inset-inline:12px;bottom:16px;z-index:99999;max-width:520px;margin:0 auto;background:#fff7e6;color:#5a3b00;border:1px solid #e0b04c;border-radius:12px;padding:12px 14px;font:15px/1.6 Tajawal,system-ui,sans-serif;box-shadow:0 6px 20px rgba(0,0,0,.15);display:flex;gap:10px;align-items:flex-start";
      const t = document.createElement("div"); t.style.flex = "1"; t.textContent = msg;
      const x = document.createElement("button"); x.type = "button"; x.textContent = "تمام";
      x.style.cssText = "min-height:40px;min-width:56px;border:0;border-radius:8px;background:#8a5a00;color:#fff;font:inherit;cursor:pointer";
      x.onclick = () => { box.remove(); try { client.rpc("opd_dist_roll_ack").catch(() => {}); } catch (e) {} };
      box.append(t, x); (document.body || document.documentElement).appendChild(box);
      if (!pingMuted()) pingSound();
    } catch (e) {}
  }
  /* [2026-12-29] تنبيه المهام الجديدة (مبادرة فهد عبيد، اعتمدها خالد): شريط فوق أي صفحة في المنصة + صوت مرة لكل مهمة.
     يطلع للمهام اللي ما بدأها الموظف (opd_my_new_tasks، ولا شي في الإجازة أو برا الفترة)، ويرجع كل جلسة لين يبدأها.
     «لاحقاً» يخفيه في هالجلسة لين تنسند مهمة جديدة. */
  const TASK_SEEN = "opd_task_alerted", TASK_LATER = "opd_task_later";
  let taskPendingSound = false, taskBox = null;
  function taskBanner(d) {
    const items = d.items || [], n = Number(d.n) || items.length, ids = items.map((x) => x.id);
    if (taskBox) { taskBox.remove(); taskBox = null; }
    if (!n || /\/tasks\/?$/.test(location.pathname)) return;
    let later = []; try { later = JSON.parse(sessionStorage.getItem(TASK_LATER) || "[]"); } catch (e) {}
    if (ids.length && ids.every((id) => later.includes(id))) return;
    const box = document.createElement("div");
    box.setAttribute("role", "alert"); box.dir = "rtl"; box.id = "opd-task-alert";
    box.style.cssText = "position:fixed;inset-inline:10px;top:10px;z-index:99999;max-width:560px;margin:0 auto;background:#e8f1fb;color:#0b2a4a;border:1px solid #6b9bd1;border-radius:12px;padding:10px 12px;font:15px/1.6 Tajawal,system-ui,sans-serif;box-shadow:0 6px 18px rgba(0,0,0,.15);display:flex;gap:8px;align-items:center;flex-wrap:wrap";
    const t = document.createElement("div"); t.style.cssText = "flex:1 1 220px;min-width:0;overflow-wrap:anywhere";
    t.textContent = n === 1 && items[0] ? "عندك مهمة جديدة: " + items[0].title : "عندك " + n + " " + (n <= 10 ? "مهام جديدة" : "مهمة جديدة") + " ما بدأتها";
    const go = document.createElement("a"); go.textContent = n === 1 ? "افتح المهمة" : "افتح مهامي";
    go.href = "/outpatient-clinics-portal/tasks/" + (n === 1 && items[0] ? "#" + items[0].id : "");
    go.style.cssText = "display:inline-flex;align-items:center;min-height:40px;padding:0 14px;border-radius:8px;background:#1d4f86;color:#fff;text-decoration:none;font-weight:700";
    const x = document.createElement("button"); x.type = "button"; x.textContent = "لاحقاً";
    x.style.cssText = "min-height:40px;min-width:64px;border:1px solid #6b9bd1;border-radius:8px;background:#fff;color:#1d4f86;font:inherit;cursor:pointer";
    x.onclick = () => { try { sessionStorage.setItem(TASK_LATER, JSON.stringify(ids)); } catch (e) {} box.remove(); taskBox = null; };
    box.append(t, go, x); (document.body || document.documentElement).appendChild(box); taskBox = box;
  }
  async function taskCheck(client) {
    if (!hasSession()) return;
    let r; try { r = await client.rpc("opd_my_new_tasks"); } catch (e) { return; }
    const d = r && r.data;
    if (!d || typeof d !== "object") { if (taskBox) { taskBox.remove(); taskBox = null; } return; }
    const ids = (d.items || []).map((x) => x.id);
    let seen = []; try { seen = JSON.parse(localStorage.getItem(TASK_SEEN) || "[]"); } catch (e) {}
    const fresh = ids.filter((id) => !seen.includes(id));
    if (fresh.length) {
      try { localStorage.setItem(TASK_SEEN, JSON.stringify(ids.concat(seen.filter((id) => !ids.includes(id))).slice(0, 50))); sessionStorage.removeItem(TASK_LATER); } catch (e) {}
      if (document.hidden) {
        try { if ("Notification" in window && Notification.permission === "granted") {
          const one = d.items.find((x) => x.id === fresh[0]);
          const opt = { body: fresh.length === 1 && one ? "مهمة جديدة: " + one.title : "عندك " + fresh.length + " مهام جديدة", icon: "/outpatient-clinics-portal/assets/app-icon-192.png", dir: "rtl", lang: "ar", tag: "opd-task", renotify: true, data: { url: "/outpatient-clinics-portal/tasks/" + (fresh.length === 1 ? "#" + fresh[0] : "") } };
          if (navigator.serviceWorker && navigator.serviceWorker.getRegistration) navigator.serviceWorker.getRegistration().then((reg) => { if (reg) reg.showNotification("منصة العيادات الخارجية", opt); else new Notification("منصة العيادات الخارجية", opt); });
          else new Notification("منصة العيادات الخارجية", opt); } } catch (e) {}
      } else if (!pingMuted()) {
        pingUnlock();
        if (pingCtx && pingCtx.state === "running") pingSound(); else taskPendingSound = true; // المتصفح يمنع الصوت قبل أول لمسة
      }
    }
    if (!document.hidden) taskBanner(d);
  }
  async function pingCheck(client) {
    if (!hasSession()) return;
    if (document.hidden && !("Notification" in window && Notification.permission === "granted")) return;
    let r; try { r = await client.rpc("opd_my_ping"); } catch (e) { return; }
    const cur = r && r.data; if (!cur || typeof cur !== "object") return;
    /* طلبات تشغيل العيادات: القاعدة تطلب تحديث أعداد الإجازات من الشيت كل 10 دقائق، والنتيجة تُقرأ في الدورة التالية */
    if (cur.cor_sync) { delete cur.cor_sync; try { client.functions.invoke("doctorleave", { body: { action: "stats" } }).catch(() => {}); } catch (e) {} }
    try { window.OPDPing.enabled = true; } catch (e) {}
    /* [2026-12-27] طلبات ترحّلت من الموظف لأنها ما خلصت في فترته: تنبيه مرة وحدة لكل ترحيل جديد */
    const rollN = Number(cur.roll_n) || 0, rollLast = Number(cur.roll_last) || 0; delete cur.roll_n; delete cur.roll_last;
    /* [2026-12-28] تطلع لين يضغط «تمام» (يتسجل في القاعدة إنه شافها)، وترجع في الجلسة الجاية لو ما ضغطها */
    try {
      const shown = Number(sessionStorage.getItem("opd_roll_shown") || 0);
      if (rollN > 0 && rollLast > shown) { sessionStorage.setItem("opd_roll_shown", String(rollLast)); rollNotice(rollN, client); }
    } catch (e) {}
    let prev = null; try { prev = JSON.parse(sessionStorage.getItem(PING_LAST) || "null"); } catch (e) {}
    try { sessionStorage.setItem(PING_LAST, JSON.stringify(cur)); } catch (e) {}
    if (!prev) return;
    const upKeys = Object.keys(cur).filter((k) => k !== "tasks" && (k.startsWith("cor_") && !(Number(prev[k]) > 0) ? false : Number(cur[k]) > Number(prev[k] || 0)));
    if (!upKeys.length) return;
    if (document.hidden) pingNotify(upKeys); else if (!pingMuted()) pingSound();
  }
  function pingStart(client) {
    if (pingTimer || typeof client.rpc !== "function") return;
    document.addEventListener("pointerdown", () => { pingUnlock(); if (taskPendingSound && !pingMuted()) { taskPendingSound = false; setTimeout(pingSound, 50); } }, { once: true });
    setTimeout(() => pingCheck(client), 5000);
    setTimeout(() => taskCheck(client), 2500);
    pingTimer = setInterval(() => { pingCheck(client); taskCheck(client); liveStart(client); }, 120000);
    document.addEventListener("visibilitychange", () => { if (!document.hidden) { pingCheck(client); taskCheck(client); liveStart(client); } });
    setTimeout(() => liveStart(client), 3000);
    setTimeout(() => tickerLoad(client), 2000);
    setInterval(() => tickerLoad(client), 120000);
  }
  /* [2027-01-01] الشريط المتحرك (assets/ticker.js): يُحمَّل مرة بعد وجود جلسة، والقاعدة تقرر من يراه */
  function tickerLoad(client) {
    if (window.__opdTk || !hasSession() || typeof client.rpc !== "function") return;
    window.__opdTk = 1;
    const sc = document.createElement("script");
    sc.src = "/outpatient-clinics-portal/assets/ticker.js?v=2";
    sc.onload = () => { try { window.OPDTicker.start(client); } catch (e) {} };
    sc.onerror = () => { window.__opdTk = 0; };
    document.head.appendChild(sc);
  }
  /* [2027-01-01] وصول المهام لحظياً: اشتراك في تغيّرات مهام الموظف نفسه فقط (assignee = هو)، والقاعدة تفرض الصلاحية (RLS على opd_tasks).
     عند أي تغيّر: فحص المهام الجديدة (الصوت/الإشعار) وحدث opd:tasks لصفحة المهام. الفحص كل دقيقتين يبقى احتياطاً لو انقطع الاتصال. */
  let liveCh = null, liveUid = null, liveT = null;
  async function liveStart(client) {
    if (typeof client.channel !== "function" || !client.auth || !hasSession()) return;
    let uid = null;
    try { const s = await client.auth.getSession(); uid = s && s.data && s.data.session && s.data.session.user ? s.data.session.user.id : null; } catch (e) {}
    if (!uid || (uid === liveUid && liveCh && liveCh.state !== "closed" && liveCh.state !== "errored")) return;
    if (liveCh) { try { client.removeChannel(liveCh); } catch (e) {} liveCh = null; }
    liveUid = uid;
    const fire = () => { clearTimeout(liveT); liveT = setTimeout(() => { taskCheck(client); try { window.dispatchEvent(new CustomEvent("opd:tasks")); } catch (e) {} }, 1200); };
    try { liveCh = client.channel("opd-my-tasks-" + uid).on("postgres_changes", { event: "*", schema: "public", table: "opd_tasks", filter: "assignee=eq." + uid }, fire).subscribe(); } catch (e) { liveCh = null; }
  }
  window.OPDPing = { enabled: false, muted: pingMuted, setMuted: (on) => { try { localStorage.setItem(PING_MUTE, on ? "1" : "0"); } catch (e) {} }, test: pingSound };
  const create = window.supabase.createClient.bind(window.supabase);
  window.supabase.createClient = (...args) => wrap(create(...args));
  window.supabase.__opdOtp = true;
  window.OPDAuth = { code: digits, wrap, mfaPanel, checkMfa, trustPanel, isTrusted, setTrusted };
})();
