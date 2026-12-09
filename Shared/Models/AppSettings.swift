import Foundation
import Observation

enum EngineKind: String, CaseIterable, Identifiable, Codable {
    case automatic, ytdlp, cobalt
    var id: String { rawValue }
    var title: String {
        switch self {
        case .automatic: "Авто"
        case .ytdlp: "Встроенный (yt-dlp)"
        case .cobalt: "Сервер (cobalt API)"
        }
    }
}

/// Настройки приложения, хранятся в UserDefaults.
@MainActor
@Observable
final class AppSettings {
    static let shared = AppSettings()

    private let defaults = UserDefaults.standard

    var engine: EngineKind { didSet { defaults.set(engine.rawValue, forKey: "engine") } }
    var cobaltURL: String { didSet { defaults.set(cobaltURL, forKey: "cobaltURL") } }
    var cobaltAPIKey: String { didSet { defaults.set(cobaltAPIKey, forKey: "cobaltAPIKey") } }
    var quality: VideoQuality { didSet { defaults.set(quality.rawValue, forKey: "quality") } }
    var mode: DownloadMode { didSet { defaults.set(mode.rawValue, forKey: "mode") } }
    var saveToPhotos: Bool { didSet { defaults.set(saveToPhotos, forKey: "saveToPhotos") } }
    var maxConcurrent: Int { didSet { defaults.set(maxConcurrent, forKey: "maxConcurrent") } }
    /// Показывать выбор качества / видео, если вариантов несколько.
    var askForVariant: Bool { didSet { defaults.set(askForVariant, forKey: "askForVariant") } }
    var hapticsEnabled: Bool { didSet { defaults.set(hapticsEnabled, forKey: "haptics") } }
    /// macOS: браузер, из которого yt-dlp берёт cookies (для Instagram/Facebook и приватного контента).
    var cookiesBrowser: String { didSet { defaults.set(cookiesBrowser, forKey: "cookiesBrowser") } }

    private init() {
        engine = EngineKind(rawValue: defaults.string(forKey: "engine") ?? "") ?? .automatic
        cobaltURL = defaults.string(forKey: "cobaltURL") ?? ""
        cobaltAPIKey = defaults.string(forKey: "cobaltAPIKey") ?? ""
        quality = VideoQuality(rawValue: defaults.string(forKey: "quality") ?? "") ?? .max
        mode = DownloadMode(rawValue: defaults.string(forKey: "mode") ?? "") ?? .video
        saveToPhotos = defaults.object(forKey: "saveToPhotos") as? Bool ?? true
        maxConcurrent = defaults.object(forKey: "maxConcurrent") as? Int ?? 3
        askForVariant = defaults.object(forKey: "askForVariant") as? Bool ?? true
        hapticsEnabled = defaults.object(forKey: "haptics") as? Bool ?? true
        cookiesBrowser = defaults.string(forKey: "cookiesBrowser") ?? ""
    }

    /// Какой движок реально использовать на текущей платформе.
    var resolvedEngine: EngineKind {
        #if os(macOS)
        return engine == .automatic ? .ytdlp : engine
        #else
        return engine == .cobalt ? .cobalt : .ytdlp
        #endif
    }

    var cobaltEndpoint: URL? {
        let trimmed = cobaltURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let withScheme = trimmed.contains("://") ? trimmed : "https://" + trimmed
        return URL(string: withScheme)
    }
}
