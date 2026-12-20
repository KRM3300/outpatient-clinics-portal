// دالة Supabase الوسيطة «bookingmsg»: طلب حجز موحّد «لم يتم» لنقص بيانات ← «سجل الرسائل» في شيت OPD Services Responses (BookingMsg.gs)
// المتصفح يرسل رقم الطلب فقط. الصلاحية: من يعالج الطلب (opd_appt_can_handle). البيانات ونص الرسالة من هنا، ولا يُقبل نص من المتصفح. (20 ديسمبر 2026)
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs";
const ask = (x: string, y: string) => `لم نتمكن من إكمال الحجز لأن ${x} لدينا ناقص أو غير صحيح. نأمل الرد على هذه الرسالة بـ${y} لإكمال حجز موعدكم`;
const TEXT: Record<string, string> = {
  "رقم الهوية ناقص أو غير صحيح": ask("رقم الهوية", "رقم الهوية الصحيح"),
  "تاريخ الميلاد ناقص أو غير صحيح": ask("تاريخ الميلاد", "تاريخ الميلاد الصحيح"),
  "الاسم ناقص أو غير صحيح": ask("اسم المريض", "الاسم الرباعي كما في الهوية"),
};
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ ok: false, error: "not_signed_in" }, 401);
  const url0 = Deno.env.get("SUPABASE_URL")!;
  const sb = createClient(url0, Deno.env.get("SUPABASE_ANON_KEY") ?? PUBLIC_KEY, { global: { headers: { Authorization: auth } }, auth: { persistSession: false } });
  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { body = {}; }
  const id = String(body.id ?? "");
  if (!/^[0-9a-f-]{36}$/.test(id)) return json({ ok: false, error: "رقم الطلب غير صحيح" }, 400);
  if (!(await sb.auth.getUser()).data.user?.id) return json({ ok: false, error: "not_signed_in" }, 401);
  if ((await sb.rpc("opd_appt_can_handle", { p_id: id })).data !== true) return json({ ok: false, error: "not_authorized" }, 403);

  // قراءة الطلب بصلاحية الموظف نفسه (RLS)، ومفتاح الخدمة لرابط السكربت فقط
  const q = await sb.from("opd_appt_requests").select("patient_name, patient_mobile, clinic_name, status, handler_note").eq("id", id).maybeSingle();
  if (q.error || !q.data) return json({ ok: false, error: "الطلب غير موجود" }, 404);
  const note = TEXT[String(q.data.handler_note ?? "")];
  if (q.data.status !== "processing" || !note) return json({ ok: false, error: "الطلب ليس بانتظار بيانات من المراجع" }, 409);
  const admin = createClient(url0, serviceKey(), { auth: { persistSession: false } });
  const link = await admin.from("opd_eservices_link").select("script_url, secret").eq("id", 1).maybeSingle();
  if (!link.data?.script_url || !link.data?.secret) return json({ ok: false, error: "الربط مع سكربت الشيت غير مكتمل" }, 500);
  try {
    const r = await fetch(link.data.script_url, {
      method: "POST",
      headers: { "Content-Type": "text/plain;charset=utf-8" },
      body: JSON.stringify({ secret: link.data.secret, action: "bkMsg", id, name: q.data.patient_name, mobile: q.data.patient_mobile, clinic: q.data.clinic_name, note }),
      redirect: "follow",
      signal: AbortSignal.timeout(55000),
    });
    const text = await r.text();
    let out: Record<string, unknown>;
    try { out = JSON.parse(text); } catch { return json({ ok: false, error: "رد غير متوقع من سكربت الشيت (" + r.status + ")" }, 502); }
    return json(out, out.ok ? 200 : 502);
  } catch (e) {
    return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
  }
});
