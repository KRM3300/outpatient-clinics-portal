// دالة Supabase الوسيطة «overdue»: «مواعيد تحتاج حجز» في صفحة المهام ← سكربت شيت OPD Services Responses (قسم المواعيد في OpsCoord.gs)
// نفس ربط «eservices» (رابط السكربت والمفتاح السري في opd_eservices_link).
// - overdue_book: يشوف الحالات وينفّذ (تم التقديم / تعذر) · overdue_supervise: يشوف الكل + الأعداد · المدير: الكل + الاستيراد
// - الاستيراد اليومي من سكربت جهاز البيت (overdue_upload.py) بالترويسة x-import-key = سر الدالة OVERDUE_IMPORT_KEY؛ المفتاح يسمح بالاستيراد فقط.
// - بيانات المرضى تبقى في شيت «مواعيد تحتاج حجز» ولا تُخزَّن في Supabase. سجل التدقيق: أعداد الاستيراد ورقم الموعد فقط.
import { createClient } from "jsr:@supabase/supabase-js@2";

const cors = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const json = (o: unknown, status = 200) =>
  new Response(JSON.stringify(o), { status, headers: { ...cors, "Content-Type": "application/json" } });
const ACTIONS = ["ovdMe", "ovdImport", "ovdList", "ovdCounts", "ovdStats", "ovdDone", "ovdFail", "ovdBack"];
const PUBLIC_KEY = "sb_publishable_f3IjPvIbMruO9jGb4SmT7Q_NOqgEbXs";
function serviceKey(): string {
  try {
    const keys = JSON.parse(Deno.env.get("SUPABASE_SECRET_KEYS") ?? "{}");
    const k = keys.default ?? Object.values(keys)[0];
    if (k) return String(k);
  } catch { /* تجاهل */ }
  return Deno.env.get("SUPABASE_SERVICE_ROLE_KEY") ?? "";
}

async function script(payload: Record<string, unknown>) {
  const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
  const link = await admin.from("opd_eservices_link").select("script_url, secret").eq("id", 1).maybeSingle();
  const url = link.data?.script_url, secret = link.data?.secret;
  if (!url || !secret) return { ok: false, error: "الربط مع سكربت الشيت غير مكتمل" };
  const r = await fetch(url, {
    method: "POST",
    headers: { "Content-Type": "text/plain;charset=utf-8" },
    body: JSON.stringify({ ...payload, secret }),
    redirect: "follow",
    signal: AbortSignal.timeout(55000),
  });
  const text = await r.text();
  try { return JSON.parse(text); } catch { return { ok: false, error: "رد غير متوقع من سكربت الشيت (" + r.status + ")" }; }
}

