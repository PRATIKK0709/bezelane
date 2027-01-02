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

struct AgyLoginState {
    var id = UUID()
    var url: URL?
    var message = "Starting Antigravity…"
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
    @Published var agyAccounts: [AgyAccount] = []
    @Published var selectedAgyID: UUID?
    @Published var agyStats: [UUID: AntigravityStats] = [:]
    @Published var selectedAntigravityGroups: [UUID: String] = [:]
    @Published var addingAgy = false
    @Published var confirmingRemoveAgy = false
    @Published var agyLogin: AgyLoginState?
    @Published var agyLoginError: String?
    @Published var hasSystemAgyLogin = false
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
    private var agyLoginProcess: AgyLoginProcess?
    private var agyLoginHome: String?
    private var agyRefreshTasks: [UUID: Task<(AgyAccount, AntigravityStats), Never>] = [:]
    private var removingAgyIDs: Set<UUID> = []
    private var needsInitialAgyImport = false
    private var lastRefresh = Date.distantPast
    private var lastAgyRefresh = Date.distantPast
    private var refreshAgain = false
    private var refreshAgyAgain = false

    // Keep the existing ~/.notchcodex homes so upgrades preserve account sign-ins.
    private let root = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".notchcodex")
    private var accountsRoot: URL { root.appendingPathComponent("accounts") }
    private var listFile: URL { root.appendingPathComponent("accounts.json") }
    private var agyAccountsRoot: URL { root.appendingPathComponent("agy-accounts") }
    private var agyListFile: URL { root.appendingPathComponent("agy-accounts.json") }
    private var systemHome: String {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".codex").path
    }
    private var systemAgyHome: String {
        FileManager.default.homeDirectoryForCurrentUser.path
    }

    var selected: Account? { accounts.first { $0.id == selectedID } ?? accounts.first }
    var hasSystemAccount: Bool { accounts.contains { $0.isSystem } }
    var isAddingAccount: Bool { adding || login != nil || accounts.isEmpty }
    var selectedAgy: AgyAccount? { agyAccounts.first { $0.id == selectedAgyID } ?? agyAccounts.first }
    var selectedAgyStats: AntigravityStats? { selectedAgy.flatMap { agyStats[$0.id] } }
    var hasSystemAgyAccount: Bool { agyAccounts.contains { $0.isSystem } }
    var isAddingAgyAccount: Bool { addingAgy || agyLogin != nil || agyAccounts.isEmpty }
    var selectedAntigravityGroup: String? {
        get { selectedAgy.flatMap { selectedAntigravityGroups[$0.id] } }
        set {
            guard let id = selectedAgy?.id else { return }
            selectedAntigravityGroups[id] = newValue
        }
    }
    var showsPlayback: Bool {
        guard let track else { return false }
        return track.playing != false || keepPlaybackVisible
    }
    var openHeight: CGFloat {
        switch tab {
        case .controls:
            return !showsPlayback ? Metrics.compactOpenHeight : Metrics.openHeight
        case .codex:
            return Metrics.openHeight
        case .antigravity:
            let hasMultiGroups = (selectedAgyStats?.groups.count ?? 0) > 1
            return (!isAddingAgyAccount && agyAccounts.count > 1 && hasMultiGroups)
                ? Metrics.antigravityMultiOpenHeight
                : Metrics.openHeight
        }
    }
    var effectiveWingProvider: LimitProvider {
        if limitProvider == .codex && accounts.isEmpty && selectedAgyStats?.tightest != nil {
            return .antigravity
        }
        return limitProvider
    }
    var closedWingRemaining: Int? {
        switch effectiveWingProvider {
        case .codex:
            return selected.flatMap { stats[$0.id]?.tightest?.remaining }
        case .antigravity:
            return selectedAgyStats?.tightest?.remaining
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
        try? FileManager.default.createDirectory(at: agyAccountsRoot, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        if let data = try? Data(contentsOf: listFile),
           let saved = try? JSONDecoder().decode([Account].self, from: data) {
            accounts = saved
        } else if FileManager.default.fileExists(atPath: systemHome) {
            accounts = [Account(home: systemHome, isSystem: true)]
        }
        selectedID = UUID(uuidString: UserDefaults.standard.string(forKey: "selected") ?? "") ?? accounts.first?.id

        if let data = try? Data(contentsOf: agyListFile),
           let saved = try? JSONDecoder().decode([AgyAccount].self, from: data) {
            var seenSystem = false
            agyAccounts = saved.compactMap { entry in
                if entry.isSystem {
                    guard !seenSystem else { return nil }
                    seenSystem = true
                    var normalized = entry
                    normalized.home = systemAgyHome
                    return normalized
                }
                let expected = agyAccountsRoot.appendingPathComponent(entry.id.uuidString).path
                guard AntigravityService.isValidManagedHome(expected, id: entry.id, under: agyAccountsRoot),
                      URL(fileURLWithPath: entry.home).standardizedFileURL.path == expected else {
                    return nil
                }
                var normalized = entry
                normalized.home = expected
                return normalized
            }
        } else {
            needsInitialAgyImport = true
        }
        selectedAgyID = UUID(uuidString: UserDefaults.standard.string(forKey: "selectedAgy") ?? "") ?? agyAccounts.first?.id
    }

    private func save() {
        if let data = try? JSONEncoder().encode(accounts) { try? data.write(to: listFile, options: .atomic) }
        UserDefaults.standard.set(selectedID?.uuidString, forKey: "selected")
    }

    private func saveAgy() {
        if let data = try? JSONEncoder().encode(agyAccounts) { try? data.write(to: agyListFile, options: .atomic) }
        UserDefaults.standard.set(selectedAgyID?.uuidString, forKey: "selectedAgy")
    }

    func select(_ account: Account) {
        selectedID = account.id
        adding = false
        confirmingRemove = false
        save()
    }

    func selectAgy(_ account: AgyAccount) {
        selectedAgyID = account.id
        addingAgy = false
        confirmingRemoveAgy = false
        saveAgy()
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
        confirmingRemoveAgy = false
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
        if agyLogin == nil && agyLoginError == nil {
            addingAgy = false
        }
        confirmingRemoveAgy = false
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
            if !hasSystemAgyAccount {
                hasSystemAgyLogin = await Task.detached { [home = systemAgyHome] in
                    await AntigravityService.isSystemSignedIn(binary: binary, home: home)
                }.value
                if needsInitialAgyImport {
                    needsInitialAgyImport = false
                    if hasSystemAgyLogin {
                        let sys = AgyAccount(home: systemAgyHome, isSystem: true)
                        agyAccounts.append(sys)
                        if selectedAgyID == nil { selectedAgyID = sys.id }
                    }
                }
            } else {
                needsInitialAgyImport = false
                hasSystemAgyLogin = true
            }
            let snapshot = agyAccounts.filter { !removingAgyIDs.contains($0.id) }
            let managedRoot = agyAccountsRoot
            let sysHome = systemAgyHome
            await withTaskGroup(of: (AgyAccount, AntigravityStats).self) { group in
                for account in snapshot {
                    let task = Task {
                        await AntigravityService.fetch(binary: binary, account: account,
                                                       managedRoot: managedRoot, systemHome: sysHome)
                    }
                    agyRefreshTasks[account.id] = task
                    group.addTask { await task.value }
                }
                for await (account, fresh) in group {
                    agyRefreshTasks[account.id] = nil
                    guard !removingAgyIDs.contains(account.id),
                          let index = agyAccounts.firstIndex(where: { $0.id == account.id }) else { continue }
                    if agyAccounts[index].email != account.email { agyStats[account.id] = nil }
                    agyAccounts[index] = account
                    var merged = fresh
                    // Keep the last good limits if this attempt failed.
                    if merged.groups.isEmpty {
                        merged.groups = agyStats[account.id]?.groups ?? []
                        if merged.account == nil { merged.account = agyStats[account.id]?.account }
                        if merged.updated == nil { merged.updated = agyStats[account.id]?.updated }
                    }
                    agyStats[account.id] = merged
                    let currentGroup = selectedAntigravityGroups[account.id]
                    if currentGroup == nil || !merged.groups.contains(where: { $0.name == currentGroup }) {
                        selectedAntigravityGroups[account.id] = merged.groups.first?.name
                    }
                }
            }
            saveAgy()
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

    func finishLogin(_ attemptID: UUID, accountID: UUID, success: Bool, error: String?) {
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
            removeFolder(home, under: accountsRoot)
            loginError = error ?? "Sign-in did not finish"
        }
    }

    func cancelLogin() {
        loginServer?.stop()
        loginServer = nil
        if let loginHome { removeFolder(loginHome, under: accountsRoot) }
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
            removeFolder(account.home, under: accountsRoot)
        }
    }

    // MARK: Antigravity Accounts

    func addSystemAgyAccount() {
        guard !hasSystemAgyAccount else { return }
        let account = AgyAccount(home: systemAgyHome, isSystem: true)
        agyAccounts.append(account)
        selectAgy(account)
        Task { await refreshAntigravity() }
    }

    func startAgyLogin() {
        guard agyLogin == nil else { return }
        let attempt = AgyLoginState()
        agyLogin = attempt
        agyLoginError = nil
        let id = UUID()
        let home = agyAccountsRoot.appendingPathComponent(id.uuidString)
        agyLoginHome = home.path

        Task {
            do {
                guard let binary = await locateAgy() else {
                    throw AntigravityError(message: "Antigravity CLI (agy) was not found. Install it, then try again.")
                }
                guard AntigravityService.isValidManagedHome(home.path, id: id, under: agyAccountsRoot) else {
                    throw AntigravityError(message: "Invalid Antigravity account directory.")
                }
                try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                guard agyLogin?.id == attempt.id else {
                    removeAgyFolder(home.path, id: id)
                    return
                }
                let proc = AgyLoginProcess(binary: binary, home: home.path)
                agyLoginProcess = proc
                proc.onURL = { [weak self] url in
                    Task { @MainActor in
                        guard let self, self.agyLogin?.id == attempt.id else { return }
                        self.agyLogin?.url = url
                        self.agyLogin?.message = "Finish signing in in your browser"
                        NSWorkspace.shared.open(url)
                    }
                }
                proc.onComplete = { [weak self] success, error in
                    Task { @MainActor in
                        self?.finishAgyLogin(attempt.id, accountID: id, home: home.path,
                                             binary: binary, success: success, error: error)
                    }
                }
                try proc.start()
            } catch {
                finishAgyLogin(attempt.id, accountID: id, home: home.path,
                               binary: agyBinary, success: false, error: error.localizedDescription)
            }
        }
    }

    private func finishAgyLogin(_ attemptID: UUID, accountID: UUID, home: String,
                                binary: String?, success: Bool, error: String?) {
        let isActiveAttempt = agyLogin?.id == attemptID
        if isActiveAttempt {
            agyLoginProcess = nil
            agyLoginHome = nil
            agyLogin = nil
        }
        if success && isActiveAttempt {
            let account = AgyAccount(id: accountID, home: home, isSystem: false)
            agyAccounts.append(account)
            selectAgy(account)
            Task { await refreshAntigravity() }
        } else if success {
            let stale = AgyAccount(id: accountID, home: home, isSystem: false)
            let managedRoot = agyAccountsRoot
            Task {
                if let binary {
                    await AntigravityService.logout(binary: binary, account: stale, managedRoot: managedRoot)
                }
                removeAgyFolder(home, id: accountID)
            }
        } else {
            removeAgyFolder(home, id: accountID)
            if let error {
                agyLoginError = error
                addingAgy = true
            }
        }
    }

    func cancelAgyLogin() {
        agyLoginProcess?.cancel()
        agyLoginProcess = nil
        agyLoginHome = nil
        agyLogin = nil
        agyLoginError = nil
    }

    func removeSelectedAgy() {
        guard let account = selectedAgy else { return }
        agyAccounts.removeAll { $0.id == account.id }
        agyStats[account.id] = nil
        selectedAntigravityGroups[account.id] = nil
        selectedAgyID = agyAccounts.first?.id
        confirmingRemoveAgy = false
        saveAgy()
        // The Mac's normal Keychain login is only hidden, never signed out.
        guard !account.isSystem else {
            Task { await refreshAntigravity() }
            return
        }
        removingAgyIDs.insert(account.id)
        let managedRoot = agyAccountsRoot
        Task {
            _ = await agyRefreshTasks[account.id]?.value
            agyRefreshTasks[account.id] = nil
            if let binary = await locateAgy() {
                await AntigravityService.logout(binary: binary, account: account, managedRoot: managedRoot)
            }
            removeAgyFolder(account.home, id: account.id)
            removingAgyIDs.remove(account.id)
        }
    }

    private static func shellQuote(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\"'\"'") + "'"
    }

    func agyTerminalCommand(for account: AgyAccount) -> String? {
        let bin = agyBinary ?? "agy"
        let cmd = bin == "agy" ? "agy" : Self.shellQuote(bin)
        let unsetFlags = AntigravityService.harnessEnvironmentKeys
            .map { "-u \($0)" }
            .joined(separator: " ")
        if account.isSystem {
            return "env \(unsetFlags) -u AGY_CLI_FORCE_FILE_TOKEN_STORAGE \(cmd)"
        }
        guard let home = AntigravityService.validatedHome(for: account, managedRoot: agyAccountsRoot,
                                                           systemHome: systemAgyHome) else {
            return nil
        }
        return "env \(unsetFlags) HOME=\(Self.shellQuote(home)) AGY_CLI_FORCE_FILE_TOKEN_STORAGE=1 \(cmd)"
    }

    private func removeAgyFolder(_ path: String, id: UUID) {
        guard AntigravityService.isValidManagedHome(path, id: id, under: agyAccountsRoot) else { return }
        try? FileManager.default.removeItem(atPath: path)
    }

    private func removeFolder(_ path: String, under folderRoot: URL) {
        // Only ever delete folders this app created.
        guard AntigravityService.isSafeChildDirectory(path, under: folderRoot) else { return }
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
