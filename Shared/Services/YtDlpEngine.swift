#if os(macOS)
import Foundation

/// Локальный движок для macOS: запускает yt-dlp (поддерживает 1000+ сайтов).
struct YtDlpEngine: DownloadEngine {
    let binary: URL
    let ffmpeg: URL?
    let cookiesBrowser: String?

    // MARK: - Окружение

    private var environment: [String: String] {
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = [YtDlpManager.binDirectory.path, YtDlpManager.bundledDirectory.path,
                       "/opt/homebrew/bin", "/usr/local/bin", env["PATH"] ?? "/usr/bin:/bin"]
            .joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        env["PYTHONIOENCODING"] = "utf-8"
        return env
    }

    private func commonArguments(context: PageContext?) -> [String] {
        var args = ["--no-warnings"]
        if let ffmpeg { args += ["--ffmpeg-location", ffmpeg.path] }
        if let context {
            args += ["--referer", context.pageURL.absoluteString, "--user-agent", context.userAgent]
            if let origin = Self.origin(of: context.pageURL) {
                args += ["--add-header", "Origin: \(origin)"]
            }
            if let cookies = context.cookiesFile { args += ["--cookies", cookies.path] }
        } else if let cookiesBrowser, !cookiesBrowser.isEmpty {
            args += ["--cookies-from-browser", cookiesBrowser]
        }
        return args
    }

    private static func origin(of url: URL) -> String? {
        guard let scheme = url.scheme, let host = url.host else { return nil }
        return url.port.map { "\(scheme)://\(host):\($0)" } ?? "\(scheme)://\(host)"
    }

    // MARK: - Анализ

    func analyze(_ request: EngineRequest, context: PageContext?) async throws -> MediaAnalysis {
        let args = commonArguments(context: context)
            + ["-J", "--flat-playlist", "--no-playlist", request.url.absoluteString]
        let output = try await ProcessRunner.run(binary, args, environment: environment)
        guard output.status == 0,
              let json = try? JSONSerialization.jsonObject(with: output.stdout) as? [String: Any] else {
            throw Self.classify(Self.lastError(in: output.stderr) ?? "yt-dlp не смог разобрать ссылку", hasFFmpeg: ffmpeg != nil)
        }
        return FormatCatalog.analysis(from: json, mode: request.mode, canMerge: ffmpeg != nil)
    }

    // MARK: - Загрузка

    func run(_ request: EngineRequest, option: DownloadOption?, context: PageContext?,
             report: @escaping @Sendable (EngineUpdate) -> Void) async throws -> [URL] {
        report(.resolving)

        let process = Process()
        process.executableURL = binary
        process.arguments = arguments(for: request, option: option, context: context)
        process.environment = environment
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
            throw Self.classify(state.errorMessage ?? "yt-dlp завершился с кодом \(process.terminationStatus)",
                                hasFFmpeg: ffmpeg != nil)
        }
        return files
    }

    private func arguments(for request: EngineRequest, option: DownloadOption?, context: PageContext?) -> [String] {
        var args = commonArguments(context: context) + [
            "--newline", "--progress", "--no-simulate", "--no-mtime",
            "--progress-template",
            "download:FDPROG %(progress.downloaded_bytes)s %(progress.total_bytes)s %(progress.total_bytes_estimate)s",
            "--print", "before_dl:FDTITLE %(title)s",
            "--print", "before_dl:FDTHUMB %(thumbnail)s",
            "--print", "after_move:FDFILE %(filepath)s",
            "-P", request.destination.path,
            "-o", "%(title).150B [%(id)s].%(ext)s",
        ]

        // Какой элемент страницы качать
        if let item = option?.playlistItem {
            args += ["--yes-playlist", "--playlist-items", String(item)]
        } else if option?.id == FormatCatalog.allItemsID {
            args += ["--yes-playlist"]
        } else {
            args += ["--no-playlist"]
        }

        // Формат
        if let option, let selector = option.formatSelector {
            args += ["-f", selector]
            if option.extractMP3 {
                args += ["-x", "--audio-format", "mp3", "--audio-quality", "0"]
            }
        } else {
            switch request.mode {
            case .audio:
                if ffmpeg != nil {
                    args += ["-f", "ba/b", "-x", "--audio-format", "mp3", "--audio-quality", "0"]
                } else {
                    args += ["-f", "ba[ext=m4a]/ba/b"]
                }
            case .video:
                // «Оригинал»: лучший поток как есть, без перекодирования.
                args += ["-f", ffmpeg != nil ? "bv*+ba/b/bv*" : "b/w"]
                if let height = request.quality.maxHeight {
                    args += ["-S", "res:\(height)"]
                }
            }
        }
        // Склейка без перекодирования; mkv — если кодеки не помещаются в mp4.
        args += ["--merge-output-format", "mp4/mkv"]

        args.append((option?.mediaURL ?? request.url).absoluteString)
        return args
    }

    // MARK: - Ошибки

    private static func lastError(in stderr: String) -> String? {
        stderr.split(separator: "\n").last { $0.hasPrefix("ERROR:") }
            .map { $0.dropFirst(6).trimmingCharacters(in: .whitespaces) }
    }

    static func classify(_ raw: String, hasFFmpeg: Bool) -> EngineError {
        let text = raw.lowercased()
        if text.contains("drm") {
            return EngineError("Видео защищено DRM (лицензионной защитой правообладателя). Такие видео скачать нельзя.", kind: .drm)
        }
        if text.contains("unsupported url") || text.contains("no video formats found")
            || text.contains("unable to extract") || text.contains("generic") {
            return EngineError("Сайт не распознан напрямую — ищем видео на странице…", kind: .unsupported)
        }
        if text.contains("sign in") || text.contains("login") || text.contains("log in")
            || text.contains("cookies") || text.contains("private") || text.contains("401") || text.contains("403") {
            return EngineError("Нужен вход в аккаунт. Откройте страницу во встроенном браузере, войдите и запустите видео.\n\n\(raw)",
                               kind: .loginRequired)
        }
        if text.contains("requested format is not available") {
            return EngineError(hasFFmpeg
                               ? "Подходящий формат не найден. Нажмите в Настройках «Обновить yt-dlp» и попробуйте ещё раз."
                               : "Не найден ffmpeg: видео и звук идут отдельно. Переустановите приложение из последнего DMG.")
        }
        return EngineError(raw)
    }

    // MARK: - Разбор вывода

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
            let message = line.dropFirst(6).trimmingCharacters(in: .whitespaces)
            lock.withLock { _error = message }
        }
    }
}
#endif
