/* حركة الأرقام (دوران الخانات) في لوحة المؤشرات والمهام. المكتبة: NumberFlow 0.6.2 برخصة MIT في assets/number-flow.
   OPDRoll(عنصر, مفتاح): يدوّر أول رقم في نص العنصر من آخر قيمة ظهرت لنفس المفتاح.
   الرقم الحقيقي يبقى نصاً في الصفحة طوال الحركة (للطباعة والتصدير وقارئ الشاشة)، وتُزال الحركة عند انتهائها.
   إذا لم يُحمَّل هذا الملف، أو كان الجهاز على «تقليل الحركة»، يظهر الرقم ثابتاً كالمعتاد. */
import "./number-flow/index.js";

const last = new Map();
const still = matchMedia("(prefers-reduced-motion: reduce)");
const css = document.createElement("style");
css.textContent =
  ".nr{position:relative;display:inline-block;white-space:nowrap}.nr>num-real{opacity:0}" +
  ".nr>number-flow{position:absolute;top:0;right:0;line-height:inherit;font-variant-numeric:tabular-nums;pointer-events:none;--number-flow-mask-height:.1em}" +
  "@media print{.nr>num-real{opacity:1}.nr>number-flow{display:none!important}}";
document.head.append(css);

window.OPDRoll = (el, key) => {
  try {
    const text = el.textContent;
    const m = text.match(/^(\D*?)(-?\d[\d,]*(?:\.\d+)?)(%?)([\s\S]*)$/);
    if (!m) return;
    const to = Number(m[2].replace(/,/g, "")), from = last.has(key) ? last.get(key) : 0;
    last.set(key, to);
    if (from === to || !Number.isFinite(to) || still.matches || document.hidden) return;
    const dec = (m[2].split(".")[1] || "").length;
    const box = document.createElement("num-roll"), real = document.createElement("num-real"), nf = document.createElement("number-flow");
    box.className = "nr";
    real.textContent = m[2] + m[3];
    nf.setAttribute("aria-hidden", "true");
    nf.locales = "en-US";
    nf.format = { minimumFractionDigits: dec, maximumFractionDigits: dec, useGrouping: m[2].includes(",") || Math.abs(to) < 1000 };
    nf.numberSuffix = m[3];
    nf.transformTiming = nf.spinTiming = { duration: 750, easing: "cubic-bezier(.2,.8,.2,1)" };
    nf.opacityTiming = { duration: 350, easing: "ease-out" };
    box.append(real, nf);
    el.replaceChildren(m[1], box, m[4]);
    nf.update(from);
    requestAnimationFrame(() => requestAnimationFrame(() => nf.update(to)));
    setTimeout(() => { if (box.parentNode === el) el.textContent = text; }, 950);
  } catch (e) { /* الحركة شكلية: أي خطأ فيها لا يمس الرقم */ }
};
