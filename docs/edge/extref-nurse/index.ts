// extref-nurse: خطاب الرفض لصفحة التمريض (رابط مؤقت دقيقتين) + أرشفة الخطابات لدرايف العيادات
// action=file: رمز التمريض + رقم الطلب → رابط موقّع مؤقت (التحقق والحد داخل opd_extref_nurse_file)
// action=archive_pull / archive_done: يستدعيها سكربت التمريض في حساب جوجل العيادات بتوكن هوية جوجل
//   (بدون أي مفتاح سري محفوظ في السكربت). المستحق = شهر من آخر التاريخين (الرفع أو الموعد).
import { createClient } from "npm:@supabase/supabase-js@2.57.0";

const CORS = {
  "Access-Control-Allow-Origin": "*",
  "Access-Control-Allow-Headers": "authorization, x-client-info, apikey, content-type",
  "Access-Control-Allow-Methods": "POST, OPTIONS",
};
const ARCHIVE_EMAILS = ["alrass.opd1@gmail.com", "krm3300@gmail.com"];
const BUCKET = "extref-letters";
const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, { auth: { persistSession: false } });
const out = (o: unknown, s = 200) => new Response(JSON.stringify(o), { status: s, headers: { ...CORS, "Content-Type": "application/json" } });

async function googleEmail(token: string): Promise<string | null> {
  if (!token) return null;
  const r = await fetch("https://oauth2.googleapis.com/tokeninfo?id_token=" + encodeURIComponent(token));
  if (!r.ok) return null;
  const j = await r.json();
  if (j.email_verified !== "true" && j.email_verified !== true) return null;
  if (Number(j.exp || 0) * 1000 < Date.now()) return null;
  return String(j.email || "").toLowerCase();
}

function b64(buf: ArrayBuffer): string {
  const bytes = new Uint8Array(buf); let s = "";
  for (let i = 0; i < bytes.length; i += 0x8000) s += String.fromCharCode(...bytes.subarray(i, i + 0x8000));
  return btoa(s);
}

Deno.serve(async (req) => {
  if (req.method === "OPTIONS") return new Response("ok", { headers: CORS });
  if (req.method !== "POST") return out({ error: "METHOD" }, 405);
  let p: Record<string, unknown> = {};
  try { p = await req.json(); } catch { return out({ error: "BAD" }, 400); }
  const action = String(p.action || "");

  if (action === "file") {
    const id = Number(p.id);
    if (!Number.isFinite(id)) return out({ error: "BAD" }, 400);
    const { data, error } = await db.rpc("opd_extref_nurse_file", { p_code: String(p.code || ""), p_device: String(p.device || ""), p_id: id });
    if (error) return out({ error: "SERVER" }, 500);
    if (data?.error) return out({ error: data.error });
    const s = await db.storage.from(BUCKET).createSignedUrl(data.path, 120);
    if (s.error || !s.data?.signedUrl) return out({ error: "NO_FILE" });
    return out({ url: s.data.signedUrl, name: data.name || "" });
  }

  if (action === "archive_pull" || action === "archive_done") {
    const email = await googleEmail(String(p.id_token || ""));
    if (!email || !ARCHIVE_EMAILS.includes(email)) return out({ error: "not_authorized" }, 403);
    if (action === "archive_pull") {
      const { data, error } = await db.rpc("opd_extref_archive_due", { p_limit: 10 });
      if (error) return out({ error: "SERVER" }, 500);
      const items = [];
      for (const r of data || []) {
        const f = await db.storage.from(BUCKET).download(r.path);
        if (f.error || !f.data) continue;
        items.push({ id: r.id, name: r.name || r.path.split("/").pop(), mime: f.data.type || "application/pdf",
          patient: r.patient, file_no: r.file_no, ref_date: r.ref_date, b64: b64(await f.data.arrayBuffer()) });
      }
      const { data: left } = await db.rpc("opd_extref_archive_leftovers", { p_limit: 50 });
      if (Array.isArray(left) && left.length) await db.storage.from(BUCKET).remove(left.map(String));
      return out({ items });
    }
    const done = Array.isArray(p.items) ? p.items as { id: number; drive_id: string }[] : [];
    let n = 0;
    for (const it of done.slice(0, 20)) {
      if (!it || !Number.isFinite(Number(it.id)) || !it.drive_id) continue;
      const { data: path, error } = await db.rpc("opd_extref_archive_mark", { p_id: Number(it.id), p_drive_id: String(it.drive_id) });
      if (!error && path) { const rm = await db.storage.from(BUCKET).remove([String(path)]); if (!rm.error) n++; }
    }
    // إكمال حذف أي خطاب مؤرشف بقي ملفه في المخزن
    const { data: left } = await db.rpc("opd_extref_archive_leftovers", { p_limit: 50 });
    let cleaned = 0;
    if (Array.isArray(left) && left.length) { const rm = await db.storage.from(BUCKET).remove(left.map(String)); if (!rm.error) cleaned = left.length; }
    return out({ archived: n, cleaned });
  }
  return out({ error: "ACTION" }, 400);
});
