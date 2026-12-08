/* زر الرجوع: يرجع للصفحة السابقة داخل المنصة ونفس موضعها، بدل أول الصفحة الرئيسية */
(function () {
  var KEY = "opd_scroll:" + location.pathname;
  function save() { try { sessionStorage.setItem(KEY, String(Math.round(window.scrollY))); } catch (e) {} }
  window.addEventListener("pagehide", save);
  document.addEventListener("visibilitychange", function () { if (document.visibilityState === "hidden") save(); });

  var nav = performance.getEntriesByType ? performance.getEntriesByType("navigation")[0] : null;
  if (nav && nav.type === "back_forward") {
    var y = 0;
    try { y = +(sessionStorage.getItem(KEY) || 0); } catch (e) {}
    if (y > 0) {
      var t0 = Date.now();
      (function go() {
        if (document.documentElement.scrollHeight >= y + window.innerHeight - 4) return window.scrollTo(0, y);
        if (Date.now() - t0 < 5000) return setTimeout(go, 120);
        window.scrollTo(0, y);
      })();
    }
  }

  function fromPortal() {
    try {
      if (!document.referrer) return false;
      var r = new URL(document.referrer);
      return r.origin === location.origin && r.href !== location.href && history.length > 1;
    } catch (e) { return false; }
  }
  function wire() {
    var links = document.querySelectorAll("a.back");
    for (var i = 0; i < links.length; i++) {
      var a = links[i];
      if (a.dataset.backReady) continue;
      a.dataset.backReady = "1";
      if (fromPortal()) { var s = a.querySelector("span"); if (s) s.textContent = "رجوع"; }
      a.addEventListener("click", function (e) { if (fromPortal()) { e.preventDefault(); history.back(); } });
    }
  }
  /* [2026-12-08] نفس زر الرجوع في آخر الصفحة + «أعلى الصفحة»، عشان ما يحتاج الجوال يطلع فوق.
     يظهر فقط إذا الصفحة أطول من الشاشة. */
  function bottomBar() {
    var top = document.querySelector(".site-actions a.back") || document.querySelector("a.back");
    if (!top || document.getElementById("nav-bottom")) return;
    var bar = document.createElement("div");
    bar.id = "nav-bottom";
    bar.className = "nav-bottom";
    var back = top.cloneNode(true);
    back.removeAttribute("data-back-ready");
    back.className = "back nav-bottom-back";
    var up = document.createElement("button");
    up.type = "button";
    up.className = "nav-bottom-up";
    up.textContent = "أعلى الصفحة";
    up.addEventListener("click", function () { window.scrollTo({ top: 0, behavior: "smooth" }); });
    bar.append(back, up);
    var foot = document.querySelector("footer.site-footer");
    if (foot) foot.parentNode.insertBefore(bar, foot); else document.body.appendChild(bar);
    var css = document.createElement("style");
    css.textContent = ".nav-bottom{display:flex;gap:10px;justify-content:center;flex-wrap:wrap;margin:18px auto 8px;padding:0 16px;max-width:1200px}" +
      ".nav-bottom a.back,.nav-bottom button{display:inline-flex;align-items:center;gap:6px;min-height:44px;padding:10px 18px;border-radius:12px;border:1px solid var(--line,#d5dde5);background:var(--card,#fff);color:var(--brand,#1e3a5f);font:inherit;font-weight:600;font-size:15px;text-decoration:none;cursor:pointer;margin:0}" +
      ".nav-bottom a.back svg{width:18px;height:18px;fill:none;stroke:currentColor;stroke-width:2}" +
      "html[dir=ltr] .nav-bottom a.back svg{transform:scaleX(-1)}" +
      ".nav-bottom.hidden-short{display:none}";
    document.head.appendChild(css);
    function fit() { bar.classList.toggle("hidden-short", document.documentElement.scrollHeight <= window.innerHeight * 1.3); }
    fit();
    window.addEventListener("resize", fit);
    if (window.ResizeObserver) new ResizeObserver(fit).observe(document.body); else setInterval(fit, 2000);
  }
  function init() { bottomBar(); wire(); }
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", init); else init();
})();
