#if os(macOS)
import Foundation

/// Запуск внешней программы с полным сбором вывода и поддержкой отмены.
enum ProcessRunner {
    struct Output: Sendable {
        var status: Int32
        var stdout: Data
        var stderr: String
    }

    static func run(_ executable: URL, _ arguments: [String], environment: [String: String]? = nil,
                    currentDirectory: URL? = nil) async throws -> Output {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        if let environment { process.environment = environment }
        if let currentDirectory { process.currentDirectoryURL = currentDirectory }
        let out = Pipe()
        let err = Pipe()
        process.standardOutput = out
        process.standardError = err
        process.standardInput = FileHandle.nullDevice

        do {
            try process.run()
        } catch {
            throw EngineError("Не удалось запустить \(executable.lastPathComponent): \(error.localizedDescription)")
        }

        // Читаем оба канала параллельно, иначе процесс может зависнуть на переполненном буфере.
        let outTask = Task.detached { out.fileHandleForReading.readDataToEndOfFile() }
        let errTask = Task.detached { err.fileHandleForReading.readDataToEndOfFile() }

        return await withTaskCancellationHandler {
            let stdout = await outTask.value
            let stderr = await errTask.value
            process.waitUntilExit()
            return Output(status: process.terminationStatus, stdout: stdout,
                          stderr: String(decoding: stderr, as: UTF8.self))
        } onCancel: {
            if process.isRunning { process.terminate() }
        }
    }
}
#endif
