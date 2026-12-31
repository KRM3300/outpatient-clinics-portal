// دالة Supabase الوسيطة «carelink»: صفحة «كير لينك» ← سكربت شيت OPD Services Responses (CareLink.gs)
// نفس ربط «eservices» (رابط السكربت والمفتاح السري في opd_eservices_link). بيانات مرضى الأولوية تبقى في الشيت.
// الصلاحية: cl_staff أو cl_supervisor أو المدير (opd_cl_role): clList / clAdd / clEdit / clLog.
// cl_priority_add («توثيق مريض أولوية»): clAdd فقط، وما يشوف القائمة.
// الاستيراد من جهاز البيت (carelink_upload.py) بالترويسة x-import-key = OVERDUE_IMPORT_KEY: clKeys / clImport فقط. (20 ديسمبر 2026)
// الإحالة العكسية (27 ديسمبر 2026، بياناتها في جدول opd_cl_reverse المقفل بقرار خالد، مو في الشيت): clRevImport بمفتاح الاستيراد
//   (carelink_reverse.py)، و clRevList / clRevFollow لفريق كير لينك (الموظفة تشوف المسندة لها فقط)، و clRevAssign للمشرفة والمدير فقط.
// غياب عيادات الفرز (28 ديسمبر 2026، جدول opd_cl_triage_ns المقفل): clTriImport بمفتاح الاستيراد (carelink_triage.py)،
//   و clTriList / clTriFollow لفريق كير لينك (الموظفة تشوف المسندة لها فقط)، و clTriAssign للمشرفة والمدير فقط.
// [2026-12-30] طلبات مشرفة كير لينك: clList يشيل من مواعيد مرضى الأولوية سحب الدم والعيادات الافتراضية (عن بعد) والزيارات المنزلية
//   ويعيد حساب «مواعيد متفرقة» بعدها. و clRevEdit / clTriEdit للمشرفة والمدير: تصحيح بيانات الحالة مع سطر في log (قبل وبعد).
// clImportAdaa: مرضى فوق 65 من ملف أداء الأسبوعي (kpis/adaa-calc.js) بجلسة المدير فقط، مرضى بدون مواعيد، المصدر «أداء». (23 ديسمبر 2026)
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const ACTIONS = ["clList", "clAdd", "clEdit", "clLog", "clRevList", "clRevAssign", "clRevFollow", "clRevEdit", "clTriList", "clTriAssign", "clTriFollow", "clTriEdit"];
// مواعيد لا تحتاج توحيداً ولا حضوراً للعيادة (قرار خالد 30-12-2026)
// [2026-12-31] قرار خالد: مواعيد الأشعة (الموجات فوق الصوتية، الماموجرام، الرنين، المقطعية، العادية) لا تدخل في توحيد المواعيد
const SKIP_APPT = /سحب|عين(?:ة|ات)|مختبر|phleb|laborator|\blab\b|blood|عن\s*بعد|افتراض|virtual|tele|منزل|home|[أا]شع[ةه]|radiolog|x-?ray|\bmri\b|رنين|مقطعي|ماموج|mammo|ultrasound|sonar|موجات\s*فوق/i;
function trimPriority(data: Record<string, unknown>) {
  const pts = Array.isArray(data.patients) ? data.patients as Record<string, unknown>[] : [];
  const win = Number(data.splitDays) || 14;
  const today = new Date(Date.now() + 3 * 3600e3).toISOString().slice(0, 10);
  const to = new Date(Date.parse(today + "T00:00:00Z") + win * 864e5).toISOString().slice(0, 10);
  for (const p of pts) {
    const ap = (Array.isArray(p.appts) ? p.appts as Record<string, unknown>[] : []).filter((a) => !SKIP_APPT.test(String(a.clinic ?? "") + " " + String(a.source ?? "")));
    p.appts = ap;
    const near = [...new Set(ap.map((a) => String(a.date ?? "")).filter((d) => d && d <= to))];
    p.splitDays = near.length;
    p.split = near.length >= 2;
  }
}
const PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs";
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

