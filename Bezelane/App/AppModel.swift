import AppKit
import Combine

enum NotchTab: String {
    case controls
    case codex
    case antigravity
}

enum LimitProvider: String {
    case codex
    case antigravity
}

struct LoginState {
    var id = UUID()
    var url: URL?
    var code: String?
    var message = "Starting Codex…"
}

struct NotchGeometry: Equatable {
    var notchWidth: CGFloat = 185
    var notchHeight: CGFloat = 32
    var midX: CGFloat = 735
    var screenTop: CGFloat = 956
}

@MainActor
final class AppModel: ObservableObject {
    @Published var accounts: [Account] = []
    @Published var selectedID: UUID?
    @Published var stats: [UUID: AccountStats] = [:]
    @Published var expanded = false
    @Published var tab: NotchTab = .controls
    @Published var limitProvider: LimitProvider
    @Published var pinned = false
    @Published var adding = false
    @Published var confirmingRemove = false
    @Published var login: LoginState?
    @Published var loginError: String?
    @Published var refreshing = false
    @Published var codexMissing = false
    @Published var antigravity = AntigravityStats()
    @Published var selectedAntigravityGroup: String?
    @Published var refreshingAntigravity = false
    @Published var agyMissing = false
    @Published var geometry = NotchGeometry()
    @Published var showWings: Bool
    @Published var track: NowPlaying?
    @Published private(set) var keepPlaybackVisible = false
    @Published var playbackFailed = false

    private var binary: String?
    private var agyBinary: String?
    private var loginServer: CodexServer?
    private var loginHome: String?
    private var lastRefresh = Date.distantPast
    private var lastAgyRefresh = Date.distantPast
    private var refreshAgain = false
    private var refreshAgyAgain = false

