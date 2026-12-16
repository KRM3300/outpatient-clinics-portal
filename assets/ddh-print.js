/* برنامج الخلوع الولادية: طباعة قائمة المرضى ومشاركتها PDF (واتساب / إيميل حسب الجهاز).
   خاص بصفحة /ddh/ ولمن عنده صلاحيتها. الأسماء تُسحب من المنصة لحظة الضغط، ولا يُحفظ شيء. */
(function () {
  "use strict";
  const ORG = "مستشفى الرس العام · العيادات الخارجية";
  const FOOT = "Prepared by Khalid Rumayh Alrumayh";
  const PER_PAGE = 33;
  const W = 794, H = 1123; /* A4 عند 96dpi */
  const BASE = (document.currentScript && document.currentScript.src) ? new URL(".", document.currentScript.src).href : "../assets/";
  const LRM = "‎";

  const todayParts = () => {
    const f = new Intl.DateTimeFormat("en-GB", { timeZone: "Asia/Riyadh", year: "numeric", month: "2-digit", day: "2-digit", hour: "numeric", minute: "2-digit", hourCycle: "h23" }).formatToParts(new Date());
    const g = (k) => f.find((x) => x.type === k).value;
    const h = Number(g("hour")) % 24;
    return { y: g("year"), m: g("month"), d: g("day"), time: (h % 12 || 12) + ":" + g("minute") + " " + (h < 12 ? "ص" : "م") };
  };

  /* العمر من تاريخ الميلاد (يقبل 2025-11-03 أو 03/11/2025) */
  function age(dob) {
    const s = String(dob || "").trim();
    let y, m, d, r;
    if ((r = /^(\d{4})[-/.](\d{1,2})[-/.](\d{1,2})/.exec(s))) [y, m, d] = [r[1], r[2], r[3]];
    else if ((r = /^(\d{1,2})[-/.](\d{1,2})[-/.](\d{4})/.exec(s))) [y, m, d] = [r[3], r[2], r[1]];
    else return "";
    const b = new Date(Number(y), Number(m) - 1, Number(d));
    if (isNaN(b.getTime())) return "";
    const t = todayParts();
    let months = (Number(t.y) - b.getFullYear()) * 12 + (Number(t.m) - 1 - b.getMonth());
    if (Number(t.d) < b.getDate()) months--;
    if (months < 0) return "";
    if (months < 1) return "أقل من شهر";
    if (months < 12) return months === 1 ? "شهر" : months === 2 ? "شهران" : months <= 10 ? months + " أشهر" : months + " شهراً";
    const yrs = Math.floor(months / 12);
    return yrs === 1 ? "سنة" : yrs === 2 ? "سنتان" : yrs <= 10 ? yrs + " سنوات" : yrs + " سنة";
  }

  const CSS = `
  *{box-sizing:border-box}
  body{margin:0;background:#fff;font-family:"IBM Plex Sans Arabic","Segoe UI",Tahoma,sans-serif;color:#12324a}
  .pg{width:${W}px;height:${H}px;padding:34px 30px 26px;display:flex;flex-direction:column;background:#fff;overflow:hidden;page-break-after:always;break-after:page}
  .pg:last-child{page-break-after:auto;break-after:auto}
  .hd{background:#0f3a57;color:#fff;border-bottom:4px solid #1691cf;padding:10px 16px;display:flex;justify-content:space-between;align-items:flex-end;gap:12px}
  .hd small{display:block;color:#b7d3e6;font-size:12px}
  .hd b{display:block;font-size:19px;line-height:1.4}
  .hd span{color:#b7d3e6;font-size:12px;white-space:nowrap}
  .note{font-size:12px;color:#4f6b80;margin:6px 0}
  table{width:100%;border-collapse:collapse;font-size:13px}
  th{background:#0f6fa3;color:#fff;font-weight:700;padding:5px 6px;text-align:right;font-size:12.5px}
  td{border-bottom:1px solid #c3d1db;padding:0 6px;height:27px;vertical-align:middle}
  tr:nth-child(even) td{background:#f7fafc}
  .n{font-weight:700}
  .ph{direction:ltr;text-align:right;white-space:nowrap}
  .bx{width:40px;text-align:center}
  .bx i{display:inline-block;width:14px;height:14px;border:1.5px solid #4f6b80;border-radius:3px}
  .pl{width:30%}
  .sp{flex:1}
  .ft{display:flex;justify-content:space-between;font-size:11px;color:#4f6b80;border-top:1px solid #dbe4ea;padding-top:6px;direction:ltr}
  @page{size:A4;margin:0}
  @media print{body{-webkit-print-color-adjust:exact;print-color-adjust:exact}}`;

  const esc = (s) => String(s == null ? "" : s).replace(/[&<>"']/g, (c) => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));

  function pagesHtml(rows, o) {
    const t = todayParts();
    const total = Math.max(1, Math.ceil(rows.length / PER_PAGE));
    let out = "";
    for (let p = 0; p < total; p++) {
      const chunk = rows.slice(p * PER_PAGE, (p + 1) * PER_PAGE);
      const body = chunk.map((r, i) => `<tr><td>${p * PER_PAGE + i + 1}</td><td class="n">${esc(r.name)}</td><td>${esc(r.fileNo || "لا يوجد")}</td><td class="ph">${esc(r.mobile)}</td><td>${esc(r.age)}</td><td>${esc(r.status)}</td><td class="bx"><i></i></td><td class="pl"></td></tr>`).join("");
      out += `<section class="pg"><div class="hd"><div><small>${ORG}</small><b>${esc(o.title)}</b></div><span>${LRM}${t.d}/${t.m}/${t.y}${LRM} · ${t.time} · صفحة ${p + 1} من ${total}</span></div>
      <p class="note">${esc(o.note)} · ${rows.length} مريض. الورقة فيها بيانات مرضى: تُتلف بعد العيادة.</p>
      <table><thead><tr><th>#</th><th>الاسم</th><th>رقم الملف</th><th>الجوال</th><th>العمر</th><th>الحالة</th><th>دخل</th><th>التوصية / الخطة العلاجية</th></tr></thead><tbody>${body || '<tr><td colspan="8">لا يوجد مرضى في هذه القائمة.</td></tr>'}</tbody></table>
      <div class="sp"></div><div class="ft"><span>${FOOT}</span><span>${t.d}-${t.m}-${t.y}</span></div></section>`;
    }
    return out;
  }

  async function frameWith(rows, o) {
    const f = document.createElement("iframe");
    f.setAttribute("aria-hidden", "true");
    f.style.cssText = `position:fixed;left:-10000px;top:0;width:${W}px;height:${H}px;border:0;opacity:0`;
    document.body.append(f);
    const doc = f.contentDocument;
    doc.open();
    doc.write(`<!DOCTYPE html><html lang="ar" dir="rtl"><head><meta charset="utf-8"><title>${esc(o.title)}</title>
      <link href="https://fonts.googleapis.com/css2?family=IBM+Plex+Sans+Arabic:wght@400;700&display=swap" rel="stylesheet">
      <style>${CSS}</style></head><body>${pagesHtml(rows, o)}</body></html>`);
    doc.close();
    await new Promise((r) => (doc.readyState === "complete" ? r() : f.addEventListener("load", r, { once: true })));
    try { await Promise.race([doc.fonts.ready, new Promise((r) => setTimeout(r, 4000))]); } catch (e) { /* الخط الاحتياطي يكفي */ }
    return f;
  }

  /* طباعة مباشرة (والمتصفح يتيح حفظها PDF) */
  async function print(rows, o) {
    const f = await frameWith(rows, o);
    f.contentWindow.focus();
    f.contentWindow.print();
    setTimeout(() => f.remove(), 60000);
  }

  function loadScript(doc, src) {
    return new Promise((res, rej) => { const s = doc.createElement("script"); s.src = src; s.onload = res; s.onerror = () => rej(Error("تعذّر تحميل أداة PDF")); doc.head.append(s); });
  }
  const ascii = (s) => new TextEncoder().encode(s);
  const concat = (a) => { const n = a.reduce((s, b) => s + b.length, 0), out = new Uint8Array(n); let i = 0; for (const b of a) { out.set(b, i); i += b.length; } return out; };

  async function pdfBytes(rows, o) {
    const f = await frameWith(rows, o);
    const pages = [];
    try {
      await loadScript(f.contentDocument, BASE + "vendor/html2canvas-1.4.1.min.js");
      for (const p of f.contentDocument.querySelectorAll(".pg")) {
        const c = await f.contentWindow.html2canvas(p, { scale: 1240 / W, backgroundColor: "#ffffff", logging: false, width: W, height: H, windowWidth: W, windowHeight: H });
        const bin = atob(c.toDataURL("image/jpeg", 0.88).split(",")[1]);
        const jpg = new Uint8Array(bin.length);
        for (let k = 0; k < bin.length; k++) jpg[k] = bin.charCodeAt(k);
        pages.push({ jpg, w: c.width, h: c.height });
      }
    } finally { f.remove(); }
    const objs = new Map(), ids = [];
    objs.set(1, ascii("<< /Type /Catalog /Pages 2 0 R >>"));
    pages.forEach((pg, i) => {
      const pid = 3 + i * 3, cid = pid + 1, iid = pid + 2; ids.push(pid);
      const draw = ascii("q 595.28 0 0 841.89 0 0 cm /Im0 Do Q");
      objs.set(pid, ascii(`<< /Type /Page /Parent 2 0 R /MediaBox [0 0 595.28 841.89] /Resources << /XObject << /Im0 ${iid} 0 R >> >> /Contents ${cid} 0 R >>`));
      objs.set(cid, concat([ascii(`<< /Length ${draw.length} >>\nstream\n`), draw, ascii("\nendstream")]));
      objs.set(iid, concat([ascii(`<< /Type /XObject /Subtype /Image /Width ${pg.w} /Height ${pg.h} /ColorSpace /DeviceRGB /BitsPerComponent 8 /Filter /DCTDecode /Length ${pg.jpg.length} >>\nstream\n`), pg.jpg, ascii("\nendstream")]));
    });
    objs.set(2, ascii(`<< /Type /Pages /Count ${ids.length} /Kids [${ids.map((i) => i + " 0 R").join(" ")}] >>`));
    const parts = [ascii("%PDF-1.4\n")], off = [0]; let pos = parts[0].length;
    const count = 2 + pages.length * 3;
    for (let i = 1; i <= count; i++) { off[i] = pos; const b = concat([ascii(i + " 0 obj\n"), objs.get(i), ascii("\nendobj\n")]); parts.push(b); pos += b.length; }
    let tail = `xref\n0 ${count + 1}\n0000000000 65535 f \n`;
    for (let i = 1; i <= count; i++) tail += String(off[i]).padStart(10, "0") + " 00000 n \n";
    tail += `trailer\n<< /Size ${count + 1} /Root 1 0 R >>\nstartxref\n${pos}\n%%EOF`;
    parts.push(ascii(tail));
    return concat(parts);
  }

  /* مشاركة: الجوال يفتح قائمة المشاركة (واتساب، إيميل…)، والكمبيوتر ينزّل الملف ليُرفق */
  async function share(rows, o) {
    const t = todayParts();
    const name = "قائمة_برنامج_الخلوع_" + t.y + "-" + t.m + "-" + t.d + ".pdf";
    const bytes = await pdfBytes(rows, o);
    const file = new File([bytes], name, { type: "application/pdf" });
    if (navigator.canShare && navigator.canShare({ files: [file] })) {
      try { await navigator.share({ files: [file], title: o.title }); return "shared"; }
      catch (e) { if (e && e.name === "AbortError") return "cancelled"; }
    }
    const url = URL.createObjectURL(file);
    const a = document.createElement("a"); a.href = url; a.download = name; document.body.append(a); a.click(); a.remove();
    setTimeout(() => URL.revokeObjectURL(url), 30000);
    return "downloaded";
  }

  window.DDHPrint = { print, share, age };
})();
