// دالة Supabase «shiftwatch»: متابعة الطلبات حسب الفترة (8 ديسمبر 2026)
// يستدعيها الفحص الدوري (pg_cron كل 15 دقيقة) بالترويسة x-cron-key، أو المدير من صفحة «متابعة الفترات».
// تجيب الطلبات المفتوحة في الخدمات الإلكترونية من سكربت الشيت (نوع ورقم ووقت وعيادة فقط، بدون بيانات المريض)،
// وتسجل توزيعها بالدور (opd_dist_sync) ومهلة الرسائل،
// ثم تمررها لدالة القاعدة opd_shift_run (تسجيل التصعيدات) أو opd_shift_preview (معاينة للمدير).
// Verify JWT: off (التحقق داخل الدالة).
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type, x-cron-key",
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

const words = (v: unknown) => String(v ?? "").replace(/[أإآ]/g, "ا").replace(/ة/g, "ه").split(/[^\u0621-\u064A]+/).map((w) => w.replace(/^ال/, ""))
  .filter((w) => w.length > 2 && !["عياده", "عيادات", "فرز", "تخصص", "عامه", "طب"].includes(w));
// deno-lint-ignore no-explicit-any
async function fromPortal(admin: any, adv: Record<string, Array<Record<string, unknown>>>): Promise<any> {
  const r = await admin.rpc("opd_es_list");
  if (r.error) return { ok: false, error: "جداول الخدمات الإلكترونية" };
  for (const x of r.data.services["تعديل الموعد"] ?? []) {
    const w = words(x.clinic), hit = (adv[String(x.nid)] ?? []).find((v) => !w.length || words(v.clinic).some((y) => w.includes(y)));
    if (hit) x.adv = hit;
  }
  return { ok: true, data: r.data };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { body = {}; }
  const action = String(body.action ?? "run");
  if (!["run", "preview"].includes(action)) return json({ ok: false, error: "unknown_action" }, 400);

  const url = Deno.env.get("SUPABASE_URL")!;
  const admin = createClient(url, serviceKey(), { auth: { persistSession: false } });
  const keyRes = await admin.rpc("opd_shift_key_");
  const key = String(keyRes.data ?? "");
  if (!key) return json({ ok: false, error: "setup" }, 500);

  // من يستدعي: الفحص الدوري بالمفتاح، أو المدير بحسابه
  const cronKey = req.headers.get("x-cron-key") ?? "";
  let allowed = cronKey !== "" && cronKey === key && action === "run";
  if (!allowed) {
    const auth = req.headers.get("Authorization") ?? "";
    if (auth.startsWith("Bearer ")) {
      const sb = createClient(url, Deno.env.get("SUPABASE_ANON_KEY") ?? PUBLIC_KEY, {
        global: { headers: { Authorization: auth } }, auth: { persistSession: false },
      });
      const chk = await sb.rpc("opd_kpi_is_admin");
      allowed = chk.data === true;
    }
  }
  if (!allowed) return json({ ok: false, error: "not_authorized" }, 403);

  // الطلبات المفتوحة في الخدمات الإلكترونية. إذا تعذر الوصول للسكربت نوقف الفحص (عشان ما تنحسب الطلبات مقفلة بالغلط)
  const link = await admin.from("opd_eservices_link").select("script_url, secret").eq("id", 1).maybeSingle();
  if (!link.data?.script_url) return json({ ok: false, error: "الربط مع سكربت الشيت غير مكتمل" }, 500);
  const es: Array<Record<string, unknown>> = [];
  const adv: Array<Record<string, unknown>> = [];
  const msgs: Array<Record<string, unknown>> = [];
  try {
    // [الحفظ المباشر] نفس شكل القائمة من جداول المنصة، والمواعيد المقدّمة من آخر نسخة محفوظة
    const st = await admin.from("opd_es_settings").select("live, adv").eq("id", 1).maybeSingle();
    if (st.error) throw new Error("إعداد الحفظ المباشر");
    const j = st.data?.live === true ? await fromPortal(admin, st.data.adv ?? {}) : JSON.parse(await (await fetch(link.data.script_url, {
      method: "POST",
      headers: { "Content-Type": "text/plain;charset=utf-8" },
      body: JSON.stringify({ action: "list", actor: "متابعة الفترات", secret: link.data.secret }),
      redirect: "follow",
      signal: AbortSignal.timeout(50000),
    })).text());
    if (!j.ok) throw new Error(j.error || "رد غير متوقع");
    // [2026-12-25] نقرأ القائمة الكاملة ونأخذ منها فقط: نوع الخدمة ورقم الطلب ووقته وعيادته (بدون اسم أو هوية أو جوال)
    const d = j.data ?? {};
    for (const [sheet, rows] of Object.entries((d.services ?? {}) as Record<string, Array<Record<string, unknown>>>)) {
      for (const r of rows ?? []) {
        if (String(r.status ?? "").trim() !== "") continue;
        es.push({ sheet, key: String(r.raw || ("r" + r.row)), row: r.row, ts: r.ts, clinic: String(r.clinic ?? "").slice(0, 80) });
        // [2026-12-25] طلب تعديل لموعد مقدّم: العيادة وآخر يوم فقط، لتنبيه المدير والمشرف
        const a = r.adv as Record<string, unknown> | undefined;
        if (a) adv.push({ ref: sheet + "#" + String(r.raw || ("r" + r.row)), clinic: String(a.clinic ?? "").slice(0, 80), due: String(a.due ?? "").slice(0, 10) });
      }
    }
    for (const m of (d.messages ?? []) as Array<Record<string, unknown>>) {
      if (!m.key || !m.copied) continue;
      msgs.push({ key: String(m.key), service: String(m.service ?? ""), ready: m.copied, sent: m.sentAt || "", status: String(m.status ?? ""), sender: String(m.employee ?? "").slice(0, 80) });
    }
  } catch (e) {
    await admin.from("opd_shift_settings").update({ last_run: new Date().toISOString(), last_result: "تعذر قراءة الخدمات الإلكترونية: " + String((e as Error)?.message ?? e).slice(0, 150) }).eq("id", 1);
    return json({ ok: false, error: "تعذر قراءة الخدمات الإلكترونية" }, 502);
  }

  // [2026-12-25] توزيع الطلبات بالدور: يسجّل المسؤول عن كل طلب جديد ومهلة الرسائل، قبل حساب التصعيد
  let dist: unknown = null;
  if (action === "run") {
    const dr = await admin.rpc("opd_dist_sync", { p_items: es, p_msgs: msgs });
    dist = dr.error ? { error: dr.error.message } : dr.data;
  }
  if (action === "run") {
    const ar = await admin.rpc("opd_adv_sync", { p_rows: adv, p_es: es });
    if (ar.error) console.log("adv: " + ar.error.message);
  }
  const fn = action === "run" ? "opd_shift_run" : "opd_shift_preview";
  const out = await admin.rpc(fn, { p_key: key, p_es: es });
  if (out.error) return json({ ok: false, error: out.error.message }, 500);
  return json({ ok: true, data: out.data, dist });
});
