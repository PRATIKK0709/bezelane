import Foundation

nonisolated struct AgyAccount: Codable, Identifiable, Equatable, Sendable {
    var id = UUID()
    var home: String
    var isSystem: Bool          // true = system macOS Keychain agy login
    var email: String?
    var authMethod: String?

    var shortName: String {
        if let name = email?.split(separator: "@").first, !name.isEmpty {
            return String(name)
        }
        return isSystem ? "This Mac" : "Antigravity"
    }
}

nonisolated struct AntigravityAccount: Equatable, Sendable {
    var email: String
    var authMethod: String

    var shortName: String {
        if let name = email.split(separator: "@").first, !name.isEmpty {
            return String(name)
        }
        return "Antigravity"
    }
}

nonisolated struct AntigravityBucket: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var description: String
    var window: String
    var remainingFraction: Double
    var resetsAt: Double?

    var remaining: Int { max(0, min(100, Int((remainingFraction * 100).rounded()))) }

    var windowTitle: String {
        switch window.lowercased() {
        case "5h": return "5-hour limit"
        case "weekly": return "Weekly limit"
        default: return name.isEmpty ? "Limit" : name
        }
    }
}

nonisolated struct AntigravityGroup: Identifiable, Equatable, Sendable {
    var id: String { name }
    var name: String
    var description: String
    var buckets: [AntigravityBucket]
}

nonisolated struct AntigravityStats: Equatable, Sendable {
    var account: AntigravityAccount?
    var groups: [AntigravityGroup] = []
    var error: String?
    var updated: Date?

    var tightest: AntigravityBucket? {
        groups.flatMap(\.buckets).min { $0.remaining < $1.remaining }
    }
}

nonisolated struct AntigravityError: LocalizedError, Sendable {
    var message: String
    var errorDescription: String? { message }
}
