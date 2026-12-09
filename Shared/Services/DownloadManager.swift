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
        item.resolveChoice(nil)
        item.task?.cancel()
        if item.state == .queued { item.state = .cancelled }
    }

    func retry(_ item: DownloadItem) {
        guard !item.state.isActive else { return }
        let fresh = DownloadItem(sourceURL: item.sourceURL, mode: item.mode)
        fresh.presetContext = item.presetContext
        fresh.presetTitle = item.presetTitle
        fresh.presetOption = item.presetOption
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
        var running = items.filter { [DownloadItem.State.resolving, .downloading, .processing].contains($0.state) }.count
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
            var request = EngineRequest(url: item.sourceURL, mode: item.mode, quality: settings.quality,
                                        destination: Storage.downloadsDirectory)
            var context = item.presetContext
            var option = item.presetOption
            if let title = item.presetTitle { item.title = title }

            if option == nil {
                var analysis: MediaAnalysis
                do {
                    analysis = try await engine.analyze(request, context: context)
                } catch let error as EngineError where error.kind == .unsupported {
                    #if os(macOS)
                    analysis = try await sniffAnalysis(for: item, engine: engine, request: request)
                    #else
                    throw EngineError("Этот сайт не поддерживается", kind: .generic)
                    #endif
                }
                try Task.checkCancellation()
                if let effective = analysis.effectiveURL { request.url = effective }
                if let pageContext = analysis.context { context = pageContext }
                if item.title == nil, let title = analysis.title { item.title = title }
                if let thumbnail = analysis.thumbnail { item.thumbnailURL = thumbnail }

                if settings.askForVariant, FormatCatalog.needsChoice(analysis.options) {
                    Haptics.impact()
                    guard let chosen = await item.waitForChoice(analysis.options) else {
                        throw CancellationError()
                    }
                    option = chosen
                } else if analysis.options.contains(where: { $0.mediaURL != nil }) {
                    option = analysis.options.first(where: \.isRecommended) ?? analysis.options.first
                }
            }

            item.state = .resolving
            let files = try await engine.run(request, option: option, context: context) { update in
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
                #if os(macOS)
                if let engineError = error as? EngineError,
                   engineError.kind == .unsupported || engineError.kind == .loginRequired {
                    item.canOpenInBrowser = true
                }
                #endif
                item.state = .failed(error.localizedDescription)
                Haptics.error()
            }
        }
        item.task = nil
        pump()
    }

    /// Пользователь выбрал вариант в карточке.
    func choose(_ option: DownloadOption, for item: DownloadItem) {
        item.resolveChoice(option)
    }

    #if os(macOS)
    /// Ставит в очередь поток, найденный во встроенном браузере.
    func enqueue(media: SniffedMedia, context: PageContext, title: String?, mode: DownloadMode) {
        let item = DownloadItem(sourceURL: media.url, mode: mode)
        item.presetContext = context
        item.presetTitle = title
        items.insert(item, at: 0)
        Haptics.impact()
        pump()
    }

    /// Сайт не знаком yt-dlp: открываем страницу невидимым браузером и ищем видеопоток.
    private func sniffAnalysis(for item: DownloadItem, engine: DownloadEngine, request: EngineRequest) async throws -> MediaAnalysis {
        let sniffer = WebMediaSniffer()
        let found = await sniffer.sniff(item.sourceURL)
        try Task.checkCancellation()
        let context = await sniffer.makeContext(pageURL: sniffer.currentURL ?? item.sourceURL)
        let pageTitle = sniffer.pageTitle?.trimmingCharacters(in: .whitespacesAndNewlines)

        let candidates = Self.rank(found)
        guard !candidates.isEmpty else {
            if sniffer.drmDetected {
                throw EngineError("Видео защищено DRM (лицензионной защитой правообладателя). Такие видео скачать нельзя.", kind: .drm)
            }
            throw EngineError("Видео на странице не найдено автоматически. Нажмите «Открыть в браузере», войдите в аккаунт, если нужно, и запустите видео — приложение подхватит поток.",
                              kind: .loginRequired)
        }

        var lastError: Error?
        for media in candidates.prefix(3) {
            do {
                var probe = request
                probe.url = media.url
                var analysis = try await engine.analyze(probe, context: context)
                analysis.effectiveURL = media.url
                analysis.context = context
                if let pageTitle, !pageTitle.isEmpty { analysis.title = pageTitle }
                // Один манифест без вариантов, а потоков на странице несколько — предлагаем выбрать поток.
                if !FormatCatalog.needsChoice(analysis.options), candidates.count > 1 {
                    analysis.options = candidates.enumerated().map { index, media in
                        DownloadOption(id: media.id, kind: .item, title: "Поток \(index + 1)",
                                       subtitle: "\(media.kind.rawValue) · \(media.shortName)",
                                       isRecommended: index == 0, mediaURL: media.url)
                    }
                }
                return analysis
            } catch {
                lastError = error
            }
        }
        if sniffer.drmDetected {
            throw EngineError("Видео защищено DRM (лицензионной защитой правообладателя). Такие видео скачать нельзя.", kind: .drm)
        }
        throw lastError ?? EngineError("Не удалось скачать найденный поток")
    }

    /// Манифесты (master) — первыми, затем файлы.
    private static func rank(_ media: [SniffedMedia]) -> [SniffedMedia] {
        func score(_ m: SniffedMedia) -> Int {
            let path = m.url.path.lowercased()
            var value = 0
            switch m.kind {
            case .hls: value += 30
            case .dash: value += 25
            case .file: value += 10
            }
            if path.contains("master") || path.contains("manifest") || path.contains("playlist") { value += 10 }
            if path.contains("ad") && path.contains("vast") { value -= 50 }
            return value
        }
        return media.enumerated()
            .sorted { (score($0.element), -$0.offset) > (score($1.element), -$1.offset) }
            .map(\.element)
    }
    #endif

    private static func apply(_ update: EngineUpdate, to item: DownloadItem) {
        guard item.state.isActive else { return }
        switch update {
        case .resolving: item.state = .resolving
        case .downloading: if item.state != .choosing { item.state = .downloading }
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