// [2026-12-08] مزامنة المهام: كل موعد «مفتوح» = مهمة لمحمد الوقيت باسم المدير، والمقفل تنقفل مهمته.
// يمر للقاعدة: رقم الموعد والعيادة والتواريخ والأولوية فقط (بدون اسم أو هوية أو جوال).
async function syncTasks(closed: Record<string, string> = {}) {
  try {
    const out = await script({ action: "ovdList", actor: "مزامنة المهام", admin: true });
    if (!out || !out.ok || !out.data) return;
    const open = (out.data.rows ?? []).filter((r: Record<string, string>) => r.status === "مفتوح")
      .map((r: Record<string, string>) => ({ mid: String(r.mid), clinic: r.clinic, appt: r.appt, due: r.due, priority: r.priority }));
    const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
    await admin.rpc("opd_ovd_task_sync", { p_open: open, p_closed: closed });
  } catch (_e) { /* المزامنة ما توقف الإجراء الأساسي */ }
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: cors });
  if (req.method !== "POST") return json({ ok: false, error: "method" }, 405);
  // استيراد سكربت جهاز البيت: مفتاح الاستيراد فقط، ولا يسمح بأي إجراء آخر
  const importKey = req.headers.get("x-import-key");
  if (importKey) {
    const expected = Deno.env.get("OVERDUE_IMPORT_KEY") ?? "";
    if (expected.length < 32 || importKey !== expected) return json({ ok: false, error: "invalid_key" }, 401);
    let b: Record<string, unknown> = {};
    try { b = await req.json(); } catch { b = {}; }
    if (b.action !== "ovdImport") return json({ ok: false, error: "import_only" }, 403);
    try {
      const out = await script({ action: "ovdImport", file: b.file, actor: "المهمة المسائية", admin: true });
      if (out && out.ok && out.data) {
        const d = out.data;
        const admin = createClient(Deno.env.get("SUPABASE_URL")!, serviceKey(), { auth: { persistSession: false } });
        await admin.from("opd_audit_log").insert({ action: "overdue_import",
          detail: { added: d.added, updated: d.updated, closed: d.closed, date: String(d.date ?? "").slice(0, 10), source: "script" } });
      }
      if (out && out.ok) await syncTasks();
      return json(out, out && out.ok ? 200 : 502);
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
  if (!ACTIONS.includes(action)) return json({ ok: false, error: "unknown_action" }, 400);

  const has = async (p: string) => (await sb.rpc("opd_has_perm", { p })).data === true;
  const [book, sup, isAdmin] = await Promise.all([
    has("overdue_book"), has("overdue_supervise"), sb.rpc("opd_kpi_is_admin").then((r) => r.data === true),
  ]);
  if (!isAdmin && !book && !sup) return json({ ok: false, error: "not_authorized" }, 403);
  if ((action === "ovdImport" || action === "ovdBack") && !isAdmin) return json({ ok: false, error: "not_authorized" }, 403);
  if ((action === "ovdDone" || action === "ovdFail") && !isAdmin && !book && !sup) return json({ ok: false, error: "not_authorized" }, 403);

  const who = await sb.auth.getUser();
  if (!who.data.user?.id) return json({ ok: false, error: "not_signed_in" }, 401);
  const mem = await sb.rpc("opd_my_full_name");
  const actor = String(mem.data ?? "").trim() || String(who.data.user?.email ?? "");
  if (action === "ovdMe") return json({ ok: true, data: { book: book || isAdmin, supervise: sup || isAdmin, admin: isAdmin, name: actor } });

  try {
    const out = await script({ action, file: body.file, mid: body.mid, new_appt: body.new_appt, reason: body.reason, from: body.from, to: body.to, nomsg: isAdmin && body.nomsg === true, actor, admin: isAdmin });
    if (out && out.ok && out.data && action === "ovdBack") {
      const s = await sb.rpc("opd_overdue_audit", { p_action: "overdue_back", p_detail: { mid: String(body.mid ?? "") } });
      if (s.error) console.log("audit: " + s.error.message);
    }
    if (out && out.ok && out.data && (action === "ovdImport" || action === "ovdDone" || action === "ovdFail")) {
      const d = out.data;
      await sb.rpc("opd_overdue_audit", {
        p_action: action === "ovdImport" ? "overdue_import" : action === "ovdDone" ? "overdue_done" : "overdue_fail",
        p_detail: action === "ovdImport" ? { added: d.added, updated: d.updated, closed: d.closed, date: d.date } : { mid: String(body.mid ?? "") },
      });
      const mid = String(body.mid ?? "");
      const note = action === "ovdDone" ? "تم تقديم الموعد" + (body.new_appt ? " إلى " + String(body.new_appt) : "") + " (" + actor + ")."
        : action === "ovdFail" ? "تعذر تقديم الموعد: " + String(body.reason ?? "") + " (" + actor + ")." : "";
      await syncTasks(mid && note ? { [mid]: note } : {});
    }
    return json(out);
  } catch (e) {
    return json({ ok: false, error: "تعذر الوصول لسكربت الشيت: " + String((e as Error)?.message ?? e) }, 502);
  }
});
