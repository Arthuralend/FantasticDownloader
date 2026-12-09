import Foundation

/// Движок iOS: встроенный Python + yt-dlp, JS-задачи YouTube решает JavaScriptCore,
/// дорожки склеивает AVFoundation. Работает полностью на устройстве.
struct EmbeddedEngine: DownloadEngine {
    func analyze(_ request: EngineRequest, context: PageContext?) async throws -> MediaAnalysis {
        var payload: [String: Any] = ["action": "analyze", "url": request.url.absoluteString]
        if let context { payload["context"] = Self.encode(context) }
        let event = try await PythonHost.shared.call(payload)
        guard let info = event["info"] as? [String: Any] else {
            throw EngineError("Пустой ответ движка")
        }
        return FormatCatalog.analysis(from: info, mode: request.mode, canMerge: true, target: .mobile)
    }

    func run(_ request: EngineRequest, option: DownloadOption?, context: PageContext?,
             report: @escaping @Sendable (EngineUpdate) -> Void) async throws -> [URL] {
        report(.resolving)
        var payload: [String: Any] = [
            "action": "download",
            "url": request.url.absoluteString,
            "destination": request.destination.path,
            "mode": request.mode.rawValue,
        ]
        if let height = request.quality.maxHeight { payload["maxHeight"] = height }
        if let context { payload["context"] = Self.encode(context) }
        if let option {
            var o: [String: Any] = [:]
            o["videoFormat"] = option.videoFormatID
            o["audioFormat"] = option.audioFormatID
            o["playlistItem"] = option.playlistItem
            o["mediaURL"] = option.mediaURL?.absoluteString
            if option.id == FormatCatalog.allItemsID { o["allItems"] = true }
            payload["option"] = o
        }

        let started = StartedFlag()
        let result = try await PythonHost.shared.call(payload) { event in
            switch event["event"] as? String {
            case "progress":
                if started.markOnce() { report(.downloading) }
                let fraction = event["fraction"] as? Double
                let written = (event["written"] as? NSNumber)?.int64Value ?? 0
                let total = (event["total"] as? NSNumber)?.int64Value
                report(.progress(fraction: fraction, written: written, total: total))
            case "meta":
                if let title = event["title"] as? String { report(.title(title)) }
                if let thumb = (event["thumbnail"] as? String).flatMap(URL.init(string:)) { report(.thumbnail(thumb)) }
            default:
                break
            }
        }

        let items = result["items"] as? [[String: Any]] ?? []
        var files: [URL] = []
        for item in items {
            try Task.checkCancellation()
            if let path = item["file"] as? String {
                files.append(URL(fileURLWithPath: path))
            } else if let videoPath = item["video"] as? String, let audioPath = item["audio"] as? String {
                report(.processing)
                let video = URL(fileURLWithPath: videoPath)
                let audio = URL(fileURLWithPath: audioPath)
                // «Название [id].video.mp4» → «Название [id].mp4»
                let baseName = video.deletingPathExtension().deletingPathExtension().lastPathComponent
                let output = Storage.uniqueURL(in: request.destination, fileName: baseName + ".mp4")
                try await MediaMerger.merge(video: video, audio: audio, into: output)
                try? FileManager.default.removeItem(at: video)
                try? FileManager.default.removeItem(at: audio)
                files.append(output)
            }
        }
        guard !files.isEmpty else { throw EngineError("Файл не был скачан") }
        return files
    }

    private static func encode(_ context: PageContext) -> [String: Any] {
        var dict: [String: Any] = ["pageURL": context.pageURL.absoluteString, "userAgent": context.userAgent]
        if let cookies = context.cookiesFile { dict["cookiesFile"] = cookies.path }
        return dict
    }

    private final class StartedFlag: @unchecked Sendable {
        private let lock = NSLock()
        private var started = false
        func markOnce() -> Bool {
            lock.withLock {
                defer { started = true }
                return !started
            }
        }
    }
}
