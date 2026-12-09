#if os(macOS)
import Foundation

/// Локальный движок для macOS: запускает yt-dlp (поддерживает 1000+ сайтов).
struct YtDlpEngine: DownloadEngine {
    let binary: URL
    let ffmpeg: URL?
    let cookiesBrowser: String?

    func run(_ request: EngineRequest, report: @escaping @Sendable (EngineUpdate) -> Void) async throws -> [URL] {
        report(.resolving)

        let process = Process()
        process.executableURL = binary
        process.arguments = arguments(for: request)
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = [YtDlpManager.binDirectory.path, "/opt/homebrew/bin", "/usr/local/bin", env["PATH"] ?? "/usr/bin:/bin"]
            .joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        process.environment = env
        process.currentDirectoryURL = request.destination

        let stdout = Pipe()
        let stderr = Pipe()
        process.standardOutput = stdout
        process.standardError = stderr
        process.standardInput = FileHandle.nullDevice

        let state = ParseState()

        let outReader = Task.detached {
            for try await line in stdout.fileHandleForReading.bytes.lines {
                state.handle(line: line, report: report)
            }
        }
        let errReader = Task.detached {
            for try await line in stderr.fileHandleForReading.bytes.lines {
                state.handleError(line: line)
            }
        }

        do {
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                    process.terminationHandler = { _ in continuation.resume() }
                    do {
                        try process.run()
                    } catch {
                        process.terminationHandler = nil
                        continuation.resume(throwing: EngineError("Не удалось запустить yt-dlp: \(error.localizedDescription)"))
                    }
                }
            } onCancel: {
                if process.isRunning { process.terminate() }
            }
        } catch {
            // Процесс не стартовал: закрываем каналы, чтобы читатели получили EOF.
            try? stdout.fileHandleForWriting.close()
            try? stderr.fileHandleForWriting.close()
            outReader.cancel()
            errReader.cancel()
            throw error
        }

        _ = try? await outReader.value
        _ = try? await errReader.value
        try Task.checkCancellation()

        let files = state.files.filter { FileManager.default.fileExists(atPath: $0.path) }
        if process.terminationStatus != 0 || files.isEmpty {
            var message = state.errorMessage ?? "yt-dlp завершился с кодом \(process.terminationStatus)"
            if message.contains("Requested format is not available") {
                message = ffmpeg == nil
                    ? "Нужен ffmpeg: YouTube отдаёт видео и звук отдельно. Откройте Настройки → «Установить недостающее»."
                    : "Подходящий формат не найден. Обновите компоненты в Настройках и попробуйте другое качество."
            }
            throw EngineError(message)
        }
        return files
    }

    private func arguments(for request: EngineRequest) -> [String] {
        var args = [
            "--newline", "--progress", "--no-simulate", "--no-playlist", "--no-mtime",
            "--progress-template",
            "download:FDPROG %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s",
            "--print", "before_dl:FDTITLE %(title)s",
            "--print", "before_dl:FDTHUMB %(thumbnail)s",
            "--print", "after_move:FDFILE %(filepath)s",
            "-P", request.destination.path,
            "-o", "%(title).150B [%(id)s].%(ext)s",
        ]
        if let ffmpeg {
            args += ["--ffmpeg-location", ffmpeg.path]
        }
        if let cookiesBrowser, !cookiesBrowser.isEmpty {
            args += ["--cookies-from-browser", cookiesBrowser]
        }

        switch request.mode {
        case .audio:
            if ffmpeg != nil {
                args += ["-f", "ba/b", "-x", "--audio-format", "mp3", "--audio-quality", "0"]
            } else {
                args += ["-f", "ba[ext=m4a]/ba"]
            }
        case .video:
            let sort = request.quality.maxHeight.map { "res:\($0),vcodec:h264,acodec:m4a" } ?? "res,vcodec:h264,acodec:m4a"
            if ffmpeg != nil {
                args += ["-f", "bv*+ba/b/bv*", "-S", sort, "--merge-output-format", "mp4"]
            } else {
                // Без ffmpeg нельзя склеить отдельные дорожки — берём лучший единый файл.
                args += ["-f", "b/w", "-S", sort]
            }
        }
        args.append(request.url.absoluteString)
        return args
    }

    /// Разбор вывода yt-dlp (вызывается из фоновых задач).
    private final class ParseState: @unchecked Sendable {
        private let lock = NSLock()
        private var _files: [URL] = []
        private var _error: String?
        private var startedDownload = false

        var files: [URL] { lock.withLock { _files } }
        var errorMessage: String? { lock.withLock { _error } }

        func handle(line: String, report: @Sendable (EngineUpdate) -> Void) {
            if line.hasPrefix("FDPROG ") {
                let parts = line.dropFirst(7).split(separator: " ").map(String.init)
                guard parts.count >= 3 else { return }
                let written = Int64(Double(parts[0]) ?? 0)
                let total: Int64? = Double(parts[1]).map { Int64($0) } ?? Double(parts[2]).map { Int64($0) }
                let first = lock.withLock { () -> Bool in
                    defer { startedDownload = true }
                    return !startedDownload
                }
                if first { report(.downloading) }
                let fraction = total.flatMap { $0 > 0 ? min(Double(written) / Double($0), 1) : nil }
                report(.progress(fraction: fraction, written: written, total: total))
            } else if line.hasPrefix("FDTITLE ") {
                let title = String(line.dropFirst(8))
                if title != "NA" { report(.title(title)) }
            } else if line.hasPrefix("FDTHUMB ") {
                if let url = URL(string: String(line.dropFirst(8))), url.scheme?.hasPrefix("http") == true {
                    report(.thumbnail(url))
                }
            } else if line.hasPrefix("FDFILE ") {
                let path = String(line.dropFirst(7))
                lock.withLock { _files.append(URL(fileURLWithPath: path)) }
            } else if line.hasPrefix("[Merger]") || line.hasPrefix("[ExtractAudio]") || line.hasPrefix("[VideoConvertor]") {
                report(.processing)
            }
        }

        func handleError(line: String) {
            guard line.hasPrefix("ERROR:") else { return }
            var message = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            if message.contains("login") || message.contains("cookies") {
                message += "\n\nПодсказка: включите «Cookies из браузера» в настройках."
            }
            lock.withLock { _error = message }
        }
    }
}
#endif
