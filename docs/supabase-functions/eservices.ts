// دالة Supabase الوسيطة «eservices»: صفحة الخدمات الإلكترونية في المنصة ← سكربت شيت OPD Services Responses
// المتصفح يكلّم Supabase فقط، وSupabase يكلّم سكربت قوقل من خوادمه (شبكة المستشفى تحجب قوقل).
// تتحقق من صلاحية eservices للمستخدم، ثم تمرر الطلب للسكربت بمفتاح سري.
// [الحفظ المباشر] إذا opd_es_settings.live = true تقرأ وتكتب في جداول opd_es_* بدل الشيت، بنفس شكل الرد. الإطفاء يرجّعها للشيت.
// رابط السكربت والمفتاح السري في جدول opd_eservices_link (يُقرأ بمفتاح الخدمة المدمج في Supabase)
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const ACTIONS = ["list", "update", "msg", "search", "stats", "editNote", "count", "timing", "reopen"];
const PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs";
// مفتاح الخدمة يحقنه Supabase تلقائياً (القديم أو الجديد) — لا يُكتب يدوياً
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

type Row = Record<string, unknown>;
// المواعيد المقدّمة: تبقى في شيتها، ونسخة منها تتجدد كل 10 دقائق (نفس مطابقة ovdMatch_ في السكربت)
const words = (v: unknown) => String(v ?? "").replace(/[أإآ]/g, "ا").replace(/ة/g, "ه").split(/[^\u0621-\u064A]+/).map((w) => w.replace(/^ال/, ""))
  .filter((w) => w.length > 2 && !["عياده", "عيادات", "فرز", "تخصص", "عامه", "طب"].includes(w));
