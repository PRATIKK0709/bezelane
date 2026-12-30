import Foundation

nonisolated enum AgyLocator {
    static func find() -> String? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser.path
        let candidates = [
            ProcessInfo.processInfo.environment["BEZELANE_AGY"] ?? "",
            "\(home)/.local/bin/agy",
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

    static func fetch(binary: String) async -> AntigravityStats {
        var stats = AntigravityStats()
        do {
            let statusResult = try await run(binary, args: ["login", "--status"], timeout: 10)
            guard statusResult.status == 0 else {
                throw AntigravityError(message: "Signed out. Run agy login in Terminal.")
            }
            stats.account = parseLoginStatus(statusResult.stdout)

            let usageResult = try await run(binary, args: ["usage", "--json"], timeout: 25)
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
        return stats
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

    private static func run(_ binary: String, args: [String], timeout: TimeInterval) async throws -> (status: Int32, stdout: String, stderr: String) {
        try await withCheckedThrowingContinuation { continuation in
            let process = Process()
            let outPipe = Pipe()
            let errPipe = Pipe()
            let queue = DispatchQueue(label: "bezelane.agy.process")

            var env = ProcessInfo.processInfo.environment
            let binDir = URL(fileURLWithPath: binary).deletingLastPathComponent().path
            env["PATH"] = [binDir, "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin",
                           env["PATH"] ?? ""].joined(separator: ":")

            process.executableURL = URL(fileURLWithPath: binary)
            process.arguments = args
            process.environment = env
            process.currentDirectoryURL = URL(fileURLWithPath: NSTemporaryDirectory())
            process.standardInput = FileHandle.nullDevice
            process.standardOutput = outPipe
            process.standardError = errPipe

            var outData = Data()
            var errData = Data()
            var finished = false

            outPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                queue.async {
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                    } else {
                        outData.append(chunk)
                    }
                }
            }
            errPipe.fileHandleForReading.readabilityHandler = { handle in
                let chunk = handle.availableData
                queue.async {
                    if chunk.isEmpty {
                        handle.readabilityHandler = nil
                    } else {
                        errData.append(chunk)
                    }
                }
            }

            process.terminationHandler = { proc in
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                let tailOut = outPipe.fileHandleForReading.readDataToEndOfFile()
                let tailErr = errPipe.fileHandleForReading.readDataToEndOfFile()
                queue.async {
                    guard !finished else { return }
                    finished = true
                    outData.append(tailOut)
                    errData.append(tailErr)
                    continuation.resume(returning: (
                        proc.terminationStatus,
                        String(decoding: outData, as: UTF8.self),
                        String(decoding: errData, as: UTF8.self)
                    ))
                }
            }

            do {
                try process.run()
            } catch {
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                queue.async {
                    guard !finished else { return }
                    finished = true
                    continuation.resume(throwing: error)
                }
                return
            }

            queue.asyncAfter(deadline: .now() + timeout) {
                guard !finished else { return }
                finished = true
                outPipe.fileHandleForReading.readabilityHandler = nil
                errPipe.fileHandleForReading.readabilityHandler = nil
                if process.isRunning { process.terminate() }
                continuation.resume(throwing: AntigravityError(message: "Antigravity CLI timed out"))
            }
        }
    }
}
