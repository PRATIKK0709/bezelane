import Foundation

nonisolated enum CodexLocator {
    static func find() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        var candidates = [
            ProcessInfo.processInfo.environment["NOTCHCODEX_CODEX"] ?? "",
            "/opt/homebrew/bin/codex",
            "/usr/local/bin/codex",
            "\(home)/.local/bin/codex",
            "\(home)/.npm-global/bin/codex",
            "\(home)/.bun/bin/codex",
            "\(home)/.volta/bin/codex"
        ]
        let nvm = "\(home)/.nvm/versions/node"
        let versions = (try? fm.contentsOfDirectory(atPath: nvm)) ?? []
        for version in versions.sorted(by: { $0.compare($1, options: .numeric) == .orderedDescending }) {
            candidates.append("\(nvm)/\(version)/bin/codex")
        }
        candidates += [
            "/Applications/ChatGPT.app/Contents/Resources/codex-cli/CodexCLI.app/Contents/MacOS/codex",
            "/Applications/ChatGPT.app/Contents/Resources/codex",
            "/Applications/Codex.app/Contents/Resources/codex"
        ]
        if let hit = candidates.first(where: { fm.isExecutableFile(atPath: $0) }) { return hit }

        // Last resort: ask the login shell where codex lives.
        let shell = Process()
        let pipe = Pipe()
        shell.executableURL = URL(fileURLWithPath: "/bin/zsh")
        shell.arguments = ["-lic", "command -v codex"]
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

/// A tiny JSON-RPC client for `codex app-server` (one JSON message per line).
nonisolated final class CodexServer: @unchecked Sendable {
    private let process = Process()
    private let input = Pipe()
    private let output = Pipe()
    private let queue = DispatchQueue(label: "bezelane.server")
    private var buffer = Data()
    private var nextID = 1
    private var closed = false
    private var pending: [Int: CheckedContinuation<Data, Error>] = [:]

    var onNotification: ((String, [String: Any]) -> Void)?
    var onExit: (() -> Void)?

    init(binary: String, home: String) {
        var env = ProcessInfo.processInfo.environment
        env["CODEX_HOME"] = home
        // Keys in the environment must not override the account in this folder.
        for key in ["OPENAI_API_KEY", "CODEX_API_KEY", "CODEX_ACCESS_TOKEN"] {
            env.removeValue(forKey: key)
        }
        let binDir = URL(fileURLWithPath: binary).deletingLastPathComponent().path
        env["PATH"] = [binDir, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
                       env["PATH"] ?? ""].joined(separator: ":")
        process.executableURL = URL(fileURLWithPath: binary)
        process.arguments = ["app-server"]
        process.environment = env
        process.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
    }

    func start() async throws {
        output.fileHandleForReading.readabilityHandler = { [weak self] handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                self?.queue.async { [weak self] in self?.close() }
            } else {
                self?.queue.async { [weak self] in self?.consume(data) }
            }
        }
        try process.run()
        _ = try await request("initialize", [
            "clientInfo": ["name": "bezelane", "title": "Bezelane", "version": "1.0"]
        ])
        send(["method": "initialized"])
    }

    func request(_ method: String, _ params: [String: Any]? = nil,
                 timeout: TimeInterval = 25) async throws -> Data {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                if self.closed {
                    continuation.resume(throwing: CodexError(message: "Codex stopped unexpectedly"))
                    return
                }
                let id = self.nextID
                self.nextID += 1
                self.pending[id] = continuation
                var message: [String: Any] = ["id": id, "method": method]
                if let params { message["params"] = params }
                self.write(message)
                self.queue.asyncAfter(deadline: .now() + timeout) {
                    self.pending.removeValue(forKey: id)?
                        .resume(throwing: CodexError(message: "\(method) timed out"))
                }
            }
        }
    }

    func decode<T: Decodable>(_ type: T.Type, _ method: String,
                              _ params: [String: Any]? = nil) async throws -> T {
        try JSONDecoder().decode(T.self, from: try await request(method, params))
    }

    func stop() {
        output.fileHandleForReading.readabilityHandler = nil
        queue.async {
            self.onExit = nil
            self.close()
            try? self.input.fileHandleForWriting.close()
            if self.process.isRunning { self.process.terminate() }
        }
    }

    private func send(_ message: [String: Any]) {
        queue.async { self.write(message) }
    }

    private func write(_ message: [String: Any]) {
        guard var data = try? JSONSerialization.data(withJSONObject: message) else { return }
        data.append(10)
        try? input.fileHandleForWriting.write(contentsOf: data)
    }

    private func consume(_ data: Data) {
        buffer.append(data)
        while let newline = buffer.firstIndex(of: 10) {
            let line = Data(buffer[buffer.startIndex..<newline])
            buffer = Data(buffer[buffer.index(after: newline)...])
            guard let object = try? JSONSerialization.jsonObject(with: line) as? [String: Any]
            else { continue }
            if let method = object["method"] as? String {
                if object["id"] == nil {
                    onNotification?(method, object["params"] as? [String: Any] ?? [:])
                }
                continue
            }
            guard let id = object["id"] as? Int,
                  let continuation = pending.removeValue(forKey: id) else { continue }
            if let error = object["error"] as? [String: Any] {
                let text = error["message"] as? String ?? "Codex returned an error"
                continuation.resume(throwing: CodexError(message: text))
            } else if let result = object["result"],
                      let json = try? JSONSerialization.data(withJSONObject: result,
                                                             options: [.fragmentsAllowed]) {
                continuation.resume(returning: json)
            } else {
                continuation.resume(throwing: CodexError(message: "Unreadable reply from Codex"))
            }
        }
    }

    private func close() {
        guard !closed else { return }
        closed = true
        for continuation in pending.values {
            continuation.resume(throwing: CodexError(message: "Codex stopped unexpectedly"))
        }
        pending.removeAll()
        onExit?()
        onExit = nil
    }
}

enum UsageFetcher {
    static func fetch(binary: String, account: Account) async -> (Account, AccountStats) {
        var account = account
        var stats = AccountStats()
        let server = CodexServer(binary: binary, home: account.home)
        defer { server.stop() }
        do {
            try await server.start()
            let reply = try await server.decode(AccountResponse.self, "account/read",
                                                ["refreshToken": false])
            account.email = nil
            account.plan = nil
            account.workspace = nil
            guard let info = reply.account else {
                throw CodexError(message: "Signed out. Remove this account and add it again.")
            }
            guard info.type == "chatgpt" else {
                throw CodexError(message: "Usage is only reported for ChatGPT sign-ins, not API keys.")
            }
            account.email = info.email
            account.plan = info.planType
            account.workspace = info.workspaceName
            stats.profile = Profile.load(for: account)

            do {
                stats.rate = try await server.decode(RateLimitResponse.self, "account/rateLimits/read")
            } catch {
                // An expired token is the usual cause: refresh once and retry.
                _ = try? await server.request("account/read", ["refreshToken": true])
                do {
                    stats.rate = try await server.decode(RateLimitResponse.self, "account/rateLimits/read")
                } catch {
                    stats.error = "Limits: \(error.localizedDescription)"
                }
            }
            stats.updated = Date()
        } catch {
            stats.error = error.localizedDescription
        }
        return (account, stats)
    }
}