const admin = () => createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
async function script(payload: Record<string, unknown>) {
  const link = await admin().from("opd_eservices_link").select("script_url, secret").eq("id", 1).maybeSingle();
  const url = link.data?.script_url, secret = link.data?.secret;
  if (!url || !secret) return { ok: false, error: "الربط مع سكربت الشيت غير مكتمل" };
  const r = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "text/plain;charset=utf-8" },
    body: JSON.stringify({ ...payload, secret }),
    redirect: "follow",
    signal: AbortSignal.timeout(110000),
  });
  const text = await r.text();
  try { return JSON.parse(text); } catch { return { ok: false, error: "رد غير متوقع من سكربت الشيت (" + r.status + ")" }; }
}

/* ===== الإحالة العكسية (جدول opd_cl_reverse) ===== */
const REV_CONTACT = ["تم التواصل", "لم يرد", "رقم غير صحيح"], REV_YN = ["نعم", "لا"], REV_DAYS = 90;
const clean = (v: unknown, n: number) => String(v ?? "").replace(/\s+/g, " ").trim().slice(0, n);
const dig = (v: unknown) => String(v ?? "").replace(/[٠-٩]/g, (c) => String("٠١٢٣٤٥٦٧٨٩".indexOf(c))).replace(/\D/g, "");
const isoD = (v: unknown) => { const m = String(v ?? "").match(/^(\d{4})-(\d{2})-(\d{2})/); return m ? m[0] : null; };
const mob = (v: unknown) => { let d = dig(v); if (d.startsWith("00966")) d = d.slice(5); else if (d.startsWith("966")) d = d.slice(3); if (/^5\d{8}$/.test(d)) d = "0" + d; return d.slice(0, 15); };
const riyadhToday = () => new Date(Date.now() + 3 * 3600e3).toISOString().slice(0, 10);

async function revImport(file: Record<string, unknown>) {
  const raw = Array.isArray(file.rows) ? file.rows : [];
  if (raw.length > 3000) throw new Error("عدد كبير غير متوقع");
  const rows = raw.map((x: Record<string, unknown>) => ({ id: dig(x?.id), book_day: isoD(x?.bookDay), name: clean(x?.name, 120), nid: dig(x?.nid).slice(0, 10),
    mobile: mob(x?.mobile), from_spec: clean(x?.fromSpec, 80), center: clean(x?.center, 120), appt_date: isoD(x?.date), appt_time: clean(x?.time, 20),
    appt_status: clean(x?.status, 30) })).filter((x) => x.id && x.name);
  const db = admin(), seen = new Map<string, Record<string, unknown>>();
  rows.forEach((r) => seen.set(r.id, r));
  const all = [...seen.values()];
  const have = new Map<string, Record<string, unknown>>();
  for (let i = 0; i < all.length; i += 500) {
    const q = await db.from("opd_cl_reverse").select("id, appt_date, appt_time, appt_status").in("id", all.slice(i, i + 500).map((r) => r.id as string));
    if (q.error) throw new Error(q.error.message);
    (q.data ?? []).forEach((r) => have.set(r.id, r));
  }
  const now = new Date().toISOString();
  const fresh = all.filter((r) => !have.has(r.id as string)).map((r) => ({ ...r, loaded_at: now }));
  if (fresh.length) { const ins = await db.from("opd_cl_reverse").insert(fresh); if (ins.error) throw new Error(ins.error.message); }
  let updated = 0;
  for (const r of all) {
    const e = have.get(r.id as string);
    if (!e || (e.appt_date === r.appt_date && (e.appt_time ?? "") === r.appt_time && (e.appt_status ?? "") === r.appt_status)) continue;
    const u = await db.from("opd_cl_reverse").update({ appt_date: r.appt_date, appt_time: r.appt_time, appt_status: r.appt_status, loaded_at: now }).eq("id", r.id as string);
    if (u.error) throw new Error(u.error.message);
    updated++;
  }
  return { added: fresh.length, updated, at: now };
}

