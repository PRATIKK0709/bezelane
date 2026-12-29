import AppKit

// Apple Music and Spotify expose the same track properties in their scripting dictionaries.
// Address only running players by PID, so reading the controls never launches a player.
nonisolated struct NowPlaying: Equatable, Sendable {
    let pid: pid_t
    enum Player: String, Sendable {
        case spotify = "com.spotify.client", music = "com.apple.Music"
        case safari = "com.apple.Safari", chrome = "com.google.Chrome"

        var isBrowser: Bool { self == .safari || self == .chrome }
        var browserKey: String { "youtube." + rawValue }
    }

    let player: Player
    let title: String
    let artist: String
    let playing: Bool?
    let artworkURL: URL?
    let trackID: String

    var source: String { player == .spotify ? "Spotify" : "Music" }

    private static func code(_ value: String) -> OSType {
        value.utf8.reduce(0) { ($0 << 8) | UInt32($1) }
    }

    private static func event(_ pid: pid_t, _ suite: AEEventClass, _ command: AEEventID) -> NSAppleEventDescriptor {
        NSAppleEventDescriptor(eventClass: suite, eventID: command,
                               targetDescriptor: NSAppleEventDescriptor(processIdentifier: pid),
                               returnID: AEReturnID(kAutoGenerateReturnID), transactionID: AETransactionID(kAnyTransactionID))
    }

    // A property or first element of an Apple Event object (track, artwork, window or tab).
    private static func reference(_ key: String, first: Bool = false,
                                  of parent: NSAppleEventDescriptor? = .null()) -> NSAppleEventDescriptor? {
        guard let parent else { return nil }
        let spec = NSAppleEventDescriptor.record()
        spec.setDescriptor(.init(typeCode: first ? code(key) : typeProperty), forKeyword: AEKeyword(keyAEDesiredClass))
        spec.setDescriptor(.init(enumCode: OSType(first ? formAbsolutePosition : formPropertyID)), forKeyword: AEKeyword(keyAEKeyForm))
        spec.setDescriptor(first ? .init(int32: 1) : .init(typeCode: code(key)), forKeyword: AEKeyword(keyAEKeyData))
        spec.setDescriptor(parent, forKeyword: AEKeyword(keyAEContainer))
        return spec.coerce(toDescriptorType: typeObjectSpecifier)
    }

    private static func read(_ pid: pid_t, _ key: String,
                             of parent: NSAppleEventDescriptor? = .null()) -> NSAppleEventDescriptor? {
        guard let property = reference(key, of: parent) else { return nil }
        let request = event(pid, kAECoreSuite, kAEGetData)
        request.setParam(property, forKeyword: keyDirectObject)
        return result(request)
    }

    private static func result(_ request: NSAppleEventDescriptor) -> NSAppleEventDescriptor? {
        let reply = try? request.sendEvent(options: [.waitForReply, .neverInteract], timeout: 1)
        return reply?.paramDescriptor(forKeyword: keyDirectObject)
    }

    static func current(preferred: pid_t?) -> NowPlaying? {
        var fallback: NowPlaying?
        for player in [Player.spotify, .music, .safari, .chrome] {
            if player.isBrowser && !UserDefaults.standard.bool(forKey: player.browserKey) { continue }
            guard let pid = NSRunningApplication.runningApplications(withBundleIdentifier: player.rawValue).first?.processIdentifier,
                  let item = player.isBrowser ? youtube(pid, player) : song(pid, player) else { continue }
            if item.playing == true { return item }
            if fallback == nil || pid == preferred || item.playing == nil { fallback = item }
        }
        return fallback
    }

    private static func song(_ pid: pid_t, _ player: Player) -> NowPlaying? {
        let track = reference("pTrk")
        guard let state = read(pid, "pPlS")?.enumCodeValue,
              state == code("kPSP") || state == code("kPSp"),
              let title = read(pid, "pnam", of: track)?.stringValue, !title.isEmpty else { return nil }
        let artist = read(pid, "pArt", of: track)?.stringValue ?? ""
        let id = read(pid, player == .music ? "pPIS" : "ID  ", of: track)?.stringValue
        var cover: URL?
        if player == .spotify, let raw = read(pid, "aUrl", of: track)?.stringValue,
           let url = URL(string: raw), url.scheme == "https" { cover = url }
        return NowPlaying(pid: pid, player: player, title: title, artist: artist, playing: state == code("kPSP"),
                          artworkURL: cover, trackID: id ?? title + artist)
    }

    func musicArtwork() -> Data? {
        let artwork = Self.reference("cArt", first: true, of: Self.reference("pTrk"))
        return Self.read(pid, "pRaw", of: artwork)?.data
    }

    static func videoID(_ address: String) -> String? {
        guard let url = URLComponents(string: address), url.scheme == "https",
              let host = url.host, host == "youtube.com" || host.hasSuffix(".youtube.com") else { return nil }
        let parts = url.path.split(separator: "/")
        let id: String?
        if url.path == "/watch" {
            id = url.queryItems?.first { $0.name == "v" }?.value
        } else if parts.count == 2 && ["shorts", "live"].contains(parts[0]) {
            id = String(parts[1])
        } else { return nil }
        guard let id, id.range(of: "^[a-zA-Z0-9_-]{11}$", options: .regularExpression) != nil else { return nil }
        return id
    }

    private static func youtube(_ pid: pid_t, _ player: Player) -> NowPlaying? {
        let safari = player == .safari
        let tab = reference(safari ? "cTab" : "acTa", of: reference("cwin", first: true))
        guard let tab, let address = read(pid, safari ? "pURL" : "URL ", of: tab)?.stringValue,
              let id = videoID(address), let title = read(pid, "pnam", of: tab)?.stringValue else { return nil }

        // Browsers may disallow JavaScript from Apple Events. Never assume a tab is playing.
        let request = event(pid, code(safari ? "sfri" : "CrSu"), code(safari ? "dojs" : "ExJa"))
        let script = "(() => { const v = document.querySelector('video'); return v ? (v.paused ? 'paused' : 'playing') : ''; })()"
        request.setParam(.init(string: script), forKeyword: safari ? keyDirectObject : code("JvSc"))
        request.setParam(tab, forKeyword: safari ? code("dcnm") : keyDirectObject)
        let status = result(request)?.stringValue
        let playing: Bool? = status == "playing" ? true : status == "paused" ? false : nil
        return NowPlaying(pid: pid, player: player, title: title.replacingOccurrences(of: " - YouTube", with: ""),
                          artist: safari ? "YouTube · Safari" : "YouTube · Chrome", playing: playing,
                          artworkURL: URL(string: "https://i.ytimg.com/vi/\(id)/hqdefault.jpg"), trackID: id)
    }

    func send(_ command: MacControls.Playback) -> Bool {
        let action: String
        switch command {
        case .toggle: action = playing == true ? "Paus" : "Play"
        case .previous: action = "Prev"
        case .next: action = "Next"
        }
        let request = Self.event(pid, Self.code(player == .spotify ? "spfy" : "hook"), Self.code(action))
        guard let reply = try? request.sendEvent(options: [.waitForReply, .neverInteract], timeout: 1) else { return false }
        return (reply.paramDescriptor(forKeyword: keyErrorNumber)?.int32Value ?? 0) == 0
    }
}
