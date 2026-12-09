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
    func run(_ request: EngineRequest, report: @escaping @Sendable (EngineUpdate) -> Void) async throws -> [URL]
}

struct EngineError: LocalizedError, Sendable {
    let message: String
    init(_ message: String) { self.message = message }
    var errorDescription: String? { message }
}