async function revList(role: string, me: string) {
  const db = admin(), from = new Date(Date.parse(riyadhToday() + "T00:00:00Z") - REV_DAYS * 864e5).toISOString().slice(0, 10);
  let q = db.from("opd_cl_reverse").select("*").gte("book_day", from).order("book_day", { ascending: false }).limit(3000);
  if (role === "staff") q = q.eq("assignee", me);
  const r = await q;
  if (r.error) throw new Error(r.error.message);
  const rows = (r.data ?? []).map((x) => ({ id: x.id, bookDay: x.book_day ?? "", name: x.name, nid: x.nid ?? "", mobile: x.mobile ?? "", fromSpec: x.from_spec ?? "",
    doctor: "", center: x.center ?? "", date: x.appt_date ?? "", time: x.appt_time ?? "", status: x.appt_status ?? "", assignee: x.assignee ?? "",
    contact: x.contact ?? "", plan: x.plan ?? "", back: x.back ?? "", note: x.note ?? "", at: x.followed_at ?? "", by: x.followed_by ?? "" }));
  const done = (x: { contact: string; plan: string; back: string }) => x.contact === "تم التواصل" && x.plan === "نعم" && x.back === "نعم";
  rows.sort((a, b) => (done(a) !== done(b) ? (done(a) ? 1 : -1) : a.bookDay < b.bookDay ? 1 : a.bookDay > b.bookDay ? -1 : 0));
  const out: Record<string, unknown> = { at: new Date().toISOString(), contacts: REV_CONTACT, yn: REV_YN, days: REV_DAYS, rows, role, me };
  if (role !== "staff") out.team = await clTeam(db);
  return out;
}

// فريق كير لينك للتوزيع: من عنده cl_staff أو cl_supervisor
async function clTeam(db: ReturnType<typeof admin>) {
  const r = await db.rpc("opd_cl_team_names");
  if (r.error) throw new Error(r.error.message);
  return (r.data ?? []) as string[];
}

async function revAssign(body: Record<string, unknown>, me: string) {
  const ids = (Array.isArray(body.ids) ? body.ids : []).map(dig).filter(Boolean).slice(0, 1000);
  const who = clean(body.assignee, 80);
  if (!ids.length) throw new Error("اختر حالة واحدة على الأقل");
  const db = admin(), r = await db.from("opd_cl_reverse").select("id, log").in("id", ids);
  if (r.error) throw new Error(r.error.message);
  const at = new Date().toISOString();
  for (const x of r.data ?? []) {
    const log = [...((x.log as unknown[]) ?? []), { at, by: me, assign: who || null }];
    const u = await db.from("opd_cl_reverse").update({ assignee: who || null, log }).eq("id", x.id);
    if (u.error) throw new Error(u.error.message);
  }
  return { assigned: (r.data ?? []).length };
}

async function revFollow(body: Record<string, unknown>, role: string, me: string) {
  const id = dig(body.id), contact = clean(body.contact, 30), note = clean(body.note, 500);
  let plan: string | null = clean(body.plan, 10), back: string | null = clean(body.back, 10);
  if (!REV_CONTACT.includes(contact)) throw new Error("اختر نتيجة التواصل");
  if (contact === "تم التواصل") { if (!REV_YN.includes(plan) || !REV_YN.includes(back)) throw new Error("حدد شرح الخطة وتعليمات العودة"); }
  else { plan = null; back = null; }
  const db = admin(), r = await db.from("opd_cl_reverse").select("id, assignee, log").eq("id", id).maybeSingle();
  if (r.error) throw new Error(r.error.message);
  if (!r.data) throw new Error("الحالة غير موجودة، حدّث الصفحة");
  if (role === "staff" && r.data.assignee !== me) throw new Error("الحالة ليست مسندة إليك");
  const at = new Date().toISOString();
  const log = [...((r.data.log as unknown[]) ?? []), { at, by: me, contact, plan, back, note }];
  const u = await db.from("opd_cl_reverse").update({ contact, plan, back, note: note || null, followed_at: at, followed_by: me, log }).eq("id", id);
  if (u.error) throw new Error(u.error.message);
  return { id };
}

