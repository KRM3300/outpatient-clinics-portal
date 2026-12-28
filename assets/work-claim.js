/* زر «استلمته» لمتابعة الفترات — 8 ديسمبر 2026
   في وضع التجربة يظهر للمدير فقط (والقاعدة تمنع غيره). الاستلام يحدد من تُكتب عليه مسودة التقرير إذا تأخر الطلب.
   الاستخدام: await OPDClaim.init(api) ثم OPDClaim.el("pe" | "es", ref) */
window.OPDClaim = (() => {
  let api = null, me = null, on = false, claims = new Map(), names = new Map();
  const node = (t, text, cls) => { const e = document.createElement(t); if (text != null) e.textContent = text; if (cls) e.className = cls; return e; };
  const key = (s, r) => s + "|" + r;
  async function init(client) {
    api = client;
    try {
      const [u, adm, cl, nm] = await Promise.all([
        api.auth.getUser(), api.rpc("opd_kpi_is_admin"),
        api.from("opd_work_claims").select("source,ref,claimed_by,claimed_at"), api.rpc("opd_member_names"),
      ]);
      me = u.data.user && u.data.user.id;
      on = adm.data === true && !cl.error;
      claims = new Map((cl.data || []).map((c) => [key(c.source, c.ref), c]));
      names = new Map((nm.data || []).map((x) => [x.user_id, x.full_name]));
    } catch (e) { on = false; }
    if (on && !document.getElementById("opd-claim-css")) {
      const st = document.createElement("style"); st.id = "opd-claim-css";
      st.textContent = ".opd-claim{display:flex;flex-wrap:wrap;gap:8px;align-items:center;margin:6px 0;font-size:13.5px}.opd-claim button{margin:0;min-height:36px;padding:4px 12px;font-size:13.5px}.opd-claim .who{font-weight:600;color:var(--brand,#1e3a5f)}.opd-claim .trial{font-size:12px;color:#8a5300}";
      document.head.appendChild(st);
    }
    return on;
  }
  function el(source, ref) {
    const box = node("div", null, "opd-claim");
    if (!on) return box;
    const draw = () => {
      box.replaceChildren();
      const c = claims.get(key(source, ref));
      if (c) {
        box.append(node("span", "استلمه: " + (names.get(c.claimed_by) || "—"), "who"));
        if (c.claimed_by === me) {
          const un = node("button", "إلغاء الاستلام", "alt"); un.type = "button";
          un.onclick = async () => { const r = await api.from("opd_work_claims").delete().eq("source", source).eq("ref", ref); if (!r.error) { claims.delete(key(source, ref)); draw(); } };
          box.append(un);
        }
      } else {
        const b = node("button", "استلمته"); b.type = "button";
        b.onclick = async () => {
          b.disabled = true;
          const r = await api.from("opd_work_claims").insert({ source, ref }).select().single();
          if (r.error) { b.disabled = false; b.textContent = "تعذّر ذلك، حاول مرة أخرى"; return; }
          claims.set(key(source, ref), r.data); draw();
        };
        box.append(b);
      }
      box.append(node("span", "تجربة: يظهر لك فقط", "trial"));
    };
    draw();
    return box;
  }
  return { init, el, get on() { return on; } };
})();
