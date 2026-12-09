#if os(macOS)
import Foundation
import Observation

/// Поиск, установка и обновление yt-dlp на macOS.
@MainActor
@Observable
final class YtDlpManager {
    static let shared = YtDlpManager()

    enum Status: Equatable {
        case checking
        case missing
        case installing(Double?)
        case ready(version: String, managed: Bool)
        case failed(String)
    }

    private(set) var status: Status = .checking
    private(set) var binaryURL: URL?
    private(set) var ffmpegURL: URL?

    static let downloadURL = URL(string: "https://github.com/yt-dlp/yt-dlp/releases/latest/download/yt-dlp_macos")!

    private var managedBinary: URL {
        Storage.supportDirectory.appendingPathComponent("bin", isDirectory: true).appendingPathComponent("yt-dlp")
    }

    private init() {
        Task { await refresh() }
    }

    var isReady: Bool {
        if case .ready = status { return true }
        return false
    }

    func refresh() async {
        status = .checking
        let fm = FileManager.default
        let candidates = [managedBinary.path, "/opt/homebrew/bin/yt-dlp", "/usr/local/bin/yt-dlp"]
        binaryURL = candidates.first { fm.isExecutableFile(atPath: $0) }.map(URL.init(fileURLWithPath:))
        ffmpegURL = ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg",
                     Storage.supportDirectory.appendingPathComponent("bin/ffmpeg").path]
            .first { fm.isExecutableFile(atPath: $0) }
            .map(URL.init(fileURLWithPath:))

        guard let binaryURL else {
            status = .missing
            return
        }
        let version = await Self.runVersion(binaryURL)
        status = .ready(version: version ?? "?", managed: binaryURL == managedBinary)
    }

    /// Скачивает самостоятельную сборку yt-dlp для macOS с GitHub.
    func install() async {
        status = .installing(nil)
        do {
            let (temp, _) = try await FileDownloader.shared.download(from: Self.downloadURL) { written, total in
                let fraction = total.map { Double(written) / Double($0) }
                Task { @MainActor in YtDlpManager.shared.status = .installing(fraction) }
            }
            let fm = FileManager.default
            try fm.createDirectory(at: managedBinary.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: managedBinary.path) { try fm.removeItem(at: managedBinary) }
            try fm.moveItem(at: temp, to: managedBinary)
            try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: managedBinary.path)
            removexattr(managedBinary.path, "com.apple.quarantine", 0)
            await refresh()
        } catch {
            status = .failed("Не удалось скачать yt-dlp: \(error.localizedDescription)")
        }
    }

    private nonisolated static func runVersion(_ binary: URL) async -> String? {
        await Task.detached {
            let process = Process()
            process.executableURL = binary
            process.arguments = ["--version"]
            let pipe = Pipe()
            process.standardOutput = pipe
            process.standardError = FileHandle.nullDevice
            do { try process.run() } catch { return nil }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            process.waitUntilExit()
            return String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines)
        }.value
    }
}
#endif