// تصحيح بيانات حالة (المشرفة والمدير): الحقول المسموحة فقط، وسطر في log بالقيم قبل وبعد
const EDIT_FIELDS: Record<string, Record<string, [string, number]>> = {
  opd_cl_reverse: { name: ["name", 120], nid: ["nid", 10], mobile: ["mobile", 15], fromSpec: ["from_spec", 80], center: ["center", 120], date: ["appt_date", 10], time: ["appt_time", 20] },
  opd_cl_triage_ns: { name: ["name", 120], nid: ["nid", 10], mobile: ["mobile", 15], clinic: ["clinic", 120], doctor: ["doctor", 120], date: ["appt_date", 10], time: ["appt_time", 20] },
};
async function caseEdit(table: string, body: Record<string, unknown>, me: string) {
  const id = dig(body.id), F = EDIT_FIELDS[table];
  const db = admin(), r = await db.from(table).select("*").eq("id", id).maybeSingle();
  if (r.error) throw new Error(r.error.message);
  if (!r.data) throw new Error("الحالة غير موجودة، حدّث الصفحة");
  const upd: Record<string, unknown> = {}, diff: Record<string, unknown> = {};
  for (const [k, [col, n]] of Object.entries(F)) {
    if (!(k in body)) continue;
    let v: string | null = k === "nid" ? dig(body[k]).slice(0, 10) : k === "mobile" ? mob(body[k]) : k === "date" ? isoD(body[k]) : clean(body[k], n);
    if (k === "name" && (!v || v.length < 3)) throw new Error("اكتب اسم المريض");
    if (k === "date" && body[k] && !v) throw new Error("التاريخ غير صحيح");
    if (v === "") v = null;
    const old = (r.data as Record<string, unknown>)[col] ?? null;
    if ((old ?? "") === (v ?? "")) continue;
    upd[col] = v; diff[k] = [old, v];
  }
  if (!Object.keys(upd).length) return { id, changed: 0 };
  upd.log = [...(((r.data as Record<string, unknown>).log as unknown[]) ?? []), { at: new Date().toISOString(), by: me, edit: diff }];
  const u = await db.from(table).update(upd).eq("id", id);
  if (u.error) throw new Error(u.error.message);
  return { id, changed: Object.keys(diff).length };
}

/* ===== غياب عيادات الفرز (جدول opd_cl_triage_ns) ===== */
const TRI_DAYS = 60;
async function triImport(file: Record<string, unknown>) {
  const raw = Array.isArray(file.rows) ? file.rows : [];
  if (raw.length > 3000) throw new Error("عدد كبير غير متوقع");
  const seen = new Map<string, Record<string, unknown>>();
  raw.map((x: Record<string, unknown>) => ({ id: dig(x?.id), appt_date: isoD(x?.date), appt_time: clean(x?.time, 20), clinic: clean(x?.clinic, 120),
    doctor: clean(x?.doctor, 120), name: clean(x?.name, 120), nid: dig(x?.nid).slice(0, 10), mobile: mob(x?.mobile) }))
    .filter((x) => x.id && x.name && x.appt_date).forEach((r) => seen.set(r.id, r));
  const all = [...seen.values()], db = admin(), have = new Set<string>();
  for (let i = 0; i < all.length; i += 500) {
    const q = await db.from("opd_cl_triage_ns").select("id").in("id", all.slice(i, i + 500).map((r) => r.id as string));
    if (q.error) throw new Error(q.error.message);
    (q.data ?? []).forEach((r) => have.add(r.id));
  }
  const now = new Date().toISOString();
  const fresh = all.filter((r) => !have.has(r.id as string)).map((r) => ({ ...r, loaded_at: now }));
  for (let i = 0; i < fresh.length; i += 500) { const ins = await db.from("opd_cl_triage_ns").insert(fresh.slice(i, i + 500)); if (ins.error) throw new Error(ins.error.message); }
  return { added: fresh.length, existing: have.size, at: now };
}

async function triList(role: string, me: string) {
  const db = admin(), from = new Date(Date.parse(riyadhToday() + "T00:00:00Z") - TRI_DAYS * 864e5).toISOString().slice(0, 10);
  let q = db.from("opd_cl_triage_ns").select("*").gte("appt_date", from).order("appt_date", { ascending: false }).limit(3000);
  if (role === "staff") q = q.eq("assignee", me);
  const r = await q;
  if (r.error) throw new Error(r.error.message);
  const rows = (r.data ?? []).map((x) => ({ id: x.id, date: x.appt_date ?? "", time: x.appt_time ?? "", clinic: x.clinic ?? "", doctor: x.doctor ?? "", name: x.name,
    nid: x.nid ?? "", mobile: x.mobile ?? "", assignee: x.assignee ?? "", contact: x.contact ?? "", wants: x.wants ?? "", note: x.note ?? "", at: x.followed_at ?? "", by: x.followed_by ?? "" }));
  const out: Record<string, unknown> = { at: new Date().toISOString(), contacts: REV_CONTACT, yn: REV_YN, days: TRI_DAYS, rows, role, me };
  if (role !== "staff") out.team = await clTeam(db);
  return out;
}

