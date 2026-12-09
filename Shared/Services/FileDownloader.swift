import Foundation

/// Загрузка файлов через URLSession с отчётом о прогрессе и поддержкой отмены (async/await).
final class FileDownloader: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    static let shared = FileDownloader()

    typealias ProgressHandler = @Sendable (_ written: Int64, _ total: Int64?) -> Void

    private struct Pending {
        var continuation: CheckedContinuation<(URL, URLResponse?), Error>
        var progress: ProgressHandler
        var result: Result<URL, Error>?
    }

    private let lock = NSLock()
    private var pending: [Int: Pending] = [:]

    private var session: URLSession!

    override init() {
        super.init()
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 60
        config.timeoutIntervalForResource = 60 * 60 * 6
        config.httpMaximumConnectionsPerHost = 6
        session = URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }

    static let userAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"

    /// Скачивает файл во временную папку и возвращает его URL и ответ сервера.
    func download(from url: URL, headers: [String: String] = [:], progress: @escaping ProgressHandler) async throws -> (URL, URLResponse?) {
        var request = URLRequest(url: url)
        request.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        let task = session.downloadTask(with: request)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock {
                    pending[task.taskIdentifier] = Pending(continuation: continuation, progress: progress)
                }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    // MARK: URLSessionDownloadDelegate

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData bytesWritten: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        let handler = lock.withLock { pending[downloadTask.taskIdentifier]?.progress }
        handler?(totalBytesWritten, totalBytesExpectedToWrite > 0 ? totalBytesExpectedToWrite : nil)
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        // Файл по `location` удаляется сразу после возврата из метода — переносим его.
        let result: Result<URL, Error>
        do {
            let temp = FileManager.default.temporaryDirectory
                .appendingPathComponent("fd-\(UUID().uuidString)")
            try FileManager.default.moveItem(at: location, to: temp)
            result = .success(temp)
        } catch {
            result = .failure(error)
        }
        lock.withLock { pending[downloadTask.taskIdentifier]?.result = result }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        guard let entry = lock.withLock({ pending.removeValue(forKey: task.taskIdentifier) }) else { return }
        if let error {
            if case .success(let temp)? = entry.result { try? FileManager.default.removeItem(at: temp) }
            entry.continuation.resume(throwing: error)
            return
        }
        if let http = task.response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            if case .success(let temp)? = entry.result { try? FileManager.default.removeItem(at: temp) }
            entry.continuation.resume(throwing: EngineError("Сервер ответил кодом \(http.statusCode)"))
            return
        }
        switch entry.result {
        case .success(let url)?: entry.continuation.resume(returning: (url, task.response))
        case .failure(let error)?: entry.continuation.resume(throwing: error)
        case nil: entry.continuation.resume(throwing: EngineError("Файл не получен"))
        }
    }
}
