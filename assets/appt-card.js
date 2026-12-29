/* بطاقة الموعد المشتركة (A4 794×1123): حجز موعد إضافي + رد الاستعلام عن موعد في الخدمات الإلكترونية.
   OPDCard.file(k) يرسم البطاقة صورة. OPDCard.sendButton(btn, getFile, url, text, msg) يرسلها بالواتساب:
   مع opts.urlFor (من 23-12-2026): رابط قصير للبطاقة داخل النص، والمحادثة تنفتح على رقم المراجع مباشرة. */
(() => {
  const DAYN = ["الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"];
  const MON = ["يناير", "فبراير", "مارس", "أبريل", "مايو", "يونيو", "يوليو", "أغسطس", "سبتمبر", "أكتوبر", "نوفمبر", "ديسمبر"];
  const STEPS = ["احضر قبل موعدك بـ 15 دقيقة", "توجّه للاستقبال لتسجيل الوصول", "ثم إلى العلامات الحيوية", "انتظر عند باب العيادة {room} وسيتم خدمتك"];
  const SERV = ["طلب موعد أو تأجيله أو تقديمه", "توصيل الأدوية", "حجز البرامج العلاجية", "تأجيل أو إلغاء العمليات", "أرقام واتساب الأقسام"];
  /* رابط الخدمات الإلكترونية (نفس رابط الـQR في البطاقة): يُضاف لنص الرسالة لأن الصورة ما فيها رابط ينضغط */
  const ES_URL = "https://script.google.com/macros/s/AKfycbyp2uiw3JgiLynK6h5x22deD83xFdGdpwZEGsvSCumAEMOA5I5MAw_tKUSEPfvAha7C/exec";
  const withLink = (t) => (String(t || "").includes(ES_URL) ? String(t || "") : String(t || "").replace(/\s+$/, "") + "\n\nخدماتنا الإلكترونية: " + ES_URL);
  const esc = (v) => String(v == null ? "" : v).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[c]);
  const wd = (iso) => new Date(iso + "T12:00:00").getDay();
  /* [2026-12-29] المناظير: الموعد من 9:00 إلى 9:30 صباحاً وبدون طبيب (قرار خالد) */
  const isEndo = (c) => /المناظير/.test(String(c || ""));
  const dmy = (iso) => (iso ? iso.slice(8, 10) + "/" + iso.slice(5, 7) + "/" + iso.slice(0, 4) : "");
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
      '<div style="width:190px;flex:none;background:#e8f3fa;border-radius:16px;padding:14px;display:flex;flex-direction:column;justify-content:center;gap:6px"><div style="font-size:14px;color:#4f6b80">' + esc(k.timeLabel || "وقت الحضور") + '</div><div style="font-weight:700;font-size:' + (isEndo(k.clinic) ? "28px;line-height:1.3" : "34px") + ';color:#0f3a57;white-space:nowrap">' + (isEndo(k.clinic) ? 'من 9:00<br>إلى 9:30 ص' : esc(k.time)) + '</div><div style="font-size:14px;color:#4f6b80">العيادة رقم</div><div style="font-weight:700;font-size:34px;color:#0f3a57">' + esc(room || "—") + "</div></div>" +
      '<div style="flex:1;min-width:0">' + row("الاسم", k.name) + (k.pid === undefined ? "" : row("رقم الهوية / الملف", k.pid)) + row("العيادة", k.clinic) + (isEndo(k.clinic) && !k.doctor ? "" : row("الطبيب", k.doctor)) + row("التاريخ", (k.day || "") + " " + dmy(iso)) + "</div></div>" +
      '<div style="display:grid;grid-template-columns:repeat(2,minmax(0,1fr));gap:16px">' +
      '<div style="background:#e8f3fa;border-radius:16px;padding:16px 18px"><div style="font-weight:700;font-size:18px;color:#0f3a57">يوم الموعد</div><div style="margin-top:6px;font-size:16px;line-height:1.5">' + steps + "</div></div>" +
      '<div style="border:1px solid #dbe4ea;border-radius:16px;padding:16px 18px;display:flex;gap:14px;align-items:center"><img src="../assets/eservices-qr.png" alt="" style="width:130px;height:130px;flex:none"><div><div style="font-weight:700;font-size:18px;color:#0f3a57">خدماتنا الإلكترونية</div><div style="font-size:13px;color:#4f6b80">امسح الرمز للوصول إليها</div><div style="margin-top:6px;font-size:14.5px;line-height:1.4">' + serv + "</div></div></div></div>" +
      '<div style="margin-top:auto;text-align:center;border-top:1px solid #dbe4ea;padding-top:16px"><div style="font-weight:700;font-size:21px;color:#0f3a57">نتمنى لكم دوام الصحة والعافية</div><div style="font-size:17px;color:#4f6b80;margin-top:4px">العيادات الخارجية</div></div></div>';
  }
  /* البطاقات تُرسم واحدة واحدة (مسرح واحد للرسم) */
  let cardQ = Promise.resolve();
  function cardFile(k) { const run = cardQ.then(() => drawCard(k)); cardQ = run.catch(() => {}); return run; }
  async function drawCard(k) {
    let st = document.getElementById("opd-card-stage");
    if (!st) { st = document.createElement("div"); st.id = "opd-card-stage"; st.setAttribute("aria-hidden", "true"); st.style.cssText = "position:fixed;left:-10000px;top:0"; document.body.append(st); }
    st.innerHTML = cardHtml(k);
    const el = st.firstChild;
    try { await document.fonts.ready; } catch {}
    await Promise.all([...el.querySelectorAll("img")].map((im) => (im.complete ? 0 : new Promise((r) => { im.onload = im.onerror = r; }))));
    const cv = await window.html2canvas(el, { scale: 1.5, backgroundColor: "#ffffff", logging: false, width: 794, height: 1123, windowWidth: 1000 });
    st.innerHTML = "";
    const blob = await new Promise((r) => cv.toBlob(r, "image/jpeg", 0.9));
    return new File([blob], "بطاقة-موعد-" + (k.ref || "") + ".jpg", { type: "image/jpeg" });
  }
  async function toPng(file) {
    const bmp = await createImageBitmap(file);
    const c = document.createElement("canvas"); c.width = bmp.width; c.height = bmp.height;
    c.getContext("2d").drawImage(bmp, 0, 0);
    return new Promise((r) => c.toBlob(r, "image/png"));
  }
  const download = (f) => { const a = document.createElement("a"); a.href = URL.createObjectURL(f); a.download = f.name; document.body.append(a); a.click(); setTimeout(() => { URL.revokeObjectURL(a.href); a.remove(); }, 1500); };
  const waLink = (phone, text) => "https://wa.me/966" + String(phone).replace(/\D/g, "").replace(/^0/, "") + "?text=" + encodeURIComponent(text);

  const isMobile = () => /Android|iPhone|iPad|iPod/i.test(navigator.userAgent) || (/Macintosh/.test(navigator.userAgent) && navigator.maxTouchPoints > 1);
  /* زر الإرسال: url = رابط محادثة واتساب مع النص. onAttempt: ينادى بعد أي محاولة إرسال (لإظهار «تم الإرسال / لم يتم») */
  /* [2026-12-23] رابط البطاقة: تنرفع الصورة (دالة card) ويطلع رابط قصير ينتهي بعد يوم الموعد بيوم، وينحط في النص،
     وتنفتح محادثة المراجع على رقمه مباشرة (الجوال والكمبيوتر). opts = { urlFor(text), date, key } */
  const CARD_FN = "https://omugonzzrulsdpnycact.supabase.co/functions/v1/card";
  function sessionToken() {
    try { for (let i = 0; i < localStorage.length; i++) { const k = localStorage.key(i); if (/^sb-.*-auth-token$/.test(k)) { const j = JSON.parse(localStorage.getItem(k)); const t = j && (j.access_token || (j.currentSession && j.currentSession.access_token)); if (t) return t; } } } catch {}
    return "";
  }
  const b64 = (f) => new Promise((ok, no) => { const r = new FileReader(); r.onload = () => ok(String(r.result).split(",")[1]); r.onerror = no; r.readAsDataURL(f); });
  async function cardLink(f, opts) {
    const res = await fetch(CARD_FN, { method: "POST", headers: { "Content-Type": "application/json", apikey: "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs", Authorization: "Bearer " + sessionToken() }, body: JSON.stringify({ img: await b64(f), date: opts.date || "", key: opts.key || "" }) });
    const j = await res.json().catch(() => ({}));
    if (!j.ok) throw new Error(j.error || "تعذر رفع البطاقة");
    return j.url;
  }
  /* رابط البطاقة يحل محل رابط الخدمات الإلكترونية (موجود داخل صفحة البطاقة)، عشان يكون في الرسالة رابط واحد ومعاينته للبطاقة */
  const withCard = (text, link) => { const t = String(text || ""), line = "بطاقة موعدكم (اضغط لعرضها): " + link, i = t.indexOf("\n\nخدماتنا الإلكترونية:"); return (i > -1 ? t.slice(0, i) : t.replace(/\s+$/, "")) + (/^العيادة: /m.test(t) ? "\nبطاقة الموعد: " + link : "\n\n" + line); };
  function linkButton(bSend, getFile, text, msg, onAttempt, opts) {
    const attempted = () => { if (onAttempt) onAttempt(); };
    if (!isMobile()) setTimeout(() => { getFile({ textContent: "", disabled: false }).catch(() => {}); }, 300);
    let link = "";
    bSend.onclick = async () => {
      const label = bSend.textContent;
      try {
        if (!link) {
          const f = await getFile(bSend);
          bSend.disabled = true; bSend.textContent = "جاري تجهيز الرابط…";
          link = await cardLink(f, opts);
        }
        const url = opts.urlFor(withCard(text, link));
        if (isMobile()) location.href = url;
        else window.open(url, "_blank", "noopener");
        msg("فُتحت محادثة المراجع، والنص ورابط البطاقة جاهزان. اضغط إرسال.");
        attempted();
      } catch (e) {
        msg("تعذر تجهيز رابط البطاقة (" + e.message + ")، ففُتحت المحادثة بالنص فقط.");
        const url = opts.urlFor(text);
        if (isMobile()) location.href = url; else window.open(url, "_blank", "noopener");
        attempted();
      } finally { bSend.disabled = false; bSend.textContent = label; }
    };
  }
  function sendButton(bSend, getFile, url, text, msg, onAttempt, opts) {
    if (opts && opts.urlFor) return linkButton(bSend, getFile, text, msg, onAttempt, opts);
    const attempted = () => { if (onAttempt) onAttempt(); };
    if (isMobile() && !bSend.nextElementSibling?.classList?.contains("wa-text")) {
      /* بديل: فتح محادثة المراجع على رقمه بالنص بس (إذا المراجع مو محفوظ في جهات الاتصال) */
      const a = document.createElement("a");
      a.className = "wa-text"; a.href = url; a.target = "_blank"; a.rel = "noopener";
      a.textContent = "فتح محادثة المراجع (نص فقط)";
      a.style.cssText = "display:inline-block;font-size:13px;padding:10px 4px;min-height:44px;line-height:24px;grid-column:1/-1";
      a.onclick = () => setTimeout(attempted, 300);
      bSend.after(a);
    }
    if (!isMobile()) setTimeout(() => { getFile({ textContent: "", disabled: false }).catch(() => {}); }, 300);
    bSend.onclick = async () => {
      if (!isMobile()) {
        /* [2026-12-23] الكمبيوتر بضغطة وحدة: تُنسخ البطاقة ثم تنفتح محادثة المراجع على رقمه والنص جاهز، والموظف يلصق الصورة بـ Ctrl+V */
        let copied = false;
        try {
          const png = await toPng(await getFile(bSend));
          await navigator.clipboard.write([new ClipboardItem({ "image/png": png })]);
          copied = true;
        } catch (e) { try { download(await getFile(bSend)); } catch {} }
        window.open(url, "_blank", "noopener");
        msg(copied ? "فُتحت محادثة المراجع والنص جاهز. اضغط Ctrl+V للصق البطاقة، ثم أرسل." : "فُتحت محادثة المراجع، وتعذّر نسخ البطاقة فنُزّلت ملفاً. أرفقها في المحادثة.");
        attempted();
        return;
      }
      /* الجوال والآيباد: قائمة المشاركة ترسل صورة البطاقة (تختار واتساب ثم المراجع) */
      try {
        const f = await getFile(bSend);
        if (navigator.canShare && navigator.canShare({ files: [f] })) {
          /* [2026-12-23] الجوال: الصورة بس (البطاقة فيها بيانات الموعد كاملة)؛ النص مع الصورة ما يوصل مضبوط في واتساب */
          try { await navigator.share({ files: [f] }); attempted(); }
          catch (e) { if (e.name === "AbortError") { attempted(); return; } throw e; }
        } else {
          download(f);
          window.open(url, "_blank", "noopener");
          msg("نزلت البطاقة وانفتحت محادثة المراجع. أرفق الصورة في المحادثة.");
          attempted();
        }
      } catch (e) { msg("تعذر الإرسال: " + e.message); }
    };
  }
  /* يجهز البطاقة مرة وحدة لكل رسالة */
  function fileGetter(k) {
    let file = null;
    let p = null;
    return async (btn) => { if (file) return file; if (!p) p = cardFile(k); const t = btn.textContent; btn.disabled = true; btn.textContent = "جاري تجهيز البطاقة…"; try { file = await p; } catch (e) { p = null; throw e; } finally { btn.disabled = false; btn.textContent = t; } return file; };
  }
  /* [2026-12-23] نص رسالة «حجز موعد إضافي» للأنواع الثلاثة (معتمد). rr = تحويل مرفوض. سبب الحجز لا يظهر للمراجع.
     b = { clinic, room, doctor, date (ISO), time ("10:30 ص") } */
  function shortDoctor(v) {
    const t = String(v || "").replace(/^\s*(د|أ\.?\s*د)\s*[.\/]\s*/, "").replace(/\s+/g, " ").trim().split(" ").filter(Boolean);
    if (!t.length) return "";
    if (t.length < 3) return "د. " + t.join(" ");
    const two = /^(عبد|أبو|ابو|آل|ال|ابن|بن|أم|ام)$/, rel = /^(الله|الدين|الرحمن|الإسلام|الاسلام)$/;
    const first = two.test(t[0]) || rel.test(t[1]) ? t.slice(0, 2) : t.slice(0, 1);
    const n = t.length, last = two.test(t[n - 2]) || rel.test(t[n - 1]) ? t.slice(n - 2) : t.slice(n - 1);
    return "د. " + (first.length + last.length >= n ? t : first.concat(last)).join(" ");
  }
  function bookingText(b, rr) {
    const clinic = String(b.clinic || "").replace(/^عيادة\s+/, "").replace(/\s*[-–]\s*[A-Za-z][A-Za-z0-9 &/(),.'-]*$/, "").trim();
    const time = isEndo(b.clinic) ? "من 9:00 إلى 9:30 صباحاً" : String(b.time || "").replace(/\s*ص$/, " صباحاً").replace(/\s*م$/, " مساءً");
    return [
      "السلام عليكم، معكم العيادات الخارجية بمستشفى الرس العام.",
      rr ? "تعذّر قبول تحويلكم لدى المستشفى المحال إليه، وتم حجز موعد لكم مع الطبيب لإكمال اللازم:" : "تم حجز موعد لكم:",
      "العيادة: " + clinic + (b.room ? "، رقم " + b.room : ""),
      b.doctor ? "الطبيب: " + shortDoctor(b.doctor) : "",
      "الموعد: " + DAYN[wd(b.date)] + " " + dmy(b.date) + "، " + time,
      "نأمل الحضور قبله بربع ساعة.",
    ].filter(Boolean).join("\n");
  }
  window.OPDCard = { withLink, bookingText, html: cardHtml, file: cardFile, toPng, download, waLink, sendButton, fileGetter, DAYN, dmy };
})();
