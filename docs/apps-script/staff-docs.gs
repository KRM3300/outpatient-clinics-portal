/* مستندات الموظفين – المنصة (مشروع Apps Script مستقل في حساب العيادات) — 8 ديسمبر 2026
   يحفظ ملفات PDF اللي يرفعها الموظفون من المنصة في درايف العيادات، داخل مجلد «مستندات الموظفين – العيادات الخارجية»،
   ومجلد فرعي لكل نوع مستند. المنصة ما تحفظ الملف، فقط معرّفه في الدرايف.
   مشروع مستقل عن سكربت الشيت عشان صلاحية الدرايف ما تأثر على مشغلات الشيت.
   الصلاحية: drive.file (الملفات والمجلدات اللي ينشئها السكربت فقط)، عبر خدمة Drive المتقدمة v3.
   يُستدعى من دالة Supabase «staffdocs» فقط. السر: أول استدعاء docInit يحفظ السر المرسل من القاعدة (لمرة وحدة)،
   وبعدها كل استدعاء لازم يحمل نفس السر. */

var DOCS = { ROOT: 'مستندات الموظفين – العيادات الخارجية', PROP_ROOT: 'DOCS_ROOT_ID', PROP_SECRET: 'DOCS_SECRET', MAX: 10 * 1024 * 1024 };

function doPost(e) {
  var out = function (o) { return ContentService.createTextOutput(JSON.stringify(o)).setMimeType(ContentService.MimeType.JSON); };
  var req = {};
  try { req = JSON.parse((e && e.postData && e.postData.contents) || '{}'); } catch (err) { req = {}; }
  var props = PropertiesService.getScriptProperties();
  var secret = props.getProperty(DOCS.PROP_SECRET);
  try {
    if (req.action === 'docInit') {
      if (secret) return out({ ok: secret === String(req.secret || ''), data: { ready: true } });
      if (String(req.secret || '').length < 32) return out({ ok: false, error: 'bad_secret' });
      props.setProperty(DOCS.PROP_SECRET, String(req.secret));
      return out({ ok: true, data: { ready: true, folder: docsUrl_(docsRoot_()) } });
    }
    if (!secret || String(req.secret || '') !== secret) return out({ ok: false, error: 'unauthorized' });
    if (req.action === 'docUpload') return out({ ok: true, data: docUpload_(req) });
    if (req.action === 'docTrash') return out({ ok: true, data: docTrash_(req) });
    return out({ ok: false, error: 'unknown_action' });
  } catch (err) {
    console.log('doc ' + req.action + ': ' + (err && err.stack || err));
    return out({ ok: false, error: String(err && err.message || err) });
  }
}

function docsClean_(s, n) { return String(s || '').replace(/[\\/:*?"<>|\u0000-\u001f]/g, ' ').replace(/\s+/g, ' ').trim().slice(0, n); }

var DOCS_FOLDER_ = 'application/vnd.google-apps.folder';
function docsUrl_(id) { return 'https://drive.google.com/drive/folders/' + id; }
function docsQ_(s) { return String(s).replace(/\\/g, '\\\\').replace(/'/g, "\\'"); }

/* خدمة Drive المتقدمة (v3) لأنها تشتغل بصلاحية drive.file، بعكس DriveApp اللي يطلب الدرايف كامل */
function docsRoot_() {
  var props = PropertiesService.getScriptProperties();
  var id = props.getProperty(DOCS.PROP_ROOT);
  if (id) { try { var f = Drive.Files.get(id, { fields: 'id,trashed' }); if (!f.trashed) return id; } catch (e) {} }
  var root = Drive.Files.create({ name: DOCS.ROOT, mimeType: DOCS_FOLDER_ }, null, { fields: 'id' });
  props.setProperty(DOCS.PROP_ROOT, root.id);
  return root.id;
}

function docsSub_(rootId, name) {
  var q = "'" + rootId + "' in parents and name = '" + docsQ_(name) + "' and mimeType = '" + DOCS_FOLDER_ + "' and trashed = false";
  var r = Drive.Files.list({ q: q, fields: 'files(id)', pageSize: 1 });
  if (r.files && r.files.length) return r.files[0].id;
  return Drive.Files.create({ name: name, mimeType: DOCS_FOLDER_, parents: [rootId] }, null, { fields: 'id' }).id;
}

function docUpload_(req) {
  var bytes = Utilities.base64Decode(String(req.b64 || ''));
  if (!bytes.length || bytes.length > DOCS.MAX) throw new Error('حجم الملف لازم يكون أقل من 10 ميجا');
  if (String.fromCharCode(bytes[0], bytes[1], bytes[2], bytes[3]) !== '%PDF') throw new Error('الملف لازم يكون PDF');
  var name = docsClean_(req.name, 150) || 'مستند';
  if (!/\.pdf$/i.test(name)) name += '.pdf';
  var folderId = docsSub_(docsRoot_(), docsClean_(req.folder, 80) || 'أخرى');
  var file = Drive.Files.create({ name: name, mimeType: 'application/pdf', parents: [folderId] },
    Utilities.newBlob(bytes, 'application/pdf', name), { fields: 'id,name,size' });
  return { id: file.id, name: file.name, size: Number(file.size || bytes.length) };
}

/* الحذف لسلة الدرايف (يرجع خلال 30 يوم)، ولملفات مجلد المستندات فقط */
function docTrash_(req) {
  var id = String(req.id || '');
  var rootId = docsRoot_(), ok = false;
  var f = Drive.Files.get(id, { fields: 'id,parents' });
  (f.parents || []).forEach(function (p) {
    if (p === rootId) ok = true;
    else { try { var pp = Drive.Files.get(p, { fields: 'parents' }); if ((pp.parents || []).indexOf(rootId) >= 0) ok = true; } catch (e) {} }
  });
  if (!ok) throw new Error('الملف خارج مجلد المستندات');
  Drive.Files.update({ trashed: true }, id);
  return { trashed: true };
}

/* تشغيل مرة وحدة من المحرر لمنح الصلاحية وإنشاء المجلد */
function docsSetup() {
  console.log('مجلد المستندات: ' + docsUrl_(docsRoot_()));
}
