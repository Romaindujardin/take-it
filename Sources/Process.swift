import Foundation

// MARK: - Tool discovery

enum ToolLocator {
    static func find(_ name: String, override: String) -> String? {
        var candidates: [String] = []
        if !override.trimmingCharacters(in: .whitespaces).isEmpty {
            candidates.append((override as NSString).expandingTildeInPath)
        }
        if let resources = Bundle.main.resourceURL?.path {
            candidates.append("\(resources)/bin/\(name)")
        }
        if let path = ProcessInfo.processInfo.environment["PATH"] {
            for directory in path.split(separator: ":") where !directory.isEmpty {
                candidates.append("\(directory)/\(name)")
            }
        }
        candidates.append(contentsOf: [
            "/opt/homebrew/bin/\(name)",
            "/usr/local/bin/\(name)",
            "/usr/bin/\(name)",
            "/bin/\(name)"
        ])
        for candidate in candidates where FileManager.default.isExecutableFile(atPath: candidate) {
            return candidate
        }
        return nil
    }

    /// Synchronous run for short version checks.
    static func capture(_ executable: String, _ arguments: [String]) -> (status: Int32, output: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe
        process.standardInput = FileHandle.nullDevice
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (environment["PATH"] ?? "")
        process.environment = environment
        do {
            try process.run()
        } catch {
            return (-1, error.localizedDescription)
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}

// MARK: - Streaming subprocess

final class LineProcess {
    private let process = Process()
    private let handlerQueue = DispatchQueue(label: "com.romain.takeit.lines")
    private var stdoutBuffer = Data()
    private var stderrBuffer = Data()
    private var stdoutPipe: Pipe?
    private var stderrPipe: Pipe?
    private var stdoutHandle: FileHandle?
    private var stderrHandle: FileHandle?
    private(set) var isRunning = false
    private var exitHandler: ((Int32) -> Void)?

    func launch(executable: String,
                arguments: [String],
                environment: [String: String]? = nil,
                onLine: @escaping (String, Bool) -> Void,
                onExit: @escaping (Int32) -> Void) {
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = arguments

        let outPipe = Pipe()
        let errPipe = Pipe()
        stdoutPipe = outPipe
        stderrPipe = errPipe
        process.standardOutput = outPipe
        process.standardError = errPipe
        process.standardInput = FileHandle.nullDevice

        var env = ProcessInfo.processInfo.environment
        env["PATH"] = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:" + (env["PATH"] ?? "")
        env["PYTHONUNBUFFERED"] = "1"
        if let environment {
            for (key, value) in environment { env[key] = value }
        }
        process.environment = env

        exitHandler = onExit

        outPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            self.handlerQueue.async { self.consume(data, isError: false, onLine: onLine) }
        }
        errPipe.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            guard let self else { return }
            self.handlerQueue.async { self.consume(data, isError: true, onLine: onLine) }
        }

        process.terminationHandler = { [weak self] finished in
            guard let self else { return }
            self.isRunning = false
            // Drain whatever is left in the buffers.
            self.stdoutHandle = outPipe.fileHandleForReading
            self.stderrHandle = errPipe.fileHandleForReading
            outPipe.fileHandleForReading.readabilityHandler = nil
            errPipe.fileHandleForReading.readabilityHandler = nil
            let restOut = outPipe.fileHandleForReading.readDataToEndOfFile()
            let restErr = errPipe.fileHandleForReading.readDataToEndOfFile()
            self.handlerQueue.async {
                self.consume(restOut, isError: false, onLine: onLine, flush: true)
                self.consume(restErr, isError: true, onLine: onLine, flush: true)
                let status = finished.terminationStatus
                DispatchQueue.main.async {
                    self.exitHandler?(status)
                }
            }
        }

        do {
            try process.run()
            isRunning = true
        } catch {
            isRunning = false
            DispatchQueue.main.async { onExit(-1) }
            return
        }
    }

    private func consume(_ data: Data, isError: Bool, onLine: @escaping (String, Bool) -> Void, flush: Bool = false) {
        if data.isEmpty && !flush { return }
        var buffer = isError ? stderrBuffer : stdoutBuffer
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 0x0A) {
            let lineData = buffer[buffer.startIndex..<newline]
            buffer = buffer[buffer.index(after: newline)...]
            if let line = String(data: lineData, encoding: .utf8) {
                onLine(line.trimmingCharacters(in: .newlines), isError)
            }
        }
        if flush, !buffer.isEmpty, let line = String(data: buffer, encoding: .utf8) {
            onLine(line.trimmingCharacters(in: .newlines), isError)
            buffer.removeAll()
        }
        if isError { stderrBuffer = buffer } else { stdoutBuffer = buffer }
    }

    func terminate() {
        guard process.isRunning else { return }
        process.terminate()
        // Give the process a moment, then make sure it is gone.
        let pid = process.processIdentifier
        DispatchQueue.global().asyncAfter(deadline: .now() + 2.0) {
            if kill(pid, 0) == 0 { kill(pid, SIGKILL) }
        }
    }
}
