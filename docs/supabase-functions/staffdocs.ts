// دالة Supabase «staffdocs»: مستندات الموظفين (8 ديسمبر 2026)
// الموظف يرفع PDF ← الدالة تتحقق (حساب معتمد، نوع مفعّل، PDF، أقل من 10 ميجا) ← مشروع Apps Script «مستندات الموظفين – المنصة»
// يحفظه في درايف العيادات ← المنصة تحفظ معرّف الملف فقط. الحذف (لسلة الدرايف) والتهيئة للمدير فقط.
// Verify JWT: off (التحقق داخل الدالة).
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs";
const MAX_B64 = Math.ceil((10 * 1024 * 1024) / 3) * 4 + 8;
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}
const clean = (s: unknown, n: number) => String(s ?? "").replace(/[\\/:*?"<>|\u0000-\u001f]/g, " ").replace(/\s+/g, " ").trim().slice(0, n);

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ ok: false, error: "not_signed_in" }, 401);
  const url = Deno.env.get("SUPABASE_URL")!;
  const sb = createClient(url, Deno.env.get("SUPABASE_ANON_KEY") ?? PUBLIC_KEY, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });
  const admin = createClient(url, serviceKey(), { auth: { persistSession: false } });
  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { body = {}; }
  const action = String(body.action ?? "");

  const [who, approved, isAdm, link] = await Promise.all([
    sb.auth.getUser(), sb.rpc("opd_is_approved"), sb.rpc("opd_kpi_is_admin"),
    admin.from("opd_docs_link").select("script_url, secret").eq("id", 1).maybeSingle(),
  ]);
  const uid = who.data.user?.id;
  if (!uid || approved.data !== true) return json({ ok: false, error: "not_authorized" }, 403);
  const isAdmin = isAdm.data === true;
  const scriptUrl = link.data?.script_url, secret = link.data?.secret;
  if (!scriptUrl || !secret) return json({ ok: false, error: "لم تكتمل تهيئة خدمة المستندات بعد" }, 503);
  const script = async (payload: Record<string, unknown>) => {
    const r = await fetch(scriptUrl, { method: "POST", headers: { "Content-Type": "text/plain;charset=utf-8" },
      body: JSON.stringify({ ...payload, secret }), redirect: "follow", signal: AbortSignal.timeout(60000) });
    const t = await r.text();
    try { return JSON.parse(t); } catch { return { ok: false, error: "رد غير متوقع من الدرايف (" + r.status + ")" }; }
  };

  try {
    if (action === "init") {
      if (!isAdmin) return json({ ok: false, error: "not_authorized" }, 403);
      return json(await script({ action: "docInit" }));
    }

    if (action === "upload") {
      const b64 = String(body.b64 ?? "");
      if (!b64 || b64.length > MAX_B64) return json({ ok: false, error: "يجب أن يكون حجم الملف أقل من 10 ميجابايت" }, 400);
      if (!b64.startsWith("JVBER")) return json({ ok: false, error: "يجب أن يكون الملف بصيغة PDF" }, 400);
      const typeId = Number(body.type_id);
      const [{ data: t }, { data: m }] = await Promise.all([
        admin.from("opd_doc_types").select("*").eq("id", typeId).maybeSingle(),
        admin.from("opd_appt_members").select("full_name, employee_no").eq("user_id", uid).maybeSingle(),
      ]);
      if (!t || !t.active) return json({ ok: false, error: "نوع المستند غير متاح" }, 400);
      const title = clean(body.title, 120);
      if (t.multi && !t.yearly && !title) return json({ ok: false, error: "اكتب اسم المستند (مثل اسم الدورة)" }, 400);
      const expiry = String(body.expiry ?? "").slice(0, 10);
      if (t.has_expiry && !/^\d{4}-\d{2}-\d{2}$/.test(expiry)) return json({ ok: false, error: "اكتب تاريخ انتهاء الشهادة" }, 400);
      const year = t.yearly ? Number(body.doc_year) || new Date().getFullYear() : null;
      const fileName = [clean(m?.employee_no, 20), clean(m?.full_name, 60), clean(t.name, 60), title, year ? String(year) : ""]
        .filter(Boolean).join(" - ") + ".pdf";
      const up = await script({ action: "docUpload", b64, name: fileName, folder: t.name });
      if (!up?.ok) return json({ ok: false, error: up?.error || "تعذر الحفظ في الدرايف" }, 502);
      // المستند الواحد (مو متعدد): الجديد يحل محل القديم، والقديم يروح لسلة الدرايف
      if (!t.multi) {
        const { data: old } = await admin.from("opd_staff_docs").select("id, drive_id").eq("user_id", uid).eq("type_id", typeId).is("deleted_at", null);
        for (const o of old ?? []) {
          await script({ action: "docTrash", id: o.drive_id });
          await admin.from("opd_staff_docs").update({ deleted_at: new Date().toISOString() }).eq("id", o.id);
        }
      }
      const ins = await admin.from("opd_staff_docs").insert({ user_id: uid, type_id: typeId, title: title || null,
        expiry: t.has_expiry ? expiry : (expiry || null), doc_year: year, drive_id: up.data.id, file_name: up.data.name,
        size_kb: Math.round((up.data.size || 0) / 1024) }).select("id").single();
      if (ins.error) return json({ ok: false, error: ins.error.message }, 500);
      await admin.from("opd_audit_log").insert({ action: "doc_upload", actor: uid, target: uid, detail: { type: t.name, doc: ins.data.id } });
      return json({ ok: true, data: { id: ins.data.id, file_name: up.data.name } });
    }

    if (action === "trash") {
      if (!isAdmin) return json({ ok: false, error: "not_authorized" }, 403);
      const ids = (Array.isArray(body.ids) ? body.ids : []).map(Number).filter(Boolean).slice(0, 200);
      const { data: docs } = await admin.from("opd_staff_docs").select("id, drive_id").in("id", ids).is("deleted_at", null);
      let n = 0;
      for (const d of docs ?? []) {
        const r = await script({ action: "docTrash", id: d.drive_id });
        if (r?.ok || /not found|غير موجود/i.test(String(r?.error ?? ""))) {
          await admin.from("opd_staff_docs").update({ deleted_at: new Date().toISOString() }).eq("id", d.id); n++;
        }
      }
      await admin.from("opd_audit_log").insert({ action: "doc_trash", actor: uid, detail: { count: n } });
      return json({ ok: true, data: { trashed: n } });
    }
    return json({ ok: false, error: "unknown_action" }, 400);
  } catch (e) {
    return json({ ok: false, error: String((e as Error)?.message ?? e) }, 500);
  }
});

