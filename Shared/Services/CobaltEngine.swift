import Foundation

/// Движок на базе cobalt API (https://github.com/imputnet/cobalt).
/// Работает и на iOS, и на macOS: сервер отдаёт прямую ссылку на медиа, приложение скачивает файл.
struct CobaltEngine: DownloadEngine {
    let endpoint: URL
    let apiKey: String?

    private struct Response: Decodable {
        struct PickerItem: Decodable {
            let type: String?
            let url: URL
            let thumb: URL?
        }
        struct APIError: Decodable {
            let code: String
            let context: Context?
            struct Context: Decodable { let service: String?; let limit: Double? }
        }
        let status: String
        let url: URL?
        let filename: String?
        let audio: URL?
        let audioFilename: String?
        let picker: [PickerItem]?
        let error: APIError?
    }

    func run(_ request: EngineRequest, option: DownloadOption?, context: PageContext?,
             report: @escaping @Sendable (EngineUpdate) -> Void) async throws -> [URL] {
        report(.resolving)
        let response = try await resolve(request)

        switch response.status {
        case "tunnel", "redirect", "stream":
            guard let url = response.url else { throw EngineError("Сервер не вернул ссылку на файл") }
            let name = response.filename ?? fallbackName(for: request, ext: request.mode == .audio ? "mp3" : "mp4")
            report(.title((name as NSString).deletingPathExtension))
            report(.downloading)
            let file = try await fetch(url, name: name, into: request.destination, part: 0, of: 1, report: report)
            return [file]

        case "picker":
            // Карусели Instagram, посты X с несколькими медиа и т.п.
            if request.mode == .audio, let audio = response.audio {
                report(.downloading)
                let name = response.audioFilename ?? fallbackName(for: request, ext: "mp3")
                return [try await fetch(audio, name: name, into: request.destination, part: 0, of: 1, report: report)]
            }
            let items = response.picker ?? []
            guard !items.isEmpty else { throw EngineError("В публикации не найдено медиа") }
            if let thumb = items.first?.thumb { report(.thumbnail(thumb)) }
            report(.downloading)
            var files: [URL] = []
            let base = (fallbackName(for: request, ext: "") as NSString).deletingPathExtension
            for (index, item) in items.enumerated() {
                try Task.checkCancellation()
                let ext = item.type == "photo" ? "jpg" : (item.type == "gif" ? "gif" : "mp4")
                let name = "\(base) \(index + 1).\(ext)"
                files.append(try await fetch(item.url, name: name, into: request.destination,
                                             part: index, of: items.count, report: report))
            }
            return files

        case "error":
            throw EngineError(Self.describe(response.error))

        case "local-processing":
            throw EngineError("Этот сервер требует локальную обработку. Отключите её в настройках инстанса cobalt.")

        default:
            throw EngineError("Неизвестный ответ сервера: \(response.status)")
        }
    }

    private func resolve(_ request: EngineRequest) async throws -> Response {
        var http = URLRequest(url: endpoint)
        http.httpMethod = "POST"
        http.timeoutInterval = 45
        http.setValue("application/json", forHTTPHeaderField: "Accept")
        http.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey, !apiKey.isEmpty {
            http.setValue("Api-Key \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        let body: [String: Any] = [
            "url": request.url.absoluteString,
            "videoQuality": request.quality == .max ? "max" : request.quality.rawValue,
            "downloadMode": request.mode == .audio ? "audio" : "auto",
            "audioFormat": "mp3",
            "audioBitrate": "320",
            "filenameStyle": "pretty",
            "youtubeVideoCodec": "h264",
            "alwaysProxy": false,
        ]
        http.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (data, response) = try await URLSession.shared.data(for: http)
        do {
            return try JSONDecoder().decode(Response.self, from: data)
        } catch {
            let code = (response as? HTTPURLResponse)?.statusCode ?? 0
            throw EngineError("Сервер cobalt вернул некорректный ответ (HTTP \(code)). Проверьте адрес API в настройках.")
        }
    }

    private func fetch(_ url: URL, name: String, into directory: URL, part: Int, of count: Int,
                       report: @escaping @Sendable (EngineUpdate) -> Void) async throws -> URL {
        let (temp, response) = try await FileDownloader.shared.download(from: url) { written, total in
            let partFraction = total.map { Double(written) / Double(max($0, 1)) }
            let overall = partFraction.map { (Double(part) + $0) / Double(count) }
            report(.progress(fraction: overall, written: written, total: total))
        }
        var fileName = name
        if (fileName as NSString).pathExtension.isEmpty, let suggested = response?.suggestedFilename {
            fileName += "." + (suggested as NSString).pathExtension
        }
        return try Storage.place(temp, in: directory, preferredName: fileName)
    }

    private func fallbackName(for request: EngineRequest, ext: String) -> String {
        let platform = SourcePlatform.detect(request.url).displayName.replacingOccurrences(of: " / ", with: "-")
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let stamp = formatter.string(from: .now)
        return ext.isEmpty ? "\(platform) \(stamp)" : "\(platform) \(stamp).\(ext)"
    }

    private static func describe(_ error: Response.APIError?) -> String {
        guard let code = error?.code else { return "Неизвестная ошибка сервера" }
        switch code {
        case let c where c.hasPrefix("error.api.auth"):
            return "Сервер требует авторизацию. Укажите API-ключ в настройках или используйте свой инстанс cobalt."
        case "error.api.link.invalid", "error.api.link.missing":
            return "Ссылка не распознана"
        case "error.api.service.unsupported", "error.api.link.unsupported":
            return "Этот сайт пока не поддерживается"
        case "error.api.service.disabled":
            return "Этот сервис отключён на сервере"
        case "error.api.content.video.unavailable", "error.api.fetch.empty":
            return "Видео недоступно или удалено"
        case "error.api.content.post.private", "error.api.content.video.private":
            return "Публикация приватная"
        case "error.api.content.post.age", "error.api.content.video.age":
            return "Контент с возрастным ограничением"
        case "error.api.content.video.region":
            return "Видео недоступно в регионе сервера"
        case "error.api.content.too_long":
            return "Видео слишком длинное для этого сервера"
        case "error.api.rate_exceeded":
            return "Слишком много запросов, попробуйте через минуту"
        case "error.api.fetch.rate":
            return "Сервис ограничил сервер по частоте запросов"
        case "error.api.fetch.fail", "error.api.fetch.critical":
            return "Не удалось получить медиа с сайта"
        case "error.api.youtube.login", "error.api.youtube.decipher", "error.api.youtube.token_expired":
            return "YouTube временно блокирует сервер. Попробуйте позже."
        default:
            return "Ошибка сервера: \(code)"
        }
    }
}
