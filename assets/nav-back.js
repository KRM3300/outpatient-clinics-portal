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
  if (document.readyState === "loading") document.addEventListener("DOMContentLoaded", wire); else wire();
})();
