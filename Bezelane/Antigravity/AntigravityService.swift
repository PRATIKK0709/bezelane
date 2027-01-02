import Foundation
import Darwin

nonisolated enum AgyLocator {
    static func find() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            ProcessInfo.processInfo.environment["BEZELANE_AGY"] ?? "",
            "\(home)/.local/bin/agy",
            "\(home)/.gemini/bin/agy",
            "/opt/homebrew/bin/agy",
            "/usr/local/bin/agy",
            "/Applications/Antigravity.app/Contents/Resources/app/bin/agy"
        ]
        if let hit = candidates.first(where: { !$0.isEmpty && fm.isExecutableFile(atPath: $0) }) {
            return hit
        }

        // Last resort: ask the login shell where agy lives.
        let shell = Process()
        let pipe = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
        shell.arguments = ["-lic", "command -v agy"]
        shell.standardOutput = pipe
        shell.standardError = FileHandle.nullDevice
        shell.standardInput = FileHandle.nullDevice
        guard (try? shell.run()) != nil else { return nil }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        shell.waitUntilExit()
        let lines = String(decoding: data, as: UTF8.self).split(separator: "\n")
        return lines.last.map(String.init).flatMap { fm.isExecutableFile(atPath: $0) ? $0 : nil }
    }
}

nonisolated enum AntigravityService {
    private struct CLIResponse: Decodable {
        struct Command: Decodable {
            struct Payload: Decodable {
                struct Group: Decodable {
                    struct Bucket: Decodable {
                        var id: String
                        var name: String
                        var description: String?
                        var window: String
                        var remaining_fraction: Double
                        var reset_time: String?
                    }
                    var name: String
                    var description: String?
                    var buckets: [Bucket]
                }
                var groups: [Group]?
            }
            var data: Payload?
        }
        var status: String?
        var command: Command?
    }

    static let harnessEnvironmentKeys = [
        "AGY_ACP_FORCE_FILE_STORAGE",
        "AGY_CLI_TOKEN_SEEDED",
        "ANTIGRAVITY_APP_DATA_DIR",
        "ANTIGRAVITY_AGENT",
        "ANTIGRAVITY_AGENTAPI_EXE",
        "ANTIGRAVITY_LS_ADDRESS",
        "ANTIGRAVITY_CSRF_TOKEN",
        "ANTIGRAVITY_LS_VERSION",
        "ANTIGRAVITY_CONVERSATION_ID",
        "ANTIGRAVITY_ROOT_CONVERSATION_ID",
        "ANTIGRAVITY_TRAJECTORY_ID",
        "ANTIGRAVITY_SOURCE_METADATA",
        "GEMINI_HOME"
    ]

    static func isSafeChildDirectory(_ path: String, under root: URL, expectedName: String? = nil) -> Bool {
        let stdRoot = root.standardizedFileURL
        var rootSt = stat()
        if lstat(stdRoot.path, &rootSt) == 0, (rootSt.st_mode & S_IFMT) != S_IFDIR {
            return false
        }

        let resolvedRoot = stdRoot.resolvingSymlinksInPath().standardizedFileURL
        let rawURL = URL(fileURLWithPath: path).standardizedFileURL
        let name = rawURL.lastPathComponent
        guard !rawURL.pathComponents.contains(".."),
              !name.isEmpty, name != ".", name != ".." else { return false }
        if let expectedName, name != expectedName { return false }

        var targetSt = stat()
        if lstat(rawURL.path, &targetSt) == 0, (targetSt.st_mode & S_IFMT) != S_IFDIR {
            return false
        }

        let rawParent = rawURL.deletingLastPathComponent().standardizedFileURL
        guard rawParent.path == stdRoot.path,
              rawParent.resolvingSymlinksInPath().standardizedFileURL.path == resolvedRoot.path else {
            return false
        }

        let resolvedTarget = rawURL.resolvingSymlinksInPath().standardizedFileURL
        return resolvedTarget.lastPathComponent == name
            && resolvedTarget.deletingLastPathComponent().path == resolvedRoot.path
    }

    static func isValidManagedHome(_ path: String, id: UUID, under root: URL) -> Bool {
        isSafeChildDirectory(path, under: root, expectedName: id.uuidString)
    }

    static func validatedHome(for account: AgyAccount, managedRoot: URL, systemHome: String) -> String? {
        if account.isSystem {
            let expected = URL(fileURLWithPath: systemHome).standardizedFileURL.path
            let actual = URL(fileURLWithPath: account.home).standardizedFileURL.path
            return actual == expected ? expected : nil
        }
        let stdPath = URL(fileURLWithPath: account.home).standardizedFileURL.path
        return isValidManagedHome(stdPath, id: account.id, under: managedRoot) ? stdPath : nil
    }

    static func fetch(binary: String, account: AgyAccount, managedRoot: URL, systemHome: String) async -> (AgyAccount, AntigravityStats) {
        var account = account
        var stats = AntigravityStats()
        do {
            guard let statusHome = validatedHome(for: account, managedRoot: managedRoot, systemHome: systemHome) else {
                throw AntigravityError(message: "Invalid Antigravity account directory.")
            }
            let statusResult = try await run(binary, args: ["login", "--status"],
                                             home: statusHome, isSystem: account.isSystem, timeout: 10)
            guard statusResult.status == 0 else {
                let msg = account.isSystem
                    ? "Signed out. Run agy login in Terminal."
                    : "Signed out. Remove this account and add it again."
                throw AntigravityError(message: msg)
            }
            let parsed = parseLoginStatus(statusResult.stdout)
            stats.account = parsed
            if let email = parsed?.email { account.email = email }
            if let method = parsed?.authMethod { account.authMethod = method }

            guard let usageHome = validatedHome(for: account, managedRoot: managedRoot, systemHome: systemHome) else {
                throw AntigravityError(message: "Invalid Antigravity account directory.")
            }
            let usageResult = try await run(binary, args: ["usage", "--json"],
                                            home: usageHome, isSystem: account.isSystem, timeout: 25)
            guard usageResult.status == 0 else {
                let reason = usageResult.stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                throw AntigravityError(message: reason.isEmpty ? "Could not fetch Antigravity usage." : reason)
            }
            guard let data = usageResult.stdout.data(using: .utf8) else {
                throw AntigravityError(message: "Unreadable usage output from agy.")
            }
            stats.groups = try parseUsageJSON(data)
            stats.updated = Date()
        } catch {
            stats.error = error.localizedDescription
        }
        return (account, stats)
    }

    static func isSystemSignedIn(binary: String, home: String) async -> Bool {
        let result = try? await run(binary, args: ["login", "--status"],
                                    home: home, isSystem: true, timeout: 8)
        return result?.status == 0
    }

    static func logout(binary: String, account: AgyAccount, managedRoot: URL) async {
        guard !account.isSystem,
              isValidManagedHome(account.home, id: account.id, under: managedRoot) else { return }
        _ = try? await run(binary, args: ["logout"], home: account.home, isSystem: false, timeout: 10)
    }

    static func parseLoginStatus(_ output: String) -> AntigravityAccount? {
        let trimmed = output.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix("Signed in as ") else { return nil }
        let rest = String(trimmed.dropFirst("Signed in as ".count))
        if let open = rest.lastIndex(of: "("),
           let close = rest.lastIndex(of: ")"),
           open < close {
            let email = rest[..<open].trimmingCharacters(in: .whitespaces)
            let method = rest[rest.index(after: open)..<close].trimmingCharacters(in: .whitespaces)
            guard !email.isEmpty else { return nil }
            return AntigravityAccount(email: email, authMethod: method)
        }
        let email = rest.trimmingCharacters(in: CharacterSet(charactersIn: ". ").union(.whitespaces))
        return email.isEmpty ? nil : AntigravityAccount(email: email, authMethod: "Google")
    }

    static func parseUsageJSON(_ data: Data) throws -> [AntigravityGroup] {
        let decoded = try JSONDecoder().decode(CLIResponse.self, from: data)
        let groups = decoded.command?.data?.groups ?? []
        return groups.map { group in
            let buckets = group.buckets.map { bucket in
                AntigravityBucket(
                    id: bucket.id,
                    name: bucket.name,
                    description: bucket.description ?? "",
                    window: bucket.window,
                    remainingFraction: bucket.remaining_fraction,
                    resetsAt: parseISO8601(bucket.reset_time)
                )
            }
            .sorted { lhs, rhs in
                windowRank(lhs.window) < windowRank(rhs.window)
            }
            return AntigravityGroup(
                name: group.name,
                description: group.description ?? "",
                buckets: buckets
            )
        }
    }

    private static func windowRank(_ window: String) -> Int {
        switch window.lowercased() {
        case "5h": return 0
        case "weekly": return 1
        default: return 2
        }
    }

    private static func parseISO8601(_ text: String?) -> Double? {
        guard let text, !text.isEmpty else { return nil }
        let withFractional = ISO8601DateFormatter()
        withFractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = withFractional.date(from: text) {
            return date.timeIntervalSince1970
        }
        let standard = ISO8601DateFormatter()
        standard.formatOptions = [.withInternetDateTime]
        return standard.date(from: text)?.timeIntervalSince1970
    }

    static func environment(binary: String, home: String, isSystem: Bool) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        for key in harnessEnvironmentKeys + [
            "AGY_CLI_FORCE_FILE_TOKEN_STORAGE",
            "BROWSER",
            "SSH_CONNECTION",
            "SSH_TTY",
            "SSH_CLIENT"
        ] {
            env.removeValue(forKey: key)
        }
        env["HOME"] = home
        env["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        if !isSystem {
            // Force isolated per-HOME file token storage instead of shared macOS Keychain.
            env["AGY_CLI_FORCE_FILE_TOKEN_STORAGE"] = "1"
        }
        let binDir = URL(fileURLWithPath: binary).deletingLastPathComponent().path
        env["PATH"] = [binDir, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
                       env["PATH"] ?? ""].joined(separator: ":")
        return env
    }

    private final class PipeCollector: @unchecked Sendable {
        private let queue: DispatchQueue
        private let outPipe: Pipe
        private let errPipe: Pipe
        private var outSource: DispatchSourceRead?
        private var errSource: DispatchSourceRead?
        private var outData = Data()
        private var errData = Data()
        private var finished = false
        private var remainingCancels = 0
        private var onChunk: ((Bool, Data) -> Void)?
        private var onFinish: ((Data, Data) -> Void)?

        init(queue: DispatchQueue, outPipe: Pipe, errPipe: Pipe, onChunk: ((Bool, Data) -> Void)? = nil) {
            self.queue = queue
            self.outPipe = outPipe
            self.errPipe = errPipe
            self.onChunk = onChunk
        }

        func start() {
            outSource = makeSource(for: outPipe.fileHandleForReading, isStdErr: false)
            errSource = makeSource(for: errPipe.fileHandleForReading, isStdErr: true)
            outSource?.resume()
            errSource?.resume()
        }

        func finish(completion: @escaping (Data, Data) -> Void) {
            queue.async {
                guard !self.finished else { return }
                self.finished = true
                self.onChunk = nil
                self.onFinish = completion
                if self.outSource != nil {
                    _ = self.drainAvailable(from: self.outPipe.fileHandleForReading, intoErr: false)
                }
                if self.errSource != nil {
                    _ = self.drainAvailable(from: self.errPipe.fileHandleForReading, intoErr: true)
                }
                self.outSource?.cancel()
                self.errSource?.cancel()
                if self.remainingCancels == 0, let finish = self.onFinish {
                    self.onFinish = nil
                    finish(self.outData, self.errData)
                }
            }
        }

        func abort() {
            queue.async {
                guard !self.finished else { return }
                self.finished = true
                self.onChunk = nil
                self.onFinish = nil
                self.outSource?.cancel()
                self.errSource?.cancel()
            }
        }

        private func makeSource(for handle: FileHandle, isStdErr: Bool) -> DispatchSourceRead {
            let fd = handle.fileDescriptor
            let flags = fcntl(fd, F_GETFL)
            if flags >= 0 {
                _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
            }
            let source = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
            remainingCancels += 1
            source.setEventHandler { [weak self, weak source] in
                guard let self, !self.finished else { return }
                let (appended, eof) = self.drainAvailable(from: handle, intoErr: isStdErr)
                if appended {
                    self.onChunk?(isStdErr, isStdErr ? self.errData : self.outData)
                }
                if eof {
                    source?.cancel()
                }
            }
            source.setCancelHandler {
                try? handle.close()
                if isStdErr { self.errSource = nil } else { self.outSource = nil }
                self.remainingCancels -= 1
                if self.remainingCancels == 0, let finish = self.onFinish {
                    self.onFinish = nil
                    finish(self.outData, self.errData)
                }
            }
            return source
        }

        private func drainAvailable(from handle: FileHandle, intoErr: Bool) -> (appended: Bool, eof: Bool) {
            let fd = handle.fileDescriptor
            guard fd >= 0 else { return (false, true) }
            var buffer = [UInt8](repeating: 0, count: 8192)
            var appended = false
            while true {
                let count = Darwin.read(fd, &buffer, buffer.count)
                if count > 0 {
                    if intoErr { errData.append(buffer, count: count) }
                    else { outData.append(buffer, count: count) }
                    appended = true
                } else if count == 0 {
                    return (appended, true)
                } else if errno == EINTR {
                    continue
                } else {
                    return (appended, false)
                }
            }
        }
    }

    private final class ProcessRunState: @unchecked Sendable {
        let lock = NSLock()
        var finished = false
        var timedOut = false
        var timeoutItem: DispatchWorkItem?
        var killItem: DispatchWorkItem?
    }

    static func run(_ binary: String, args: [String], home: String, isSystem: Bool,
                    timeout: TimeInterval) async throws -> (status: Int32, stdout: String, stderr: String) {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let outPipe = Pipe()
            let errPipe = Pipe()
            let state = ProcessRunState()
            let queue = DispatchQueue(label: "bezelane.agy.process")
            let collector = PipeCollector(queue: queue, outPipe: outPipe, errPipe: errPipe)

            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = args
            process.environment = environment(binary: binary, home: home, isSystem: isSystem)
            process.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = outPipe
            process.standardError = errPipe

            process.terminationHandler = { proc in
                proc.terminationHandler = nil
                collector.finish { outData, errData in
                    state.lock.lock()
                    let shouldFinish = !state.finished
                    state.finished = true
                    let wasTimedOut = state.timedOut
                    state.timeoutItem?.cancel()
                    state.timeoutItem = nil
                    state.killItem?.cancel()
                    state.killItem = nil
                    state.lock.unlock()
                    guard shouldFinish else { return }
                    if wasTimedOut {
                        continuation.resume(throwing: AntigravityError(message: "Antigravity CLI timed out"))
                    } else {
                        continuation.resume(returning: (
                            proc.terminationStatus,
                            String(decoding: outData, as: UTF8.self),
                            String(decoding: errData, as: UTF8.self)
                        ))
                    }
                }
            }

            collector.start()
            do {
                try process.run()
                try? outPipe.fileHandleForWriting.close()
                try? errPipe.fileHandleForWriting.close()
            } catch {
                process.terminationHandler = nil
                try? outPipe.fileHandleForWriting.close()
                try? errPipe.fileHandleForWriting.close()
                collector.abort()
                state.lock.lock()
                let shouldFinish = !state.finished
                state.finished = true
                state.timeoutItem?.cancel()
                state.timeoutItem = nil
                state.killItem?.cancel()
                state.killItem = nil
                state.lock.unlock()
                if shouldFinish {
                    continuation.resume(throwing: error)
                }
                return
            }

            let work = DispatchWorkItem {
                state.lock.lock()
                state.timeoutItem = nil
                guard !state.finished && !state.timedOut else {
                    state.lock.unlock()
                    return
                }
                state.timedOut = true
                let pid = process.processIdentifier
                let running = process.isRunning
                state.lock.unlock()
                if running {
                    process.terminate()
                    let forceKill = DispatchWorkItem {
                        if process.isRunning && pid > 0 { kill(pid, SIGKILL) }
                        state.lock.lock()
                        state.killItem = nil
                        state.lock.unlock()
                    }
                    state.lock.lock()
                    state.killItem = forceKill
                    state.lock.unlock()
                    queue.asyncAfter(deadline: .now() + 1.5, execute: forceKill)
                } else {
                    state.lock.lock()
                    let shouldResume = !state.finished
                    state.finished = true
                    state.lock.unlock()
                    if shouldResume {
                        collector.abort()
                        continuation.resume(throwing: AntigravityError(message: "Antigravity CLI timed out"))
                    }
                }
            }
            state.lock.lock()
            state.timeoutItem = work
            state.lock.unlock()
            queue.asyncAfter(deadline: .now() + timeout, execute: work)
        }
    }

    static func makeLoginPipeCollector(queue: DispatchQueue, outPipe: Pipe, errPipe: Pipe,
                                       onChunk: @escaping (Bool, Data) -> Void) -> AnyObject {
        PipeCollector(queue: queue, outPipe: outPipe, errPipe: errPipe, onChunk: onChunk)
    }

    static func startPipeCollector(_ obj: AnyObject) {
        (obj as? PipeCollector)?.start()
    }

    static func finishPipeCollector(_ obj: AnyObject, completion: @escaping (Data, Data) -> Void) {
        (obj as? PipeCollector)?.finish(completion: completion)
    }

    static func abortPipeCollector(_ obj: AnyObject) {
        (obj as? PipeCollector)?.abort()
    }
}

