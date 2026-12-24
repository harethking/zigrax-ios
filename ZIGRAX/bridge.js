// Injected at document start by the iOS app. Gives the page the same window.ZXAds API the
// Android app has, plus window.ZXiOS (share sheet). Calls go to Swift through
// webkit.messageHandlers.zx; answers come back through window.zxAdEvent like on Android.
(function () {
  if (window.ZXiOS) return;
  window.__zxErrs = [];
  window.addEventListener("error", function (e) { if (window.__zxErrs.length < 20) window.__zxErrs.push(String(e.message || e)); });
  var post = function (m) { try { window.webkit.messageHandlers.zx.postMessage(m); } catch (e) { } };
  var st = { ads: "off", privacy: false, inter: false };
  window.__zxNative = function (k, v) { st[k] = v; };   // Swift keeps these two values current
  window.ZXiOS = {
    platform: "ios",
    share: function (text) { post({ fn: "share", text: String(text || "") }); },
    open: function (url) { post({ fn: "open", url: String(url || "") }); },
    shareFile: function (b64, name, mime, text) { post({ fn: "shareFile", b64: String(b64 || ""), name: String(name || "zigrax.pdf"), text: String(text || "") }); },
    // cinematic replay videos (Video.swift): pieces in order, then save (1) or share (2); the answer comes to window.zxVidDone
    videoBegin: function (name) { post({ fn: "vidBegin", name: String(name || "ZIGRAX.mp4") }); return true; },
    videoChunk: function (b64, part) { post({ fn: "vidChunk", b64: String(b64 || ""), part: part === "a" ? "a" : "v" }); return true; },
    videoEnd: function (mode, text, seq) { post({ fn: "vidEnd", mode: mode | 0, text: String(text || ""), seq: seq | 0 }); return true; },
    keepWeb: function () { },
    // sign-in (SignIn.swift); the answer comes to window.zxGoogleEvent for both, like on Android
    googleReady: function () { return st.google === true; },
    googleSignIn: function (nonce) { post({ fn: "googleSignIn", nonce: String(nonce || "") }); },
    appleReady: function () { return true; },
    appleSignIn: function (nonce) { post({ fn: "appleSignIn", nonce: String(nonce || "") }); },
    // the App Store's own rating window (the page asks now and then; iOS decides whether it shows)
    review: function () { post({ fn: "review" }); }
  };
  // notifications: the same API as Android (see Push.swift); state() is kept current by Swift
  st.notif = "ask";
  window.ZXNotify = {
    state: function () { return st.notif || "ask"; },
    ask: function () { post({ fn: "ntAsk" }); },
    setup: function (json) { post({ fn: "ntSetup", json: String(json || "") }); },
    seen: function () { },
    test: function (t, b) { post({ fn: "ntTest", t: String(t || ""), b: String(b || "") }); }
  };
  // iOS checks no Chess.com / Lichess games in the background: hide that switch and its prompt
  document.addEventListener("DOMContentLoaded", function () {
    var cs = document.createElement("style");
    cs.textContent = "label.tgl:has(#ntGames),label.tgl:has(#ntGames)+.ntd,.ntask{display:none!important}";
    document.head.appendChild(cs);
  });
  var lastBox = "";
  window.ZXAds = {
    start: function () { post({ fn: "adsStart" }); },
    status: function () { return st.ads; },
    banner: function (slot, unit, test) { post({ fn: "banner", slot: String(slot || ""), test: !!test }); },
    hideBanner: function () { post({ fn: "hideBanner" }); },
    interstitial: function (slot, unit, test) { post({ fn: "interstitial", slot: String(slot || ""), test: !!test }); },
    rewarded: function (slot, unit, test) { post({ fn: "rewarded", slot: String(slot || ""), test: !!test }); },
    // 1.0.120: the same ads as on Android
    preloadInter: function () { post({ fn: "preloadInter", slot: "game_break", test: !!arguments[1] }); },
    interReady: function () { return st.inter === true; },
    preloadReward: function () { post({ fn: "preloadReward", slot: "puzzle_hint", test: !!arguments[1] }); },
    nativeAd: function (slot, unit, test, x, y, w, h) { post({ fn: "nativeAd", slot: String(slot || ""), test: !!test, x: +x || 0, y: +y || 0, w: +w || 0, h: +h || 0 }); },
    nativeMove: function (x, y, w, h) { var k = [x, y, w, h].map(Math.round).join(); if (k === lastBox) return; lastBox = k; post({ fn: "nativeMove", x: +x || 0, y: +y || 0, w: +w || 0, h: +h || 0 }); },
    nativeVisible: function (on) { post({ fn: "nativeVisible", on: !!on }); },
    hideNative: function () { lastBox = ""; post({ fn: "hideNative" }); },
    privacyNeeded: function () { return !!st.privacy; },
    privacyOptions: function () { post({ fn: "privacyOptions" }); }
  };
})();
