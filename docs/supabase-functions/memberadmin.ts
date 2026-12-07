// دالة Supabase «memberadmin»: تغيير إيميل الدخول لموظف من «إدارة المستخدمين» (7 ديسمبر 2026)
// - للمدير فقط (opd_kpi_is_admin، ويشمل التحقق الثنائي إذا كان مفعّلاً على حسابه).
// - يتغير إيميل الحساب نفسه في Supabase Auth (بدون رسالة تأكيد)، فيدخل الموظف بالإيميل الجديد مباشرة،
//   وتبقى صلاحياته وسجله كما هي لأن رقم الحساب ما يتغير.
// - يُرفض الإيميل غير الصحيح أو المستخدم لحساب ثاني.
// - سجل التدقيق: «member_email» باسم المدير، بدون كتابة الإيميل.
// Verify JWT: OFF (مثل opscoord) — التحقق داخل الدالة.
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs";
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}
const EMAIL_RE = /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/;

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ ok: false, error: "سجّل دخولك" }, 401);

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY") ?? PUBLIC_KEY, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false },
  });
  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { body = {}; }
  if (String(body.action) !== "setEmail") return json({ ok: false, error: "unknown_action" }, 400);

  const isAdmin = (await sb.rpc("opd_kpi_is_admin")).data === true;
  if (!isAdmin) return json({ ok: false, error: "هذا الإجراء لمدير النظام فقط" }, 403);
  const me = (await sb.auth.getUser()).data.user;
  if (!me) return json({ ok: false, error: "سجّل دخولك" }, 401);

  const uid = String(body.user ?? "");
  const email = String(body.email ?? "").trim().toLowerCase();
  if (!/^[0-9a-f-]{36}$/i.test(uid)) return json({ ok: false, error: "الموظف غير معروف" }, 400);
  if (!EMAIL_RE.test(email) || email.length > 200) return json({ ok: false, error: "صيغة الإيميل غير صحيحة" }, 400);

  const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
  const cur = await admin.auth.admin.getUserById(uid);
  if (cur.error || !cur.data.user) return json({ ok: false, error: "الموظف غير موجود" }, 404);
  if ((cur.data.user.email ?? "").toLowerCase() === email) return json({ ok: true, data: { email, changed: false } });
  const mem = await admin.from("opd_appt_members").select("user_id").eq("user_id", uid).maybeSingle();
  if (!mem.data) return json({ ok: false, error: "الموظف غير مسجل في المنصة" }, 404);

  const up = await admin.auth.admin.updateUserById(uid, { email, email_confirm: true });
  if (up.error) {
    const m = String(up.error.message || "");
    if (/already|registered|exists|duplicate/i.test(m)) return json({ ok: false, error: "الإيميل مستخدم لحساب ثاني" }, 409);
    return json({ ok: false, error: "تعذر تغيير الإيميل: " + m }, 400);
  }
  await admin.from("opd_audit_log").insert({ actor: me.id, action: "member_email", target: uid, detail: { fields: ["email"] } });
  return json({ ok: true, data: { email, changed: true } });
});