    // Keep the existing ~/.notchcodex homes so upgrades preserve account sign-ins.
    private let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".notchcodex")
    private var accountsRoot: URL { root.appendingPathComponent("accounts") }
    private var listFile: URL { root.appendingPathComponent("accounts.json") }
    private var systemHome: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex").path
    }

    var selected: Account? { accounts.first { $0.id == selectedID } ?? accounts.first }
    var hasSystemAccount: Bool { accounts.contains { $0.isSystem } }
    var isAddingAccount: Bool { adding || login != nil || accounts.isEmpty }
    var showsPlayback: Bool {
        guard let track else { return false }
        return track.playing != false || keepPlaybackVisible
    }
    var openHeight: CGFloat {
        tab == .controls && !showsPlayback ? Metrics.compactOpenHeight : Metrics.openHeight
    }
    var effectiveWingProvider: LimitProvider {
        if limitProvider == .codex && accounts.isEmpty && antigravity.tightest != nil {
            return .antigravity
        }
        return limitProvider
    }
    var closedWingRemaining: Int? {
        switch effectiveWingProvider {
        case .codex:
            return selected.flatMap { stats[$0.id]?.tightest?.remaining }
        case .antigravity:
            return antigravity.tightest?.remaining
        }
    }

    init() {
        if let previous = UserDefaults.standard.persistentDomain(forName: "com.pratikray.testmac") {
            UserDefaults.standard.register(defaults: previous.filter { ["selected", "showWings"].contains($0.key) })
        }
        showWings = UserDefaults.standard.object(forKey: "showWings") as? Bool ?? true
        let savedProvider = UserDefaults.standard.string(forKey: "limitProvider") ?? ""
        limitProvider = LimitProvider(rawValue: savedProvider) ?? .codex
        try? FileManager.default.createDirectory(at: accountsRoot, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let data = try? Data(contentsOf: listFile),
           let saved = try? JSONDecoder().decode([Account].self, from: data) {
            accounts = saved
        } else if FileManager.default.fileExists(atPath: systemHome) {
            accounts = [Account(home: systemHome, isSystem: true)]
        }
        selectedID = UUID(uuidString: UserDefaults.standard.string(forKey: "selected") ?? "") ?? accounts.first?.id
    }

    private func save() {
        if let data = try? JSONEncoder().encode(accounts) { try? data.write(to: listFile, options: .atomic) }
        UserDefaults.standard.set(selectedID?.uuidString, forKey: "selected")
    }

    func select(_ account: Account) {
        selectedID = account.id
        adding = false
        confirmingRemove = false
        save()
    }

    private func locate() async -> String? {
        if let binary, FileManager.default.isExecutableFile(atPath: binary) { return binary }
        binary = await Task.detached { CodexLocator.find() }.value
        codexMissing = binary == nil
        return binary
    }

    func selectTab(_ newTab: NotchTab) {
        tab = newTab
        confirmingRemove = false
        switch newTab {
        case .codex:
            limitProvider = .codex
            UserDefaults.standard.set(LimitProvider.codex.rawValue, forKey: "limitProvider")
            refreshIfStale()
        case .antigravity:
            limitProvider = .antigravity
            UserDefaults.standard.set(LimitProvider.antigravity.rawValue, forKey: "limitProvider")
            refreshAntigravityIfStale()
        case .controls:
            break
        }
    }

    func beginExpand() {
        expanded = true
        if track?.playing == true { keepPlaybackVisible = true }
        refreshIfStale()
        refreshAntigravityIfStale()
    }

    func beginCollapse() {
        expanded = false
    }

    func finishCollapse() {
        guard !expanded else { return }
        adding = false
        confirmingRemove = false
        keepPlaybackVisible = false
    }

    func refreshPlayback() async {
        let preferred = track?.pid
        let item = await Task.detached { NowPlaying.current(preferred: preferred) }.value
        applyPlayback(item)
    }

    func applyPlayback(_ item: NowPlaying?) {
        if track != item {
            playbackFailed = false
            track = item
        }
        if let item {
            if item.playing == true && expanded {
                keepPlaybackVisible = true
            }
        } else {
            keepPlaybackVisible = false
        }
    }

    func refreshIfStale() {
        if Date().timeIntervalSince(lastRefresh) > 60 { Task { await refresh() } }
    }

    func refreshAll() async {
        async let codexTask: Void = refresh()
        async let agyTask: Void = refreshAntigravity()
        _ = await (codexTask, agyTask)
    }

    private func locateAgy() async -> String? {
        if let agyBinary, FileManager.default.isExecutableFile(atPath: agyBinary) { return agyBinary }
        agyBinary = await Task.detached { AgyLocator.find() }.value
        agyMissing = agyBinary == nil
        return agyBinary
    }

    func refreshAntigravityIfStale() {
        if Date().timeIntervalSince(lastAgyRefresh) > 120 { Task { await refreshAntigravity() } }
    }

    func refreshAntigravity() async {
        if refreshingAntigravity { refreshAgyAgain = true; return }
        refreshingAntigravity = true
        defer { refreshingAntigravity = false }
        repeat {
            refreshAgyAgain = false
            lastAgyRefresh = Date()
            guard let binary = await locateAgy() else { return }
            let fresh = await Task.detached { await AntigravityService.fetch(binary: binary) }.value
            var merged = fresh
            // Keep the last good limits if this attempt failed.
            if merged.groups.isEmpty {
                merged.groups = antigravity.groups
                if merged.account == nil { merged.account = antigravity.account }
                if merged.updated == nil { merged.updated = antigravity.updated }
            }
            antigravity = merged
            if selectedAntigravityGroup == nil || !merged.groups.contains(where: { $0.name == selectedAntigravityGroup }) {
                selectedAntigravityGroup = merged.groups.first?.name
            }
        } while refreshAgyAgain
    }

    func refresh() async {
        if refreshing { refreshAgain = true; return }
        refreshing = true
        defer { refreshing = false }
        repeat {
            refreshAgain = false
            lastRefresh = Date()
            guard let binary = await locate() else { return }
            let snapshot = accounts
            await withTaskGroup(of: (Account, AccountStats).self) { group in
                for account in snapshot {
                    group.addTask { await UsageFetcher.fetch(binary: binary, account: account) }
                }
                for await (account, fresh) in group {
                    guard let index = accounts.firstIndex(where: { $0.id == account.id }) else { continue }
                    if accounts[index].email != account.email { stats[account.id] = nil }
                    accounts[index] = account
                    var merged = fresh
                    // Keep the last good numbers if this attempt failed.
                    if merged.rate == nil { merged.rate = stats[account.id]?.rate }
                    if merged.updated == nil { merged.updated = stats[account.id]?.updated }
                    stats[account.id] = merged
                }
            }
            save()
        } while refreshAgain
    }

    // MARK: Accounts

    func addSystemAccount() {
        guard !hasSystemAccount else { return }
        let account = Account(home: systemHome, isSystem: true)
        accounts.append(account)
        select(account)
        Task { await refresh() }
    }

    func startLogin(deviceCode: Bool) {
        guard login == nil else { return }
        let attempt = LoginState()
        login = attempt
        loginError = nil
        let id = UUID()
        let home = accountsRoot.appendingPathComponent(id.uuidString)
        loginHome = home.path

        Task {
            do {
                guard let binary = await locate() else {
                    throw CodexError(message: "Codex was not found. Install it, then try again.")
                }
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                try "cli_auth_credentials_store = \"file\"\n".write(
                    to: home.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
                guard login?.id == attempt.id else {
                    try? FileManager.default.removeItem(at: home)
                    return
                }
                let server = CodexServer(binary: binary, home: home.path)
                loginServer = server
                server.onNotification = { [weak self = self] method, params in
                    guard method == "account/login/completed" else { return }
                    let success = params["success"] as? Bool ?? false
                    let message = params["error"] as? String
                    Task { @MainActor in
                        self?.finishLogin(attempt.id, accountID: id, success: success, error: message)
                    }
                }
                server.onExit = { [weak self = self] in
                    Task { @MainActor in
                        self?.finishLogin(attempt.id, accountID: id, success: false,
                                          error: "Codex closed during sign-in")
                    }
                }
                try await server.start()
                let data = try await server.request("account/login/start",
                                                    ["type": deviceCode ? "chatgptDeviceCode" : "chatgpt"])
                guard login?.id == attempt.id else { return }
                let reply = try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
                let link = (reply["authUrl"] ?? reply["verificationUrl"]) as? String
                guard let link, let url = URL(string: link) else {
                    throw CodexError(message: "Codex did not return a sign-in link")
                }
                login?.url = url
                login?.code = reply["userCode"] as? String
                login?.message = deviceCode ? "Enter this code on the sign-in page"
                                            : "Finish signing in in your browser"
                if let code = login?.code { copy(code) }
                NSWorkspace.shared.open(url)
            } catch {
                finishLogin(attempt.id, accountID: id, success: false, error: error.localizedDescription)
            }
        }
    }

    private func finishLogin(_ attemptID: UUID, accountID: UUID, success: Bool, error: String?) {
        guard login?.id == attemptID, let home = loginHome else { return }
        loginServer?.stop()
        loginServer = nil
        loginHome = nil
        login = nil
        if success {
            var account = Account(home: home, isSystem: false)
            account.id = accountID
            accounts.append(account)
            select(account)
            Task { await refresh() }
        } else {
            removeFolder(home)
            loginError = error ?? "Sign-in did not finish"
        }
    }

    func cancelLogin() {
        loginServer?.stop()
        loginServer = nil
        if let loginHome { removeFolder(loginHome) }
        loginHome = nil
        login = nil
    }

    func removeSelected() {
        guard let account = selected else { return }
        accounts.removeAll { $0.id == account.id }
        stats[account.id] = nil
        selectedID = accounts.first?.id
        confirmingRemove = false
        save()
        // The normal ~/.codex login is only hidden, never signed out.
        guard !account.isSystem else { return }
        Task {
            if let binary = await locate() {
                let server = CodexServer(binary: binary, home: account.home)
                if (try? await server.start()) != nil {
                    _ = try? await server.request("account/logout")
                }
                server.stop()
            }
            removeFolder(account.home)
        }
    }

    private func removeFolder(_ path: String) {
        // Only ever delete folders this app created.
        guard path.hasPrefix(accountsRoot.path + "/") else { return }
        try? FileManager.default.removeItem(atPath: path)
    }

    func copy(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func terminalCommand(for account: Account) -> String {
        account.isSystem ? "codex" : "CODEX_HOME='\(account.home)' codex"
    }
}
