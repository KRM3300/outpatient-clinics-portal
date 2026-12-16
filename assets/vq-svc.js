/* التفويج والانتظار: القسم الحالي من الرابط (?s=ddh) والافتراضي العلامات الحيوية، ودوال مشتركة للصفحات */
(function () {
  const ok = (c) => typeof c === "string" && /^[a-z][a-z0-9_]{1,19}$/.test(c);
  const qs = new URLSearchParams(location.search).get("s");
  const VQ = {
    code: ok(qs) ? qs : "vitals",
    ok,
    /* رابط صفحة لقسم معيّن: العلامات الحيوية بدون ?s علشان الروابط والباركود القديمة تبقى كما هي */
    href(path, code) { return path + (code && code !== "vitals" ? "?s=" + encodeURIComponent(code) : ""); },
    /* الرقم مع حرف القسم: خ12 */
    label(svc, num) { return (svc && svc.prefix ? svc.prefix : "") + (num ?? ""); },
    unit(svc) { return (svc && svc.unit) || "شباك"; },
    async list(api) {
      const { data, error } = await api.rpc("opd_vq_services_list");
      if (error) throw error;
      return data || [];
    },
    async current(api) {
      const all = await VQ.list(api);
      return { all, svc: all.find((s) => s.code === VQ.code) || null };
    },
    setCode(code) {
      if (!ok(code)) return;
      VQ.code = code;
      const u = new URL(location.href);
      if (code === "vitals") u.searchParams.delete("s"); else u.searchParams.set("s", code);
      history.replaceState(null, "", u.pathname + u.search + u.hash);
    },
  };
  window.VQ = VQ;
})();
