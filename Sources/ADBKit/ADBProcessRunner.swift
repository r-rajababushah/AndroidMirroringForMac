import Foundation
import MirroringCore

public struct CommandResult: Sendable, Equatable {
    public let exitCode: Int32
    public let stdout: String
    public let stderr: String
}

/// Safe process runner using direct `executableURL` + `[String]` arguments (zero shell interpolation).
public enum ADBProcessRunner {
    public static func run(
        executableURL: URL,
        arguments: [String],
        environment: [String: String]? = nil,
        timeoutSeconds: TimeInterval = 15.0
    ) async throws -> CommandResult {
        try Task.checkCancellation()

        let process = Process()
        process.executableURL = executableURL
        process.arguments = arguments

        if let environment {
            var merged = ProcessInfo.processInfo.environment
            for (k, v) in environment {
                merged[k] = v
            }
            process.environment = merged
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        process.standardOutput = stdoutPipe
        process.standardError = stderrPipe

        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                final class CompletionBox: @unchecked Sendable {
                    private let lock = NSLock()
                    private var completed = false
                    func tryComplete(_ block: () -> Void) {
                        lock.lock()
                        defer { lock.unlock() }
                        guard !completed else { return }
                        completed = true
                        block()
                    }
                }

                let box = CompletionBox()
                let timer = DispatchSource.makeTimerSource(queue: DispatchQueue.global(qos: .utility))
                timer.schedule(deadline: .now() + timeoutSeconds)
                timer.setEventHandler {
                    box.tryComplete {
                        if process.isRunning {
                            process.terminate()
                        }
                        continuation.resume(throwing: MirroringError.connectionTimeout(
                            endpoint: ([executableURL.lastPathComponent] + arguments).joined(separator: " ")
                        ))
                    }
                }

                process.terminationHandler = { proc in
                    timer.cancel()
                    let outData = stdoutPipe.fileHandleForReading.readDataToEndOfFile()
                    let errData = stderrPipe.fileHandleForReading.readDataToEndOfFile()
                    let outStr = String(data: outData, encoding: .utf8) ?? ""
                    let errStr = String(data: errData, encoding: .utf8) ?? ""
                    box.tryComplete {
                        continuation.resume(returning: CommandResult(
                            exitCode: proc.terminationStatus,
                            stdout: outStr,
                            stderr: errStr
                        ))
                    }
                }

                do {
                    try process.run()
                    timer.resume()
                } catch {
                    timer.cancel()
                    box.tryComplete {
                        continuation.resume(throwing: error)
                    }
                }
            }
        } onCancel: {
            if process.isRunning {
                process.terminate()
            }
        }
    }
}
