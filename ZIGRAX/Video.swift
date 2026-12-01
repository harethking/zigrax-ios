import UIKit
import AVFoundation
import Photos

/// Cinematic replay videos (made by the page with WebCodecs). The page sends the MP4 in base64 pieces
/// ("v"), and — when this iOS has no AAC encoder in the page — the sound as a WAV ("a"); the app then joins
/// them (AAC) and saves the video to Photos or opens the share sheet. The answer goes to window.zxVidDone.
final class Video {
    static let shared = Video()
    weak var host: WebViewController?
    private var handles: [String: FileHandle] = [:]
    private var name = "ZIGRAX.mp4"
    private let dir = FileManager.default.temporaryDirectory.appendingPathComponent("cine", isDirectory: true)
    private func url(_ part: String) -> URL { dir.appendingPathComponent(part == "a" ? "sound.wav" : "video.mp4") }

    func handle(_ m: [String: Any]) {
        switch m["fn"] as? String ?? "" {
        case "vidBegin": begin(m["name"] as? String ?? "ZIGRAX.mp4")
        case "vidChunk": chunk(m["part"] as? String ?? "v", m["b64"] as? String ?? "")
        case "vidEnd": end(mode: (m["mode"] as? Int) ?? 2, text: m["text"] as? String ?? "", seq: (m["seq"] as? Int) ?? 0)
        default: break
        }
    }

    private func begin(_ n: String) {
        handles.values.forEach { try? $0.close() }
        handles = [:]
        name = n.replacingOccurrences(of: "/", with: "_")
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    private func chunk(_ part: String, _ b64: String) {
        guard let data = Data(base64Encoded: b64, options: .ignoreUnknownCharacters) else { return }
        if handles[part] == nil {
            FileManager.default.createFile(atPath: url(part).path, contents: nil)
            handles[part] = try? FileHandle(forWritingTo: url(part))
        }
        handles[part]?.write(data)
    }

    private func reply(_ ok: Bool, _ mode: Int, _ seq: Int, _ why: String = "") {
        host?.callPage("zxVidDone", ["ok": ok, "mode": mode, "seq": seq, "why": why])
    }

    private func end(mode: Int, text: String, seq: Int) {
        handles.values.forEach { try? $0.close() }
        handles = [:]
        let video = url("v"), sound = url("a")
        guard FileManager.default.fileExists(atPath: video.path) else { reply(false, mode, seq, "novideo"); return }
        let out = dir.appendingPathComponent(name)
        let finish: (URL?) -> Void = { [weak self] file in
            guard let self = self else { return }
            guard let file = file else { self.reply(false, mode, seq, "join"); return }
            if mode == 1 { self.saveToPhotos(file, mode, seq) } else { self.share(file, text, mode, seq) }
        }
        let size = (try? FileManager.default.attributesOfItem(atPath: sound.path)[.size] as? Int) ?? 0
        if size > 44 { join(video, sound, out, finish) }
        else { try? FileManager.default.removeItem(at: out); do { try FileManager.default.moveItem(at: video, to: out); finish(out) } catch { finish(video) } }
    }

    /// the video track as it is + the sound as AAC, into one MP4
    private func join(_ video: URL, _ sound: URL, _ out: URL, _ done: @escaping (URL?) -> Void) {
        let comp = AVMutableComposition()
        let va = AVURLAsset(url: video), aa = AVURLAsset(url: sound)
        guard let vt = va.tracks(withMediaType: .video).first,
              let cv = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else { done(video); return }
        let range = CMTimeRange(start: .zero, duration: va.duration)
        do {
            try cv.insertTimeRange(range, of: vt, at: .zero)
            cv.preferredTransform = vt.preferredTransform
            if let at = aa.tracks(withMediaType: .audio).first, let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
                try ca.insertTimeRange(CMTimeRange(start: .zero, duration: CMTimeMinimum(aa.duration, va.duration)), of: at, at: .zero)
            }
        } catch { done(video); return }
        try? FileManager.default.removeItem(at: out)
        guard let ex = AVAssetExportSession(asset: comp, presetName: AVAssetExportPresetHighestQuality) else { done(video); return }
        ex.outputURL = out
        ex.outputFileType = .mp4
        ex.shouldOptimizeForNetworkUse = true
        ex.exportAsynchronously {
            DispatchQueue.main.async { done(ex.status == .completed ? out : video) }
        }
    }

    private func saveToPhotos(_ file: URL, _ mode: Int, _ seq: Int) {
        let save = {
            PHPhotoLibrary.shared().performChanges({
                _ = PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: file)
            }) { ok, _ in DispatchQueue.main.async { self.reply(ok, mode, seq, ok ? "" : "save") } }
        }
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { st in
            if st == .authorized || st == .limited { save() }
            else { DispatchQueue.main.async { self.reply(false, mode, seq, "denied") } }
        }
    }

    private func share(_ file: URL, _ text: String, _ mode: Int, _ seq: Int) {
        guard let host = host else { reply(false, mode, seq, "host"); return }
        var items: [Any] = [file]
        if !text.isEmpty { items.append(text) }
        let sheet = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if let pop = sheet.popoverPresentationController {   // iPad
            pop.sourceView = host.view
            pop.sourceRect = CGRect(x: host.view.bounds.midX, y: host.view.bounds.maxY - 80, width: 1, height: 1)
        }
        host.present(sheet, animated: true)
        reply(true, mode, seq)
    }
}
