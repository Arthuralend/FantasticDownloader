#if os(macOS)
import Foundation
import Observation

/// Поиск, автоматическая установка и обновление инструментов загрузки на macOS:
/// yt-dlp (загрузчик), ffmpeg (склейка видео+аудио, MP3) и deno (JS-движок, нужен yt-dlp для YouTube).
@MainActor
@Observable
final class YtDlpManager {
    static let shared = YtDlpManager()

    enum Tool: String, CaseIterable, Identifiable {
        case ytdlp, ffmpeg, ffprobe, deno

        var id: String { rawValue }

        var title: String {
            switch self {
            case .ytdlp: "yt-dlp"
            case .ffmpeg: "ffmpeg"
            case .ffprobe: "ffprobe"
            case .deno: "deno"
            }
        }

        var purpose: String {
            switch self {
            case .ytdlp: "загрузчик"
            case .ffmpeg: "склейка видео и звука, MP3"
            case .ffprobe: "анализ медиа для конвертации"
            case .deno: "нужен для YouTube"
            }
        }

        var binaryName: String {
            switch self {
            case .ytdlp: "yt-dlp"
            case .ffmpeg: "ffmpeg"
            case .ffprobe: "ffprobe"
            case .deno: "deno"
            }
        }

        var versionArguments: [String] {
            (self == .ffmpeg || self == .ffprobe) ? ["-version"] : ["--version"]
        }

        var downloadURL: URL {
            #if arch(arm64)
            let arm = true
            #else
            let arm = false
            #endif
            switch self {
            case .ytdlp:
                return URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos")!
            case .ffmpeg, .ffprobe:
                return URL(string: "https://ffmpeg.martin-riedl.de/redirect/latest/macos/\(arm ? "arm64" : "amd64")/release/\(binaryName).zip")!
            case .deno:
                return URL(string: "https://github.com/denoland/deno/releases/latest/download/deno-\(arm ? "aarch64" : "x86_64")-apple-darwin.zip")!
            }
        }

        var isZip: Bool { self != .ytdlp }
    }

    /// Откуда взят инструмент.
    enum Source: Equatable {
        /// Встроен в приложение (Contents/Helpers).
        case bundled
        /// Скачан или обновлён приложением (Application Support).
        case downloaded
        /// Установлен в системе (Homebrew).
        case system

        var label: String {
            switch self {
            case .bundled: "встроенный"
            case .downloaded: "обновлён"
            case .system: "системный"
            }
        }
    }

    enum ToolStatus: Equatable {
        case checking
        case missing
        case installing(Double?)
        case ready(version: String, source: Source)
        case failed(String)
    }

    private(set) var statuses: [Tool: ToolStatus] = [:]
    private(set) var paths: [Tool: URL] = [:]
    private(set) var isBusy = false

    var binaryURL: URL? { paths[.ytdlp] }
    var ffmpegURL: URL? { paths[.ffmpeg] }

    /// Папка с инструментами, которые приложение скачало само.
    nonisolated static var binDirectory: URL {
        Storage.supportDirectory.appendingPathComponent("bin", isDirectory: true)
    }

    /// Папка со встроенным движком внутри .app.
    nonisolated static var bundledDirectory: URL {
        Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers", isDirectory: true)
    }

    private init() {
        for tool in Tool.allCases { statuses[tool] = .checking }
        Task {
            await refresh()
            await installMissing()
        }
    }

    func status(of tool: Tool) -> ToolStatus { statuses[tool] ?? .checking }

    var isReady: Bool { paths[.ytdlp] != nil }

    // MARK: - Поиск

    func refresh() async {
        let fm = FileManager.default
        for tool in Tool.allCases {
            if case .installing = statuses[tool] { continue }
            let downloaded = Self.binDirectory.appendingPathComponent(tool.binaryName)
            let bundled = Self.bundledDirectory.appendingPathComponent(tool.binaryName)
            let system = ["/opt/homebrew/bin/\(tool.binaryName)", "/usr/local/bin/\(tool.binaryName)"]
                .map { (URL(fileURLWithPath: $0), Source.system) }
            // yt-dlp: обновлённая версия важнее встроенной (YouTube часто меняется).
            // Остальное: встроенное в приоритете.
            let ordered: [(URL, Source)] = tool == .ytdlp
                ? [(downloaded, .downloaded), (bundled, .bundled)] + system
                : [(bundled, .bundled), (downloaded, .downloaded)] + system
            guard let (url, source) = ordered.first(where: { fm.isExecutableFile(atPath: $0.0.path) }) else {
                paths[tool] = nil
                statuses[tool] = .missing
                continue
            }
            paths[tool] = url
            let version = await Self.version(of: url, arguments: tool.versionArguments, tool: tool)
            statuses[tool] = .ready(version: version ?? "установлен", source: source)
        }
    }