/// Runs an isolated `agy login` browser OAuth flow inside an account-specific HOME directory.
nonisolated final class AgyLoginProcess: @unchecked Sendable {
    private let process = Process()
    private let outPipe = Pipe()
    private let errPipe = Pipe()
    private let lock = NSLock()
    private let queue = DispatchQueue(label: "bezelane.agy.login")
    private var collector: AnyObject?
    private var emittedURL = false
    private var terminated = false
    private var cancelled = false
    private var timedOut = false
    private var timeoutWorkItem: DispatchWorkItem?
    private var killWorkItem: DispatchWorkItem?
    // Retain self while the child process is active so cancellation never drops cleanup callbacks.
    private var activeSelf: AgyLoginProcess?

    var onURL: ((URL) -> Void)?
    var onComplete: ((Bool, String?) -> Void)?

    init(binary: String, home: String) {
        var env = AntigravityService.environment(binary: binary, home: home, isSystem: false)
        // Let Bezelane open the extracted URL with the user's real browser environment.
        env["BROWSER"] = "/usr/bin/true"
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["login"]
        process.environment = env
        process.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = outPipe
        process.standardError = errPipe
    }

    func start() throws {
        lock.lock()
        activeSelf = self
        lock.unlock()

        let pipeCollector = AntigravityService.makeLoginPipeCollector(queue: queue, outPipe: outPipe, errPipe: errPipe) { [weak self] _, buffer in
            guard let self else { return }
            self.lock.lock()
            let url = self.extractPendingURL(from: buffer, isFinal: false)
            let urlCallback = self.onURL
            self.lock.unlock()
            if let url { urlCallback?(url) }
        }
        collector = pipeCollector

        process.terminationHandler = { [weak self] proc in
            proc.terminationHandler = nil
            guard let self else { return }
            AntigravityService.finishPipeCollector(pipeCollector) { [weak self] outData, errData in
                guard let self else { return }
                self.lock.lock()
                self.terminated = true
                self.timeoutWorkItem?.cancel()
                self.timeoutWorkItem = nil
                self.killWorkItem?.cancel()
                self.killWorkItem = nil
                let url = self.extractPendingURL(from: outData, isFinal: true)
                    ?? self.extractPendingURL(from: errData, isFinal: true)
                let urlCallback = self.onURL
                let completeCallback = self.onComplete
                let wasCancelled = self.cancelled
                let wasTimedOut = self.timedOut
                let errorMessage = Self.extractError(outData: outData, errData: errData)
                self.onURL = nil
                self.onComplete = nil
                self.collector = nil
                self.activeSelf = nil
                self.lock.unlock()

                if let url, !wasCancelled && !wasTimedOut {
                    urlCallback?(url)
                }
                if wasCancelled {
                    completeCallback?(false, nil)
                } else if wasTimedOut {
                    completeCallback?(false, "Antigravity sign-in timed out")
                } else if proc.terminationStatus == 0 {
                    completeCallback?(true, nil)
                } else {
                    completeCallback?(false, errorMessage ?? "Antigravity sign-in did not finish")
                }
            }
        }
        AntigravityService.startPipeCollector(pipeCollector)
        do {
            try process.run()
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForWriting.close()
        } catch {
            process.terminationHandler = nil
            try? outPipe.fileHandleForWriting.close()
            try? errPipe.fileHandleForWriting.close()
            AntigravityService.abortPipeCollector(pipeCollector)
            lock.lock()
            onURL = nil
            onComplete = nil
            collector = nil
            activeSelf = nil
            lock.unlock()
            throw error
        }
        let timeoutWork = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.lock()
            self.timeoutWorkItem = nil
            self.lock.unlock()
            self.terminateLocked(reasonTimeout: true)
        }
        lock.lock()
        timeoutWorkItem = timeoutWork
        lock.unlock()
        queue.asyncAfter(deadline: .now() + 300, execute: timeoutWork)
    }

    func cancel() {
        terminateLocked(reasonTimeout: false)
    }

    private func terminateLocked(reasonTimeout: Bool) {
        lock.lock()
        guard !terminated else {
            lock.unlock()
            return
        }
        if reasonTimeout {
            timedOut = true
        } else {
            cancelled = true
        }
        timeoutWorkItem?.cancel()
        timeoutWorkItem = nil
        let pid = process.processIdentifier
        let running = process.isRunning
        if running && killWorkItem == nil {
            let killWork = DispatchWorkItem { [weak self] in
                guard let self else { return }
                self.lock.lock()
                let shouldKill = !self.terminated && self.process.isRunning && pid > 0
                self.killWorkItem = nil
                self.lock.unlock()
                if shouldKill { kill(pid, SIGKILL) }
            }
            killWorkItem = killWork
            queue.asyncAfter(deadline: .now() + 1.5, execute: killWork)
        }
        lock.unlock()
        if running {
            process.terminate()
        }
    }

    private func extractPendingURL(from data: Data, isFinal: Bool) -> URL? {
        guard !emittedURL, !data.isEmpty else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        guard let range = text.range(of: "https://accounts\\.google\\.com/[^\\s]+", options: .regularExpression) else {
            return nil
        }
        // Wait for trailing whitespace/EOF so chunked writes never truncate query parameters.
        guard isFinal || range.upperBound < text.endIndex else {
            return nil
        }
        guard let url = URL(string: String(text[range])) else {
            return nil
        }
        emittedURL = true
        return url
    }

    private static func extractError(outData: Data, errData: Data) -> String? {
        let outText = String(decoding: outData, as: UTF8.self)
        let errText = String(decoding: errData, as: UTF8.self)
        let lines = (outText + "\n" + errText)
            .split(separator: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        if let err = lines.last(where: { $0.hasPrefix("Error:") }) {
            return String(err.dropFirst("Error:".count)).trimmingCharacters(in: .whitespaces)
        }
        return lines.last(where: { !$0.isEmpty })
    }
}
