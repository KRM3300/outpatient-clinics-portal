/* زر «تحديث من Vida» — يشتغل داخل Vida (جهاز المستشفى) كرابط مفضلة.
   يفتح صفحة مطابقة الجداول، ياخذ منها أرقام أطباء الجدول الأسبوعي والفترة، ويرجع لها جلساتهم من Vida.
   بيانات جداول فقط (التاريخ، العيادة، الوقت، عدد المواعيد)، ولا يقرأ أي بيانات مرضى. */
(function () {
  var PORTAL = "https://krm3300.github.io", PAGE = PORTAL + "/outpatient-clinics-portal/schedule-check/?sync=1";
  if (location.hostname !== "apphisw1vi.moh.gov.sa") { alert("هذا الزر يشتغل داخل Vida فقط، على جهاز المستشفى."); return; }
  if (!window.__VSH) {
    window.__VSH = {};
    var o = XMLHttpRequest.prototype.setRequestHeader;
    XMLHttpRequest.prototype.setRequestHeader = function (k, v) { if (/^(authorization|x-)/i.test(k)) window.__VSH[k] = v; return o.apply(this, arguments); };
  }
  if (!window.__VSH.Authorization && !window.__VSH.authorization) {
    alert("اضغط أي زر View في Vida مرة وحدة، وبعدها اضغط «تحديث من Vida» مرة ثانية.");
    return;
  }
  if (window.__VSRUN) { alert("التحديث شغّال، انتظر لين يخلص."); return; }
  var H = Object.assign({ "Content-Type": "application/json", Accept: "application/json" }, window.__VSH);
  var api = "/csi-api/";
  var post = function (path, body) {
    return fetch(api + path, { method: "POST", headers: H, body: JSON.stringify(body) }).then(function (r) {
      if (r.status === 401) throw new Error("انتهت جلسة Vida: اضغط أي زر View ثم أعد التحديث.");
      if (r.status === 204) return null;
      if (!r.ok) throw new Error("Vida " + r.status);
      return r.text().then(function (t) { return t ? JSON.parse(t) : null; });
    });
  };
  var w = window.open(PAGE, "vidasync");
  if (!w) { alert("المتصفح منع فتح الصفحة. اسمح بالنوافذ المنبثقة لـ Vida ثم أعد المحاولة."); return; }
  var send = function (m) { try { w.postMessage(m, PORTAL); } catch (e) {} };
  var started = false;
  window.addEventListener("message", function (ev) {
    if (ev.origin !== PORTAL || !ev.data || ev.data.t !== "targets" || started) return;
    started = true; window.__VSRUN = true;
    var T = ev.data, emps = (T.emps || []).slice(0, 500), rows = [], missing = [], clinics = {}, done = 0;
    var one = function (emp) {
      return post("csi-pms-rms-resource-registry/employee/lightweight/search-paged", { filterTerm: emp, staffTypeId: 118, page: { pageNumber: 1, pageSize: 5 }, hospitalIds: [397] })
        .then(function (j) {
          var hit = ((j && j.data) || []).filter(function (x) { return String(x.employeeCode) === String(emp); })[0];
          if (!hit) { missing.push(emp); return; }
          return post("csi-pms-rms-reservation/schedule/calendar/search/sessions", {
            resource: { resourceId: hit.employeeId, resourceType: "DOCTOR", hierarchy: { hierarchyId: 397, type: "HOSPITAL" } },
            criterions: null, range: { from: T.from, to: T.to } })
            .then(function (days) {
              (days || []).forEach(function (d) {
                (d.templates || []).forEach(function (tp) {
                  (tp.sessions || []).forEach(function (s) {
                    clinics[tp.clinicId] = 1;
                    rows.push({ emp: String(emp), d: d.date, cid: tp.clinicId, s: String(s.startTime).slice(0, 5), e: String(s.endTime).slice(0, 5),
                      n: s.noOfSlots, m: s.slotDuration, cat: s.shiftCategory || "", tpl: String(tp.templateName || "").slice(0, 120) });
                  });
                });
              });
            });
        })
        .catch(function (e) { if (/انتهت/.test(e.message)) throw e; missing.push(emp); })
        .then(function () { done++; send({ t: "progress", done: done, total: emps.length }); });
    };
    var i = 0;
    var worker = function () { if (i >= emps.length) return Promise.resolve(); var e = emps[i++]; return one(e).then(worker); };
    Promise.all([worker(), worker(), worker(), worker()])
      .then(function () {
        var ids = Object.keys(clinics).map(Number);
        if (!ids.length) return {};
        return post("csi-pms-rms-masterdata/amd-masterdata/clinic/light/search-paged?lang=en&internationalization=true",
          { hospitalIds: [397], isActiveOnly: false, filterTerm: "", clinicGroupId: null, withLang: true, page: { pageSize: 1000, pageNumber: 1 }, clinicIds: ids })
          .then(function (j) { var m = {}; ((j && j.elements) || []).forEach(function (c) { m[c.id] = c.clinicDescription; }); return m; })
          .catch(function () { return {}; });
      })
      .then(function (names) {
        rows.forEach(function (r) { r.clinic = names[r.cid] || ""; });
        send({ t: "data", from: T.from, to: T.to, emps: emps, rows: rows, missing: missing });
      })
      .catch(function (e) { send({ t: "error", error: e.message }); alert(e.message); })
      .then(function () { window.__VSRUN = false; });
  });
})();
