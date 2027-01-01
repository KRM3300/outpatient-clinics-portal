// دالة Supabase الوسيطة «bookingmsg»: طلب حجز موحّد «لم يتم» لنقص بيانات ← «سجل الرسائل» في شيت OPD Services Responses (BookingMsg.gs)
// المتصفح يرسل رقم الطلب فقط. الصلاحية: من يعالج الطلب (opd_appt_can_handle). البيانات ونص الرسالة من هنا، ولا يُقبل نص من المتصفح. (20 ديسمبر 2026)
// 22 ديسمبر 2026: «تحويل مرفوض» بعد الحجز يدخل سجل الرسائل بموعده وسبب الحجز.
// 1 يناير 2027: طلبات الرابط الموحد للممارسين (فيها requester_mobile): رسالة نقص البيانات لجوال الممارس، بدون اسم المريض أو هويته، وبرقم الطلب.
// 23 ديسمبر 2026: «حجز إضافي للعيادات» (opd_clinic_extra) يدخل سجل الرسائل بموعده وسبب الحجز ({extra: id}، صلاحية clinic_book).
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
const PR_ASK: Record<string, [string, string]> = {
  "رقم الهوية ناقص أو غير صحيح": ["رقم هوية المريض", "رقم الهوية أو الإقامة الصحيح"],
  "تاريخ الميلاد ناقص أو غير صحيح": ["تاريخ ميلاد المريض", "تاريخ الميلاد الصحيح"],
  "الاسم ناقص أو غير صحيح": ["اسم المريض", "الاسم الرباعي كما في الهوية"],
};
function prText(who: string, ref: string, clinic: string, note: string): string {
  const [x, y] = PR_ASK[note] ?? ["بيانات المريض", "البيانات الصحيحة"];
  // تبدأ بـ«السلام عليكم» فتنرسل من سجل الرسائل كما هي (بدون تحية المراجع)
  return `السلام عليكم ${who}،\nطلب الحجز رقم ${ref} لعيادة ${clinic}: ${x} ناقص أو غير صحيح.\nنأمل الرد على هذه الرسالة بـ${y} لإكمال حجز الموعد.\nالعيادات الخارجية، مستشفى الرس العام`;
}
const DAYS = ["الأحد", "الاثنين", "الثلاثاء", "الأربعاء", "الخميس", "الجمعة", "السبت"];
function apptText(clinic: string, doctor: string, date: string, time: string, room: string, reason: string): string {
  const d = new Date(date + "T12:00:00Z");
  const dmy = date.split("-").reverse().join("/");
  const [h, m] = time.split(":").map(Number);
  const t = `${((h + 11) % 12) + 1}:${String(m).padStart(2, "0")} ${h < 12 ? "صباحاً" : "مساءً"}`;
  return `نفيدكم بأنه تم حجز موعد لكم في عيادة ${clinic}${room ? " رقم " + room : ""}${doctor ? " لدى " + doctor : ""} يوم ${DAYS[d.getUTCDay()]} ${dmy} الساعة ${t}. سبب الحجز: ${reason}. نأمل الحضور قبل الموعد بربع ساعة.`;
}
const RR_REASON = "تحويل مرفوض، وتم حجز موعد لدى الطبيب لإكمال اللازم";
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
  const extra = String(body.extra ?? "");
  const id = extra || String(body.id ?? "");
  if (!/^[0-9a-f-]{36}$/.test(id)) return json({ ok: false, error: "رقم الطلب غير صحيح" }, 400);
  if (!(await sb.auth.getUser()).data.user?.id) return json({ ok: false, error: "not_signed_in" }, 401);

  let name = "", mobile = "", clinic = "", note = "";
  if (extra) {
    // حجز إضافي للعيادات: القراءة عبر دالة تتحقق من صلاحية clinic_book
    const g = await sb.rpc("opd_clinic_extra_get", { p_id: id });
    const x = Array.isArray(g.data) ? g.data[0] : null;
    if (g.error) return json({ ok: false, error: "not_authorized" }, 403);
    if (!x) return json({ ok: false, error: "الحجز غير موجود" }, 404);
    name = x.patient_name; mobile = x.patient_mobile; clinic = x.clinic_name;
    note = apptText(String(x.clinic_name ?? ""), String(x.doctor_name ?? ""), String(x.booked_date), String(x.booked_time), String(x.room ?? ""), String(x.reason ?? ""));
  } else {
    if ((await sb.rpc("opd_appt_can_handle", { p_id: id })).data !== true) return json({ ok: false, error: "not_authorized" }, 403);
    // قراءة الطلب بصلاحية الموظف نفسه (RLS)، ومفتاح الخدمة لرابط السكربت فقط
    const q = await sb.from("opd_appt_requests").select("kind, patient_name, patient_mobile, clinic_name, doctor_name, status, handler_note, booked_date, booked_time, requester_name, requester_mobile").eq("id", id).maybeSingle();
    if (q.error || !q.data) return json({ ok: false, error: "الطلب غير موجود" }, 404);
    name = q.data.patient_name; mobile = q.data.patient_mobile; clinic = q.data.clinic_name;
    const prMob = String(q.data.requester_mobile ?? "");
    if (q.data.kind === "rejected_referral" && q.data.status === "booked" && q.data.booked_date && q.data.booked_time) {
      note = apptText(String(q.data.clinic_name ?? ""), String(q.data.doctor_name ?? ""), String(q.data.booked_date), String(q.data.booked_time), "", RR_REASON);
    } else {
      note = TEXT[String(q.data.handler_note ?? "")] ?? "";
      if (q.data.status !== "processing" || !note) return json({ ok: false, error: "الطلب ليس بانتظار بيانات من المراجع" }, 409);
      // طلب من الرابط الموحد: الرسالة لجوال الممارس (قرار خالد 1 يناير 2027)
      if (/^05\d{8}$/.test(prMob)) {
        const who = String(q.data.requester_name ?? "").trim() || "الممارس";
        note = prText(who, id.slice(0, 8).toUpperCase(), String(clinic ?? ""), String(q.data.handler_note ?? ""));
        name = who; mobile = prMob;
      }
    }
  }
  const admin = createClient(url0, serviceKey(), { auth: { persistSession: false } });
  // [الحفظ المباشر] سجل الرسائل في المنصة إذا الخدمات الإلكترونية شغالة منها
  const st = await admin.from("opd_es_settings").select("live").eq("id", 1).maybeSingle();
  if (st.error) return json({ ok: false, error: "تعذر الاتصال، حاول بعد لحظات" }, 503);
  if (st.data?.live === true) {
    let mob = String(mobile ?? "").replace(/[٠-٩]/g, (c) => String("٠١٢٣٤٥٦٧٨٩".indexOf(c))).replace(/\D/g, "").replace(/^(00966|966)/, "");
    if (/^5\d{8}$/.test(mob)) mob = "0" + mob;
    const r = await admin.rpc("opd_es_put_msg", { p_key: "طلبات الحجز#BK#" + id, p_name: name, p_mobile: mob, p_clinic: clinic ?? "", p_note: note });
    if (r.error) return json({ ok: false, error: "تعذر حفظ الرسالة" }, 502);
    if (r.data.ok && extra) await admin.from("opd_clinic_extra").update({ msg_status: "queued" }).eq("id", id);
    return json(r.data, r.data.ok ? 200 : 502);
  }
  const link = await admin.from("opd_eservices_link").select("script_url, secret").eq("id", 1).maybeSingle();
  if (!link.data?.script_url || !link.data?.secret) return json({ ok: false, error: "الربط مع سكربت الشيت غير مكتمل" }, 500);
  try {
    const r = await fetch(link.data.script_url, {
      method: "POST",
      headers: { "Content-Type": "text/plain;charset=utf-8" },
      body: JSON.stringify({ secret: link.data.secret, action: "bkMsg", id, name, mobile, clinic, note }),
      redirect: "follow",
      signal: AbortSignal.timeout(55000),
    });
    const text = await r.text();
    let out: Record<string, unknown>;
    try { out = JSON.parse(text); } catch { return json({ ok: false, error: "رد غير متوقع من سكربت الشيت (" + r.status + ")" }, 502); }
    if (out.ok && extra) await admin.from("opd_clinic_extra").update({ msg_status: "queued" }).eq("id", id);
    return json(out, out.ok ? 200 : 502);
  } catch (e) {
    return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
  }
});

