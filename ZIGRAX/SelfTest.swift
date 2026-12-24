import Foundation
import WebKit

/// Only when launched with -zxSelfTest (the cloud build does this on the simulator): checks that the
/// page has everything it needs inside WKWebView and prints one line "ZXSELFTEST {...}".
enum SelfTest {
    /// the cloud build reads Documents/selftest.json from the simulator
    private static func save(_ s: String) {
        print("ZXSELFTEST \(s)"); fflush(stdout)
        if let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first {
            try? s.write(to: dir.appendingPathComponent("selftest.json"), atomically: true, encoding: .utf8)
        }
    }

    private static var done = false

    static func run(_ web: WKWebView) {
        if done { return }
        done = true
        let js = """
        const out = {};
        const t = (ms) => new Promise(r => setTimeout(r, ms));
        out.secure = window.isSecureContext;
        out.origin = location.origin;
        out.title = document.title;
        try { localStorage.setItem("zx_selftest", "1"); out.storage = localStorage.getItem("zx_selftest") === "1"; } catch (e) { out.storage = String(e); }
        out.adsNew = ["nativeAd","nativeMove","interReady","preloadInter","preloadReward"].filter(k => typeof ZXAds[k] !== "function").join() || "all";
        out.bridge = !!(window.ZXAds && window.ZXiOS);
        out.signIn = [...document.querySelectorAll("#authGoogleWrap .gbtn")].filter(b => !b.hidden).map(b => b.id).join(",") + (document.getElementById("authGoogleWrap").hidden ? " (hidden)" : "");
        out.ver = document.getElementById("dVer") && document.getElementById("dVer").textContent;
        out.viewport = document.querySelector("meta[name=viewport]").content; out.touch = getComputedStyle(document.body).touchAction; out.scale = window.visualViewport ? visualViewport.scale : 1;
        out.mic = !!(navigator.mediaDevices && navigator.mediaDevices.getUserMedia);
        out.recorder = typeof MediaRecorder !== "undefined";
        out.wasm = typeof WebAssembly === "object";
        try { const r = await fetch("zx/book.json"); out.book = r.ok && (await r.text()).length > 100; } catch (e) { out.book = String(e); }
        try { const r = await fetch("zx/sf/stockfish-19-lite-single.wasm"); out.wasmType = r.headers.get("content-type"); out.wasmBytes = (await r.arrayBuffer()).byteLength; } catch (e) { out.wasmType = String(e); }
        try {
          out.stockfish = await new Promise((ok) => {
            const w = new Worker("zx/sf/stockfish-19-lite-single.js");
            const to = setTimeout(() => { ok("timeout"); w.terminate(); }, 20000);
            w.onmessage = (e) => { const s = String(e.data); if (s.indexOf("bestmove") === 0) { clearTimeout(to); ok(s); w.terminate(); } };
            w.onerror = (e) => { clearTimeout(to); ok("error " + (e.message || "")); };
            w.postMessage("uci"); w.postMessage("position startpos"); w.postMessage("go depth 8");
          });
        } catch (e) { out.stockfish = String(e); }
        try {
          const r = await fetch("https://kfiyrxabfycnftgnipqd.supabase.co/rest/v1/rpc/zx_ads_config", { method: "POST", headers: { "Content-Type": "application/json", "apikey": (window.SB_KEY || "") }, body: "{}" });
          out.network = r.status;
        } catch (e) { out.network = String(e); }
        // cinematic video: WebCodecs + the MP4 writer inside WKWebView (a short real encode)
        try {
          out.vEnc = typeof VideoEncoder; out.aEnc = typeof AudioEncoder; out.mux = typeof Mp4Muxer;
          if (typeof VideoEncoder === "function") {
            for (const c of ["avc1.640028", "avc1.4d0028", "avc1.42e028"]) { try { out["v_" + c] = (await VideoEncoder.isConfigSupported({ codec: c, width: 1080, height: 1920, bitrate: 8e6, framerate: 30 })).supported; } catch (e) { out["v_" + c] = String(e); } }
          }
          if (typeof AudioEncoder === "function") for (const c of ["mp4a.40.2", "opus"]) { try { out["a_" + c] = (await AudioEncoder.isConfigSupported({ codec: c, sampleRate: 48000, numberOfChannels: 2, bitrate: 160000 })).supported; } catch (e) { out["a_" + c] = String(e); } }
          if (typeof VideoEncoder === "function" && typeof Mp4Muxer !== "undefined") {
            const W = 540, H = 960, mux = new Mp4Muxer.Muxer({ target: new Mp4Muxer.ArrayBufferTarget(), fastStart: "in-memory", firstTimestampBehavior: "offset", video: { codec: "avc", width: W, height: H, frameRate: 30 } });
            let err = null; const enc = new VideoEncoder({ output: (ch, meta) => { try { const d = new Uint8Array(ch.byteLength); ch.copyTo(d); let m = meta; if (m && m.decoderConfig) { const dc = Object.assign({}, m.decoderConfig); if (!dc.colorSpace) delete dc.colorSpace; m = Object.assign({}, m, { decoderConfig: dc }); } mux.addVideoChunkRaw(d, ch.type, ch.timestamp, ch.duration == null ? 33333 : ch.duration, m); } catch (e) { err = String(e); } }, error: e => { err = String(e); } });
            enc.configure({ codec: "avc1.42e028", width: W, height: H, bitrate: 2e6, framerate: 30 });
            const cv = document.createElement("canvas"); cv.width = W; cv.height = H; const x = cv.getContext("2d");
            const t0 = performance.now();
            for (let k = 0; k < 30; k++) { x.fillStyle = "hsl(" + k * 12 + ",60%,40%)"; x.fillRect(0, 0, W, H); const f = new VideoFrame(cv, { timestamp: k * 33333, duration: 33333 }); enc.encode(f, { keyFrame: k === 0 }); f.close(); }
            await enc.flush(); mux.finalize();
            out.cineEncode = err || (mux.target.buffer.byteLength + " bytes in " + Math.round(performance.now() - t0) + " ms");
          }
        } catch (e) { out.cineEncode = String(e); }
        await t(1500);
        out.splashGone = !document.getElementById("zxSplash");
        out.pageErrors = (window.__zxErrs || []).slice(0, 5);
        return JSON.stringify(out);
        """
        // plain evaluateJavaScript only (the Swift-only WebKit helpers need a newer iOS)
        let start = "window.__zxST=null;(async()=>{" + js + "})().then(v=>{window.__zxST=v}).catch(e=>{window.__zxST=JSON.stringify({error:String(e)})});0"
        DispatchQueue.main.asyncAfter(deadline: .now() + 3) {
            web.evaluateJavaScript(start, completionHandler: nil)
            poll(web, 0)
        }
    }

    private static func poll(_ web: WKWebView, _ n: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
            web.evaluateJavaScript("window.__zxST") { v, _ in
                if let s = v as? String { save(s) } else if n < 120 { poll(web, n + 1) } else { save("{\"error\":\"timeout\"}") }
            }
        }
    }
}
