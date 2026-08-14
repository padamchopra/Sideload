import Foundation

struct CommandError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum ProcessRunner {
    @discardableResult
    static func runSync(
        executable: String,
        arguments: [String] = [],
        directory: URL? = nil,
        environment: [String: String] = AndroidEnvironment.processEnvironment()
    ) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        try process.run()
        process.waitUntilExit()

        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        let output = String(data: data, encoding: .utf8) ?? ""
        if process.terminationStatus != 0 {
            throw CommandError(message: failureMessage(executable: executable, status: process.terminationStatus, output: output))
        }
        return output
    }

    @discardableResult
    static func run(
        executable: String,
        arguments: [String] = [],
        directory: URL? = nil,
        environment: [String: String] = AndroidEnvironment.processEnvironment(),
        onOutput: (@Sendable (String) -> Void)? = nil
    ) async throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.currentDirectoryURL = directory
        process.environment = environment

        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice

        let collector = OutputCollector()
        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty, let chunk = String(data: data, encoding: .utf8), !chunk.isEmpty else { return }
            collector.append(chunk)
            onOutput?(chunk)
        }

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                process.terminationHandler = { proc in
                    pipe.fileHandleForReading.readabilityHandler = nil
                    let leftover = pipe.fileHandleForReading.readDataToEndOfFile()
                    if let chunk = String(data: leftover, encoding: .utf8), !chunk.isEmpty {
                        collector.append(chunk)
                        onOutput?(chunk)
                    }
                    let output = collector.snapshot()
                    if proc.terminationStatus == 0 {
                        continuation.resume(returning: output)
                    } else if Task.isCancelled {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(throwing: CommandError(
                            message: failureMessage(executable: executable, status: proc.terminationStatus, output: output)
                        ))
                    }
                }
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        } onCancel: {
            process.terminate()
        }
    }

    static func spawnDetached(
        executable: String,
        arguments: [String],
        environment: [String: String] = AndroidEnvironment.processEnvironment()
    ) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        process.environment = environment
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        process.qualityOfService = .userInitiated
        try process.run()
        _ = process
    }

    private static func failureMessage(executable: String, status: Int32, output: String) -> String {
        let name = URL(fileURLWithPath: executable).lastPathComponent
        let tail = output
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(separator: "\n")
            .suffix(8)
            .joined(separator: "\n")
        return "\(name) exited \(status)" + (tail.isEmpty ? "" : "\n\(tail)")
    }
}

private final class OutputCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var value = ""

    func append(_ chunk: String) {
        lock.lock()
        value += chunk
        lock.unlock()
    }

    func snapshot() -> String {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
}
