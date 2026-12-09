import Foundation
import Observation

enum DownloadMode: String, Codable, CaseIterable, Identifiable {
    case video, audio
    var id: String { rawValue }
    var title: String { self == .video ? "Видео" : "Аудио" }
    var symbol: String { self == .video ? "film" : "waveform" }
}

enum VideoQuality: String, Codable, CaseIterable, Identifiable {
    case max, q2160 = "2160", q1440 = "1440", q1080 = "1080", q720 = "720", q480 = "480", q360 = "360"
    var id: String { rawValue }
    var title: String { self == .max ? "Максимум" : "\(rawValue)p" }
    /// Ограничение высоты кадра для yt-dlp (nil — без ограничения).
    var maxHeight: Int? { self == .max ? nil : Int(rawValue) }
}

@MainActor
@Observable
final class DownloadItem: Identifiable {
    enum State: Equatable {
        case queued
        case resolving
        case downloading
        case processing
        case completed
        case failed(String)
        case cancelled

        var isActive: Bool {
            switch self {
            case .queued, .resolving, .downloading, .processing: true
            default: false
            }
        }

        var label: String {
            switch self {
            case .queued: "В очереди"
            case .resolving: "Ищем медиа…"
            case .downloading: "Загрузка"
            case .processing: "Обработка"
            case .completed: "Готово"
            case .failed: "Ошибка"
            case .cancelled: "Отменено"
            }
        }
    }

    let id: UUID
    let sourceURL: URL
    let platform: SourcePlatform
    let mode: DownloadMode
    let createdAt: Date

    var title: String?
    var thumbnailURL: URL?
    var state: State = .queued
    /// 0…1, либо nil, если размер неизвестен.
    var progress: Double?
    var bytesWritten: Int64 = 0
    var totalBytes: Int64?
    var files: [URL] = []
    var savedToPhotos = false

    @ObservationIgnored var task: Task<Void, Never>?

    init(id: UUID = UUID(), sourceURL: URL, mode: DownloadMode, createdAt: Date = .now) {
        self.id = id
        self.sourceURL = sourceURL
        self.platform = SourcePlatform.detect(sourceURL)
        self.mode = mode
        self.createdAt = createdAt
    }

    var displayTitle: String {
        if let title, !title.isEmpty { return title }
        if let file = files.first { return file.deletingPathExtension().lastPathComponent }
        return sourceURL.host.map { "\($0)\(sourceURL.path)" } ?? sourceURL.absoluteString
    }

    // MARK: - История

    struct Record: Codable {
        var id: UUID
        var sourceURL: URL
        var mode: DownloadMode
        var createdAt: Date
        var title: String?
        var thumbnailURL: URL?
        var fileNames: [String]
        var savedToPhotos: Bool
    }

    var record: Record {
        Record(id: id, sourceURL: sourceURL, mode: mode, createdAt: createdAt, title: title,
               thumbnailURL: thumbnailURL, fileNames: files.map(\.lastPathComponent), savedToPhotos: savedToPhotos)
    }

    convenience init(record: Record, directory: URL) {
        self.init(id: record.id, sourceURL: record.sourceURL, mode: record.mode, createdAt: record.createdAt)
        title = record.title
        thumbnailURL = record.thumbnailURL
        files = record.fileNames.map { directory.appendingPathComponent($0) }
        savedToPhotos = record.savedToPhotos
        state = .completed
        progress = 1
    }
}