    // MARK: - Установка

    /// Ставит всё, чего нет ни в системе, ни в папке приложения.
    func installMissing() async {
        for tool in Tool.allCases where paths[tool] == nil {
            await install(tool)
        }
    }

    /// Обновляет yt-dlp до последней версии (кладётся поверх встроенной).
    func updateYtDlp() async {
        await install(.ytdlp)
    }

    /// Убирает скачанное обновление и возвращается к встроенной версии.
    func resetToBundled() async {
        for tool in Tool.allCases {
            try? FileManager.default.removeItem(at: Self.binDirectory.appendingPathComponent(tool.binaryName))
        }
        await refresh()
    }

    var hasDownloadedOverrides: Bool {
        Tool.allCases.contains { if case .ready(_, .downloaded) = status(of: $0) { true } else { false } }
    }

    var hasBundledEngine: Bool {
        FileManager.default.isExecutableFile(atPath: Self.bundledDirectory.appendingPathComponent("yt-dlp").path)
    }

    func install(_ tool: Tool) async {
        isBusy = true
        defer { isBusy = Tool.allCases.contains { if case .installing = statuses[$0] { true } else { false } } }
        statuses[tool] = .installing(nil)
        do {
            let (temp, _) = try await FileDownloader.shared.download(from: tool.downloadURL) { written, total in
                let fraction = total.map { Double(written) / Double(max($0, 1)) }
                Task { @MainActor in
                    if case .installing = YtDlpManager.shared.statuses[tool] {
                        YtDlpManager.shared.statuses[tool] = .installing(fraction)
                    }
                }
            }
            defer { try? FileManager.default.removeItem(at: temp) }
            try await Self.place(temp, as: tool)
            statuses[tool] = .checking
            await refresh()
        } catch {
            statuses[tool] = .failed("не удалось скачать: \(error.localizedDescription)")
        }
    }

    /// Ждёт, пока закончится установка инструментов (чтобы первая загрузка не упала сразу после запуска).
    func waitUntilIdle() async {
        while isBusy || statuses.values.contains(.checking) {
            try? await Task.sleep(for: .milliseconds(300))
        }
    }

    private nonisolated static func place(_ downloaded: URL, as tool: Tool) async throws {
        let fm = FileManager.default
        let bin = binDirectory
        try fm.createDirectory(at: bin, withIntermediateDirectories: true)
        let target = bin.appendingPathComponent(tool.binaryName)

        var source = downloaded
        var unpacked: URL?
        if tool.isZip {
            let dir = fm.temporaryDirectory.appendingPathComponent("fd-unzip-\(UUID().uuidString)")
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            unpacked = dir
            let status = try await run("/usr/bin/ditto", ["-x", "-k", downloaded.path, dir.path])
            guard status == 0 else { throw EngineError("архив повреждён") }
            guard let found = findFile(named: tool.binaryName, in: dir) else {
                throw EngineError("в архиве нет \(tool.binaryName)")
            }
            source = found
        }
        defer { if let unpacked { try? fm.removeItem(at: unpacked) } }

        if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
        try fm.moveItem(at: source, to: target)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: target.path)
        removexattr(target.path, "com.apple.quarantine", 0)
    }

    private nonisolated static func findFile(named name: String, in directory: URL) -> URL? {
        let enumerator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: [.isRegularFileKey])
        while let url = enumerator?.nextObject() as? URL {
            if url.lastPathComponent == name,
               (try? url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true {
                return url
            }
        }
        return nil
    }

    private nonisolated static func run(_ executable: String, _ arguments: [String]) async throws -> Int32 {
        try await Task.detached {
            let process = Process()
            process.executableURL = URL(fileURLWithPath: executable)
            process.arguments = arguments
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            try process.run()
            process.waitUntilExit()
            return process.terminationStatus
        }.value
    }

    private nonisolated static func version(of binary: URL, arguments: [String], tool: Tool) async -> String? {
        await Task.detached { () -> String? in
            let process = Process()
            process.executableURL = binary
            process.arguments = arguments
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            guard process.terminationStatus == 0,
                  let line = String(data: data, encoding: .utf8)?
                    .split(separator: "\n").first.map(String.init) else { return nil }
            switch tool {
            case .ytdlp:
                return line.trimmingCharacters(in: .whitespaces)
            case .ffmpeg, .ffprobe:
                // «ffmpeg version 7.1 Copyright …» → «7.1»
                let parts = line.split(separator: " ")
                guard parts.count > 2 else { return line }
                return String(parts[2].split(separator: "-").first ?? parts[2])
            case .deno:
                // «deno 2.1.4 (stable, …)» → «2.1.4»
                let parts = line.split(separator: " ")
                return parts.count > 1 ? String(parts[1]) : line
            }
        }.value
    }
}
#endif
