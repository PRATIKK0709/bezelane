import Foundation

struct Account: Codable, Identifiable, Equatable {
    var id = UUID()
    var home: String
    var isSystem: Bool          // true = the normal ~/.codex login
    var email: String?
    var plan: String?
    var workspace: String?

    var shortName: String {
        if let name = email?.split(separator: "@").first { return String(name) }
        return isSystem ? "This Mac" : "Account"
    }
}

struct RateWindow: Decodable {
    var usedPercent: Int
    var windowDurationMins: Int?
    var resetsAt: Double?
    var remaining: Int { max(0, min(100, 100 - usedPercent)) }
}

struct RateLimitResponse: Decodable {
    struct Snapshot: Decodable {
        var primary: RateWindow?
        var secondary: RateWindow?
    }
    var rateLimits: Snapshot
    var windows: [RateWindow] { [rateLimits.primary, rateLimits.secondary].compactMap { $0 } }
}

struct AccountResponse: Decodable {
    struct Info: Decodable {
        var type: String
        var email: String?
        var planType: String?
        var workspaceName: String?
    }
    var account: Info?
}

// Display-only claims. Codex remains the source of truth for the active login.
struct Profile: Decodable {
    let email: String
    let name: String?
    let picture: URL?

    static func load(for account: Account) -> Profile? {
        struct Login: Decodable {
            struct Tokens: Decodable { let id_token: String }
            let tokens: Tokens
        }
        let url = URL(fileURLWithPath: account.home).appendingPathComponent("auth.json")
        let decoder = JSONDecoder()
        guard let email = account.email, !email.isEmpty,
              let data = try? Data(contentsOf: url),
              let login = try? decoder.decode(Login.self, from: data) else { return nil }
        let parts = login.tokens.id_token.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        var payload = parts[1].replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        while payload.count % 4 != 0 { payload.append("=") }
        guard let claims = Data(base64Encoded: payload),
              let profile = try? decoder.decode(Profile.self, from: claims),
              profile.email.caseInsensitiveCompare(email) == .orderedSame else { return nil }
        return profile
    }
}

struct AccountStats {
    var profile: Profile?
    var rate: RateLimitResponse?
    var error: String?
    var updated: Date?

    /// The limit window closest to running out.
    var tightest: RateWindow? { rate?.windows.min { $0.remaining < $1.remaining } }
}

struct CodexError: LocalizedError {
    var message: String
    var errorDescription: String? { message }
}

enum Format {
    static func window(_ minutes: Int?) -> String {
        guard let minutes, minutes > 0 else { return "Limit" }
        if minutes == 10080 { return "Weekly" }
        if minutes % 1440 == 0 { return "\(minutes / 1440)-day" }
        if minutes % 60 == 0 { return "\(minutes / 60)-hour" }
        return "\(minutes)-min"
    }

    static func reset(_ timestamp: Double?, now: Date = Date()) -> String {
        guard let timestamp else { return "" }
        let seconds = Int(timestamp - now.timeIntervalSince1970)
        if seconds <= 0 { return "resetting" }
        let days = seconds / 86400, hours = seconds % 86400 / 3600, mins = seconds % 3600 / 60
        if days > 0 { return "resets in \(days)d \(hours)h" }
        if hours > 0 { return "resets in \(hours)h \(mins)m" }
        return "resets in \(max(1, mins))m"
    }
}
