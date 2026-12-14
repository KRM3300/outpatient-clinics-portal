/* نغمات تنبيه العلامات الحيوية: تُولَّد في المتصفح (بدون ملفات)، والمعتمدة محفوظة في opd_vq_settings.chime */
(function () {
  var ctx = null;
  function unlock() { try { ctx = ctx || new (window.AudioContext || window.webkitAudioContext)(); ctx.resume(); } catch (e) {} return ctx; }
  function tone(f, t, d, vol, type) {
    var o = ctx.createOscillator(), g = ctx.createGain(), s = ctx.currentTime + t;
    o.type = type || "sine"; o.frequency.value = f; o.connect(g); g.connect(ctx.destination);
    g.gain.setValueAtTime(0.0001, s); g.gain.exponentialRampToValueAtTime(vol || 0.4, s + 0.02);
    g.gain.exponentialRampToValueAtTime(0.0001, s + d); o.start(s); o.stop(s + d + 0.05);
  }
  var CHIMES = {
    ding: { name: "جرس خفيف", play: function () { tone(880, 0, 0.6); } },
    dingdong: { name: "دينغ دونغ", play: function () { tone(784, 0, 0.5); tone(622, 0.45, 0.7); } },
    airport: { name: "نغمة المطار (ثلاث درجات)", play: function () { tone(523, 0, 0.45); tone(659, 0.35, 0.45); tone(784, 0.7, 0.8); } },
    soft: { name: "هادئة", play: function () { tone(440, 0, 0.9, 0.3); tone(660, 0.15, 0.9, 0.2); } },
    triple: { name: "ثلاث نقرات", play: function () { [0, 0.3, 0.6].forEach(function (t) { tone(880, t, 0.25); }); } },
    bell: { name: "جرس واضح", play: function () { tone(1046, 0, 1.2, 0.35, "triangle"); tone(1568, 0, 0.8, 0.15, "triangle"); } },
  };
  window.VQSound = {
    list: CHIMES,
    def: "dingdong",
    unlock: unlock,
    play: function (code) { if (!unlock()) return; (CHIMES[code] || CHIMES.dingdong).play(); },
    load: function (api) { return api.rpc("opd_vq_get_settings").then(function (r) { return (r.data && r.data.chime) || "dingdong"; }, function () { return "dingdong"; }); },
  };
})();
