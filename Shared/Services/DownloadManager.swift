import Foundation
import Observation

/// Очередь загрузок: принимает ссылки, выбирает движок, следит за прогрессом и историей.
@MainActor
@Observable
final class DownloadManager {
    private(set) var items: [DownloadItem] = []
    /// Короткое сообщение для баннера (например, «ссылка не найдена»).
    var notice: String?

    private let settings = AppSettings.shared

    init() {
        loadHistory()
    }

    var activeItems: [DownloadItem] { items.filter { $0.state.isActive } }

    /// Общий прогресс активных загрузок — для анимации «чёрной дыры».
    var overallProgress: Double? {
        let active = items.filter { $0.state == .downloading || $0.state == .processing }
        guard !active.isEmpty else { return nil }
        let values = active.map { $0.progress ?? 0 }
        return values.reduce(0, +) / Double(values.count)
    }

    // MARK: - Добавление

    /// Ищет ссылки в тексте и ставит их в очередь. Возвращает количество добавленных.
    @discardableResult
    func submit(_ text: String, mode: DownloadMode? = nil) -> Int {
        let urls = LinkDetector.urls(in: text)
        guard !urls.isEmpty else {
            notice = "Не нашли ссылку. Скопируйте адрес видео и вставьте его сюда."
            Haptics.error()
            return 0
        }
        for url in urls { enqueue(url, mode: mode ?? settings.mode) }
        Haptics.impact()
        return urls.count
    }

    func enqueue(_ url: URL, mode: DownloadMode) {
        let item = DownloadItem(sourceURL: url, mode: mode)
        items.insert(item, at: 0)
        pump()
    }

    // MARK: - Управление

    func cancel(_ item: DownloadItem) {
        item.task?.cancel()
        if item.state == .queued { item.state = .cancelled }
    }

    func retry(_ item: DownloadItem) {
        guard !item.state.isActive else { return }
        let fresh = DownloadItem(sourceURL: item.sourceURL, mode: item.mode)
        if let index = items.firstIndex(where: { $0.id == item.id }) {
            items[index] = fresh
        } else {
            items.insert(fresh, at: 0)
        }
        pump()
    }

    func remove(_ item: DownloadItem, deleteFiles: Bool) {
        item.task?.cancel()
        if deleteFiles {
            for file in item.files { try? FileManager.default.removeItem(at: file) }
        }
        items.removeAll { $0.id == item.id }
        saveHistory()
    }

    func clearFinished() {
        items.removeAll { !$0.state.isActive }
        saveHistory()
    }

    // MARK: - Выполнение

    private func pump() {
        var running = items.filter { $0.state.isActive && $0.state != .queued }.count
        for item in items.reversed() where item.state == .queued {
            guard running < max(settings.maxConcurrent, 1) else { break }
            running += 1
            item.state = .resolving
            item.task = Task { [weak self] in await self?.run(item) }
        }
    }

    private func makeEngine() throws -> DownloadEngine {
        switch settings.resolvedEngine {
        case .cobalt, .automatic:
            guard let endpoint = settings.cobaltEndpoint else {
                throw EngineError("Укажите адрес сервера cobalt в настройках (значок шестерёнки).")
            }
            return CobaltEngine(endpoint: endpoint, apiKey: settings.cobaltAPIKey)
        case .ytdlp:
            #if os(macOS)
            let manager = YtDlpManager.shared
            guard let binary = manager.binaryURL else {
                throw EngineError("yt-dlp не установлен. Откройте Настройки и нажмите «Установить недостающее».")
            }
            return YtDlpEngine(binary: binary, ffmpeg: manager.ffmpegURL, cookiesBrowser: settings.cookiesBrowser)
            #else
            throw EngineError("Локальный движок доступен только на macOS")
            #endif
        }
    }

    private func run(_ item: DownloadItem) async {
        do {
            #if os(macOS)
            if settings.resolvedEngine == .ytdlp {
                // На первом запуске компоненты ещё могут скачиваться.
                await YtDlpManager.shared.waitUntilIdle()
            }
            #endif
            let engine = try makeEngine()
            let request = EngineRequest(url: item.sourceURL, mode: item.mode, quality: settings.quality,
                                        destination: Storage.downloadsDirectory)
            let files = try await engine.run(request) { update in
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { Self.apply(update, to: item) }
                }
            }
            try Task.checkCancellation()
            item.files = files
            #if os(iOS)
            if settings.saveToPhotos {
                item.state = .processing
                item.savedToPhotos = (try? await PhotoSaver.save(files)) ?? false
            }
            #endif
            item.progress = 1
            item.state = .completed
            Haptics.success()
            saveHistory()
        } catch {
            if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
                item.state = .cancelled
            } else {
                item.state = .failed(error.localizedDescription)
                Haptics.error()
            }
        }
        item.task = nil
        pump()
    }

    private static func apply(_ update: EngineUpdate, to item: DownloadItem) {
        guard item.state.isActive else { return }
        switch update {
        case .resolving: item.state = .resolving
        case .downloading: item.state = .downloading
        case .processing: item.state = .processing; item.progress = nil
        case .title(let title): item.title = title
        case .thumbnail(let url): item.thumbnailURL = url
        case .progress(let fraction, let written, let total):
            if item.state == .resolving { item.state = .downloading }
            item.progress = fraction
            item.bytesWritten = written
            item.totalBytes = total
        }
    }

    // MARK: - История

    private func loadHistory() {
        guard let data = try? Data(contentsOf: Storage.historyFile),
              let records = try? JSONDecoder().decode([DownloadItem.Record].self, from: data) else { return }
        let directory = Storage.downloadsDirectory
        items = records.map { DownloadItem(record: $0, directory: directory) }
    }

    private func saveHistory() {
        let records = items.filter { $0.state == .completed }.prefix(200).map(\.record)
        guard let data = try? JSONEncoder().encode(Array(records)) else { return }
        try? data.write(to: Storage.historyFile, options: .atomic)
    }
}