async function triAssign(body: Record<string, unknown>, me: string) {
  const ids = (Array.isArray(body.ids) ? body.ids : []).map(dig).filter(Boolean).slice(0, 1000);
  const who = clean(body.assignee, 80);
  if (!ids.length) throw new Error("اختر حالة واحدة على الأقل");
  const db = admin(), r = await db.from("opd_cl_triage_ns").select("id, log").in("id", ids);
  if (r.error) throw new Error(r.error.message);
  const at = new Date().toISOString();
  for (const x of r.data ?? []) {
    const u = await db.from("opd_cl_triage_ns").update({ assignee: who || null, log: [...((x.log as unknown[]) ?? []), { at, by: me, assign: who || null }] }).eq("id", x.id);
    if (u.error) throw new Error(u.error.message);
  }
  return { assigned: (r.data ?? []).length };
}

async function triFollow(body: Record<string, unknown>, role: string, me: string) {
  const id = dig(body.id), contact = clean(body.contact, 30), note = clean(body.note, 500);
  let wants: string | null = clean(body.wants, 10);
  if (!REV_CONTACT.includes(contact)) throw new Error("اختر نتيجة التواصل");
  if (contact === "تم التواصل") { if (!REV_YN.includes(wants)) throw new Error("حدد هل يرغب في موعد جديد"); } else wants = null;
  const db = admin(), r = await db.from("opd_cl_triage_ns").select("id, assignee, log").eq("id", id).maybeSingle();
  if (r.error) throw new Error(r.error.message);
  if (!r.data) throw new Error("الحالة غير موجودة، حدّث الصفحة");
  if (role === "staff" && r.data.assignee !== me) throw new Error("الحالة ليست مسندة إليك");
  const at = new Date().toISOString();
  const log = [...((r.data.log as unknown[]) ?? []), { at, by: me, contact, wants, note }];
  const u = await db.from("opd_cl_triage_ns").update({ contact, wants, note: note || null, followed_at: at, followed_by: me, log }).eq("id", id);
  if (u.error) throw new Error(u.error.message);
  return { id };
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  const importKey = req.headers.get("x-import-key");
  if (importKey) {
    const expected = Deno.env.get("OVERDUE_IMPORT_KEY") ?? "";
    if (expected.length < 32 || importKey !== expected) return json({ ok: false, error: "invalid_key" }, 401);
    let b: Record<string, unknown> = {};
    try { b = await req.json(); } catch { b = {}; }
    if (b.action !== "clKeys" && b.action !== "clImport" && b.action !== "clRevImport" && b.action !== "clTriImport") return json({ ok: false, error: "import_only" }, 403);
    if (b.action === "clTriImport") {
      try {
        const d = await triImport((b.file as Record<string, unknown>) ?? {});
        await admin().from("opd_audit_log").insert({ action: "carelink_triage_import", detail: d });
        return json({ ok: true, data: d });
      } catch (e) {
        return json({ ok: false, error: String((e as Error)?.message ?? e) }, 400);
      }
    }
    if (b.action === "clRevImport") {
      try {
        const d = await revImport((b.file as Record<string, unknown>) ?? {});
        await admin().from("opd_audit_log").insert({ action: "carelink_reverse_import", detail: d });
        return json({ ok: true, data: d });
      } catch (e) {
        return json({ ok: false, error: String((e as Error)?.message ?? e) }, 400);
      }
    }
    try {
      const out = await script({ action: b.action, file: b.file, actor: "المهمة المسائية" });
      if (out?.ok && b.action === "clImport") {
        const d = out.data ?? {};
        await admin().from("opd_audit_log").insert({ action: "carelink_import", detail: { added: d.added, appts: d.appts, loaded: d.loaded } });
      }
      return json(out, out?.ok ? 200 : 502);
    } catch (e) {
      return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
    }
  }
  const auth = req.headers.get("Authorization") ?? "";
  if (!auth.startsWith("Bearer ")) return json({ ok: false, error: "not_signed_in" }, 401);

  const sb = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_ANON_KEY") ?? PUBLIC_KEY, {
    global: { headers: { Authorization: auth } },
    auth: { persistSession: false },
  });
  let body: Record<string, unknown> = {};
  try { body = await req.json(); } catch { body = {}; }
  const action = String(body.action);
  if (action === "clImportAdaa") {
    if ((await sb.rpc("opd_kpi_is_admin")).data !== true) return json({ ok: false, error: "not_authorized" }, 403);
    const raw = Array.isArray(body.patients) ? body.patients : [];
    if (raw.length > 5000) return json({ ok: false, error: "عدد كبير غير متوقع" }, 400);
    const patients = raw.map((p: Record<string, unknown>) => ({ nid: String(p?.nid ?? "").replace(/\D/g, ""), name: String(p?.name ?? "").slice(0, 120), mobile: String(p?.mobile ?? "").replace(/\D/g, "").slice(0, 10), dob: String(p?.dob ?? "").slice(0, 10) }))
      .filter((p) => /^[12]\d{9}$/.test(p.nid) && p.name);
    try {
      const out = await script({ action: "clImport", file: { source: "أداء", patients, appts: [], removed: [] }, actor: "مهمة أداء الأسبوعية" });
      if (out?.ok) { const d = out.data ?? {}; await admin().from("opd_audit_log").insert({ action: "carelink_import_adaa", detail: { sent: patients.length, added: d.added, tagged: d.tagged } }); }
      return json(out, out?.ok ? 200 : 502);
    } catch (e) {
      return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
    }
  }
  if (!ACTIONS.includes(action)) return json({ ok: false, error: "unknown_action" }, 400);

  const role = (await sb.rpc("opd_cl_role")).data;
  const addOnly = !role && (await sb.rpc("opd_has_perm", { p: "cl_priority_add" })).data === true;
  if (!role && !(addOnly && action === "clAdd")) return json({ ok: false, error: "not_authorized" }, 403);

  const who = await sb.auth.getUser();
  const uid = who.data.user?.id;
  if (!uid) return json({ ok: false, error: "not_signed_in" }, 401);
  const mem = await sb.rpc("opd_my_full_name");
  const actor = String(mem.data ?? "").trim() || String(who.data.user?.email ?? "");
  if (action.startsWith("clRev") || action.startsWith("clTri")) {
    if ((action === "clRevAssign" || action === "clTriAssign" || action === "clRevEdit" || action === "clTriEdit") && role !== "supervisor" && role !== "admin") return json({ ok: false, error: "not_authorized" }, 403);
    try {
      if (action === "clRevList") return json({ ok: true, data: await revList(String(role), actor) });
      if (action === "clRevAssign") return json({ ok: true, data: await revAssign(body, actor) });
      if (action === "clRevFollow") return json({ ok: true, data: await revFollow(body, String(role), actor) });
      if (action === "clRevEdit") return json({ ok: true, data: await caseEdit("opd_cl_reverse", body, actor) });
      if (action === "clTriEdit") return json({ ok: true, data: await caseEdit("opd_cl_triage_ns", body, actor) });
      if (action === "clTriList") return json({ ok: true, data: await triList(String(role), actor) });
      if (action === "clTriAssign") return json({ ok: true, data: await triAssign(body, actor) });
      return json({ ok: true, data: await triFollow(body, String(role), actor) });
    } catch (e) {
      return json({ ok: false, error: String((e as Error)?.message ?? e) }, 400);
    }
  }
  try {
    // الحقول المسموحة فقط من المتصفح
    const pick = (k: string) => body[k];
    const out = await script({ action, actor, ref: pick("ref"), name: pick("name"), nid: pick("nid"), mobile: pick("mobile"), fileNo: pick("fileNo"), dob: pick("dob"),
      city: pick("city"), note: pick("note"), cats: pick("cats"), status: pick("status"), type: pick("type"), details: pick("details"), date: pick("date") });
    if (out && out.ok && out.data) { out.data.role = role; if (action === "clList") trimPriority(out.data); }
    return json(out);
  } catch (e) {
    return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
  }
});