// deno-lint-ignore no-explicit-any
async function advMap(admin: any, st: Row, link: Row | null): Promise<Record<string, Row[]>> {
  const old = (st.adv ?? {}) as Record<string, Row[]>;
  if (st.adv_at && Date.now() - new Date(String(st.adv_at)).getTime() < 6e5) return old;
  try {
    const r = await fetch(String(link?.script_url), { method: "POST", headers: { "Content-Type": "text/plain;charset=utf-8" }, body: JSON.stringify({ action: "esAdv", secret: link?.secret }), redirect: "follow", signal: AbortSignal.timeout(20000) });
    const j = await r.json();
    if (!j.ok) return old;
    // رد فاضي مع نسخة سابقة: غالباً تعذر قراءة شيت المواعيد. تبقى النسخة لين يمر عليها يوم
    if (!Object.keys(j.data ?? {}).length && Object.keys(old).length && Date.now() - new Date(String(st.adv_at)).getTime() < 864e5) return old;
    await admin.from("opd_es_settings").update({ adv: j.data, adv_at: new Date().toISOString() }).eq("id", 1);
    return j.data;
  } catch { return old; } // شيت المواعيد ما رد: القائمة تطلع بآخر نسخة
}
// deno-lint-ignore no-explicit-any
async function direct(admin: any, st: Row, link: Row | null, body: Row, actor: string, isAdmin = false, opsKeys: string[] | null = null): Promise<Response> {
  const a = String(body.action), day = (v: unknown) => (/^\d{4}-\d{2}-\d{2}$/.test(String(v ?? "")) ? String(v) : null);
  if (a === "timing") return json({ ok: true, data: { since: "", summary: {}, recent: [] } });
  if (a === "count") {
    const r = await admin.rpc("opd_es_count");
    return r.error ? json({ ok: false, error: "تعذر قراءة الطلبات" }, 502) : json({ ok: true, data: { n: r.data, at: new Date().toISOString() } });
  }
  if (a === "list") {
    const adv = advMap(admin, st, link);
    // deno-lint-ignore no-explicit-any
    (globalThis as any).EdgeRuntime?.waitUntil?.(adv); // التحديث يكمل بعد ما يطلع الرد
    const [r, me, fresh] = await Promise.all([admin.rpc("opd_es_list"), admin.rpc("opd_es_actor", { p_name: actor }),
      Promise.race([adv, new Promise<Record<string, Row[]>>((ok) => setTimeout(() => ok((st.adv ?? {}) as Record<string, Row[]>), 1500))])]);
    if (r.error) return json({ ok: false, error: "تعذر قراءة الطلبات" }, 502);
    for (const x of (r.data.services["تعديل الموعد"] ?? []) as Row[]) {
      const w = words(x.clinic), hit = (fresh[String(x.nid)] ?? []).find((v) => !w.length || words(v.clinic).some((y) => w.includes(y)));
      if (hit) x.adv = hit;
    }
    // [2026-12-29] موظف تنسيق العمليات: يرى في «سجل الرسائل» رسائل حجوزاته الإضافية فقط
    if (opsKeys) r.data.messages = ((r.data.messages ?? []) as Row[]).filter((m) => opsKeys.includes(String(m.key)));
    return json({ ok: true, data: { ...r.data, me: me.data ?? actor, ops: !!opsKeys } });
  }
  if (a === "search") {
    if (!/^\d{10}$/.test(String(body.nid ?? ""))) return json({ ok: false, error: "رقم الهوية 10 أرقام" });
    const [r, me] = await Promise.all([admin.rpc("opd_es_search", { p_nid: String(body.nid) }), admin.rpc("opd_es_actor", { p_name: actor })]);
    if (r.error) return json({ ok: false, error: "تعذر البحث" }, 502);
    // [2026-12-29] زر «إعادة فتح للتصحيح»: لمن أقفل الطلب أو للمدير، خلال 7 أيام (القاعدة تتحقق مرة ثانية عند التنفيذ)
    const norm = (v: unknown) => String(v ?? "").replace(/[أإآ]/g, "ا").replace(/ة/g, "ه").replace(/ى/g, "ي").replace(/\s+/g, " ").trim();
    const mine = norm(me.data ?? actor), week = Date.now() - 7 * 864e5;
    for (const x of (r.data ?? []) as Row[]) {
      const closed = x.status === "تم" || x.status === "لم يتم";
      x.canReopen = closed && (isAdmin || (norm(x.employee) === mine && new Date(String(x.finalAt ?? 0)).getTime() >= week));
    }
    return json({ ok: true, data: r.data });
  }
  if (a === "stats") {
    const r = await admin.rpc("opd_es_stats", { p_from: day(body.from), p_to: day(body.to) });
    return r.error ? json({ ok: false, error: "تعذر حساب الإحصائية" }, 502) : json({ ok: true, data: r.data.esvc });
  }
  if (a === "msg" && opsKeys && !opsKeys.includes(String(body.key ?? ""))) return json({ ok: false, error: "هذه الرسالة ليست من حجوزاتك الإضافية" }, 403);
  const who = (await admin.rpc("opd_es_actor", { p_name: actor })).data || actor;
  if (a === "reopen") {
    const x = await admin.rpc("opd_es_reopen", { p_ref: String(body.raw ?? ""), p_sheet: String(body.sheet ?? ""), p_reason: String(body.reason ?? ""), p_actor: who, p_admin: isAdmin });
    if (x.error) return json({ ok: false, error: x.error.code === "P0001" ? x.error.message : "تعذّر إعادة الفتح، حاول مرة أخرى" });
    return json({ ok: true, data: x.data });
  }
  const r = a === "update" ? await admin.rpc("opd_es_update", { p_ref: String(body.raw ?? body.row ?? ""), p_sheet: String(body.sheet ?? ""), p_status: String(body.status ?? ""), p_note: String(body.staffNote ?? ""), p_actor: who, p_prev: body.prev === undefined ? null : String(body.prev), p_ver: body.ver === undefined ? null : String(body.ver) })
    : a === "msg" ? await admin.rpc("opd_es_msg", { p_id: Number(body.row), p_key: String(body.key ?? ""), p_status: String(body.status ?? ""), p_actor: who, p_prev: body.prev === undefined ? null : String(body.prev), p_ver: body.ver === undefined ? null : String(body.ver) })
    : await admin.rpc("opd_es_edit_note", { p_sheet: String(body.sheet ?? ""), p_prev: String(body.previous ?? ""), p_note: String(body.note ?? ""), p_actor: who });
  // P0001 = رسالة موجهة للموظف (مثل «الطلب تحدّث من موظف ثاني»)
  if (r.error) return json({ ok: false, error: r.error.code === "P0001" ? r.error.message : "تعذّر الحفظ، حاول مرة أخرى" });
  return json({ ok: true, data: r.data });
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ ok: false, error: "not_signed_in" }, 401);

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY") ?? PUBLIC_KEY, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false },
  });
  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { body = {}; }
  if (!ACTIONS.includes(String(body.action))) return json({ ok: false, error: "unknown_action" }, 400);

  // [2026-12-07] التحققات تعمل بالتوازي بدل واحد بعد الثاني (أسرع لكل عملية، ونفس الشروط)
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
  const needAdmin = body.action === "editNote" || body.action === "timing";
  const wantAdmin = needAdmin || body.action === "search" || body.action === "reopen";
  const [perm, check, who, mem, link, st] = await Promise.all([
    sb.rpc("opd_has_perm", { p: "eservices" }),
    wantAdmin ? sb.rpc("opd_kpi_is_admin") : Promise.resolve({ data: true, error: null }),
    sb.auth.getUser(),
    sb.rpc("opd_my_full_name"),
    admin.from("opd_eservices_link").select("script_url, secret").eq("id", 1).maybeSingle(),
    admin.from("opd_es_settings").select("live, adv, adv_at").eq("id", 1).maybeSingle(),
  ]);
  if (perm.error || perm.data !== true) return json({ ok: false, error: "not_authorized" }, 403);
  if (needAdmin && (check.error || check.data !== true)) return json({ ok: false, error: "هذا الإجراء متاح للمدير فقط" }, 403);
  // اسم الموظف من حسابه المعتمد في المنصة (لا يُقبل اسم من المتصفح)
  const uid = who.data.user?.id;
  if (!uid) return json({ ok: false, error: "not_signed_in" }, 401);
  const actor = String(mem.data ?? "").trim() || String(who.data.user?.email ?? "");
  if (st.error) return json({ ok: false, error: "تعذر الاتصال، حاول بعد لحظات" }, 503);
  const isAdmin = wantAdmin && !check.error && check.data === true;
  let opsKeys: string[] | null = null;
  if (body.action === "list" || body.action === "msg") {
    // يرجع null لغير موظف العمليات، وقائمة مفاتيح رسائل حجوزاته الإضافية له. تعذّر القراءة = لا نعرض شي
    const ok = await admin.rpc("opd_es_ops_keys", { p_uid: uid });
    if (ok.error) return json({ ok: false, error: "تعذر التحقق من الصلاحية، حاول بعد لحظات" }, 503);
    opsKeys = ok.data === null ? null : (ok.data as string[]);
  }
  if (st.data?.live === true) return await direct(admin, st.data, link.data, body, actor, isAdmin, opsKeys);
  if (body.action === "reopen") return json({ ok: false, error: "إعادة الفتح متاحة بعد نقل الخدمة للمنصة" });
  const url = link.data?.script_url, secret = link.data?.secret;
  if (!url || !secret) return json({ ok: false, error: "الربط مع سكربت الشيت غير مكتمل" }, 500);

  try {
    const r = await fetch(url, {
      method: "POST",
      headers: { "Content-Type": "text/plain;charset=utf-8" },
      body: JSON.stringify({ ...body, actor, employee: undefined, secret }),
      redirect: "follow",
      signal: AbortSignal.timeout(55000),
    });
    const text = await r.text();
    try { return json(JSON.parse(text)); }
    catch { return json({ ok: false, error: "رد غير متوقع من سكربت الشيت (" + r.status + ")" }, 502); }
  } catch (e) {
    return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
  }
});

