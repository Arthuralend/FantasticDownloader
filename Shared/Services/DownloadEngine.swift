import Foundation

/// Что движок сообщает во время работы.
enum EngineUpdate: Sendable {
    case resolving
    case downloading
    case processing
    case title(String)
    case thumbnail(URL)
    /// fraction — общий прогресс 0…1 (если известен).
    case progress(fraction: Double?, written: Int64, total: Int64?)
}

struct EngineRequest: Sendable {
    var url: URL
    var mode: DownloadMode
    var quality: VideoQuality
    var destination: URL
}

/// Движок загрузки: превращает ссылку на страницу в файл(ы) на диске.
protocol DownloadEngine: Sendable {
    /// Узнаёт, что есть по ссылке (форматы, несколько видео на странице) — до загрузки.
    func analyze(_ request: EngineRequest, context: PageContext?) async throws -> MediaAnalysis

    /// Скачивает выбранный вариант (nil — лучший по умолчанию).
    func run(_ request: EngineRequest, option: DownloadOption?, context: PageContext?,
             report: @escaping @Sendable (EngineUpdate) -> Void) async throws -> [URL]
}

extension DownloadEngine {
    func analyze(_ request: EngineRequest, context: PageContext?) async throws -> MediaAnalysis {
        MediaAnalysis()
    }
}

struct EngineError: LocalizedError, Sendable {
    enum Kind: Sendable {
        case generic
        /// Сайт не распознан — стоит поискать поток на странице через браузер.
        case unsupported
        /// Нужен вход в аккаунт.
        case loginRequired
        /// Видео защищено DRM — скачать нельзя.
        case drm
    }

    let message: String
    var kind: Kind = .generic

    init(_ message: String, kind: Kind = .generic) {
        self.message = message
        self.kind = kind
    }

    var errorDescription: String? { message }
}
