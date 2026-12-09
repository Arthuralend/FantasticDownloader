import Foundation

/// Swift-обёртка над встроенным Python (FDPython): задания, события, отмена.
final class PythonHost: @unchecked Sendable {
    static let shared = PythonHost()

    typealias Event = [String: Any]

    private final class Job {
        let onEvent: (Event) -> Void
        var continuation: CheckedContinuation<Event, Error>?
        init(onEvent: @escaping (Event) -> Void, continuation: CheckedContinuation<Event, Error>) {
            self.onEvent = onEvent
            self.continuation = continuation
        }
    }

    private let lock = NSLock()
    private var jobs: [String: Job] = [:]

    private init() {
        FDPython.setEventHandler { [weak self] json in
            self?.dispatch(json)
        }
    }

    /// Выполняет действие в fd_bridge. Промежуточные события приходят в onEvent,
    /// итоговое («info» / «done») возвращается.
    func call(_ request: [String: Any], onEvent: @escaping @Sendable (Event) -> Void = { _ in }) async throws -> Event {
        let id = UUID().uuidString
        let data = try JSONSerialization.data(withJSONObject: request)
        let json = String(decoding: data, as: UTF8.self)

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { jobs[id] = Job(onEvent: onEvent, continuation: continuation) }
                // Python и JavaScriptCore нужен большой стек.
                let thread = Thread { [weak self] in
                    FDPython.runJob(id, request: json)
                    self?.resume(id, with: .failure(EngineError("Встроенный движок завершился без ответа")))
                }
                thread.stackSize = 16 << 20
                thread.qualityOfService = .userInitiated
                thread.start()
            }
        } onCancel: {
            FDPython.cancelJob(id)
        }
    }

    private func dispatch(_ json: String) {
        guard let data = json.data(using: .utf8),
              let event = (try? JSONSerialization.jsonObject(with: data)) as? Event,
              let id = event["job"] as? String,
              let job = lock.withLock({ jobs[id] }) else { return }

        switch event["event"] as? String {
        case "info", "done":
            resume(id, with: .success(event))
        case "error":
            let message = event["message"] as? String ?? "Ошибка загрузки"
            resume(id, with: .failure(EngineError.fromYtDlp(message)))
        case "cancelled":
            resume(id, with: .failure(CancellationError()))
        default:
            job.onEvent(event)
        }
    }

    private func resume(_ id: String, with result: Result<Event, Error>) {
        let continuation = lock.withLock { () -> CheckedContinuation<Event, Error>? in
            let c = jobs[id]?.continuation
            jobs[id] = nil
            return c
        }
        continuation?.resume(with: result)
    }
}
