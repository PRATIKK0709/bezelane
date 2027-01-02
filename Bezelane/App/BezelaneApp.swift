// Bezelane — Mac controls and Codex limits in the notch.

import SwiftUI
import AppKit
import Combine

final class NotchPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    // Without this, macOS pushes the window down below the menu bar.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}

final class FirstClickHostingView: NSHostingView<NotchView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = AppModel()
    private var panel: NotchPanel!
    private var statusItem: NSStatusItem!
    private var timers: [Timer] = []
    private var cancellables: Set<AnyCancellable> = []
    private var isPanelOpen = false
    private var insideTicks = 0
    private var outsideTicks = 0

    func applicationDidFinishLaunching(_ notification: Notification) {
        panel = NotchPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                           backing: .buffered, defer: false)
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue + 2)
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        panel.isMovable = false
        panel.hidesOnDeactivate = false

        let host = FirstClickHostingView(rootView: NotchView(model: model))
        host.sizingOptions = []
        host.safeAreaRegions = []
        panel.contentView = host

        measureScreen()
        panel.orderFrontRegardless()
        makeStatusItem()

        NotificationCenter.default.addObserver(
            self, selector: #selector(measureScreen),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)

        model.objectWillChange
            .sink { [weak self] _ in
                DispatchQueue.main.async {
                    guard let self, self.isPanelOpen, self.model.expanded else { return }
                    let target = self.model.openHeight
                    if abs(self.panel.frame.height - target) > 0.5 {
                        self.updateExpandedHeight(target)
                    }
                }
            }
            .store(in: &cancellables)

        Task.detached { NotchHalftoneBackground.prewarm() }

        timers = [
            Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in self?.trackMouse() }
            },
            Timer.scheduledTimer(withTimeInterval: 300, repeats: true) { [weak self] _ in
                Task { @MainActor [weak self] in await self?.model.refreshAll() }
            }
        ]
        Task { await model.refreshAll() }
    }

    /// Reads the real notch size from macOS, so it lines up at any display scaling.
    @objc private func measureScreen() {
        guard let screen = NSScreen.screens.first(where: { $0.safeAreaInsets.top > 0 })
                ?? NSScreen.screens.first else { return }
        var g = NotchGeometry()
        g.screenTop = screen.frame.maxY
        g.midX = screen.frame.midX
        if screen.safeAreaInsets.top > 0,
           let left = screen.auxiliaryTopLeftArea,
           let right = screen.auxiliaryTopRightArea {
            g.notchHeight = screen.safeAreaInsets.top
            g.notchWidth = screen.frame.width - left.width - right.width
            g.midX = screen.frame.minX + left.width + g.notchWidth / 2
        } else {
            // External display without a notch: draw a small one in the menu bar.
            g.notchHeight = max(24, screen.frame.maxY - screen.visibleFrame.maxY)
            g.notchWidth = 180
        }
        model.geometry = g
        panel.setFrame(frame(expanded: isPanelOpen), display: true)
    }

    private func frame(expanded: Bool) -> NSRect {
        let g = model.geometry
        let width = expanded
            ? Metrics.openWidth + Metrics.openFlare * 2
            : g.notchWidth + (model.showWings ? Metrics.wing * 2 : 0) + Metrics.closedFlare * 2
        let height = expanded ? model.openHeight : g.notchHeight
        return NSRect(x: g.midX - width / 2, y: g.screenTop - height, width: width, height: height)
    }

    private func updateExpandedHeight(_ targetHeight: CGFloat) {
        guard isPanelOpen, model.expanded, abs(panel.frame.height - targetHeight) > 0.5 else { return }
        let targetFrame = frame(expanded: true)
        if targetHeight >= panel.frame.height {
            panel.setFrame(targetFrame, display: true)
        } else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.42) { [weak self] in
                guard let self, self.isPanelOpen, self.model.expanded, self.model.openHeight == targetHeight else { return }
                self.panel.setFrame(self.frame(expanded: true), display: true)
            }
        }
    }

    private func trackMouse() {
        let mouse = NSEvent.mouseLocation
        let area = frame(expanded: isPanelOpen)
        let inside = mouse.x >= area.minX && mouse.x <= area.maxX
            && mouse.y >= area.minY && mouse.y <= area.maxY + 1
        insideTicks = inside ? insideTicks + 1 : 0
        outsideTicks = inside ? 0 : outsideTicks + 1

        if !isPanelOpen && insideTicks == 1 && !model.pinned {
            Task { await model.refreshPlayback() }
        }
        if !isPanelOpen && (insideTicks >= 2 || model.pinned) {
            open()
        } else if isPanelOpen && !model.pinned && outsideTicks >= 5 && NSEvent.pressedMouseButtons == 0 {
            close()
        }
    }

    private func open() {
        guard !isPanelOpen else { return }
        isPanelOpen = true
        // Pre-size the transparent panel first so SwiftUI animates cleanly out of the closed notch.
        panel.setFrame(frame(expanded: true), display: false)
        panel.contentView?.layoutSubtreeIfNeeded()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isPanelOpen else { return }
            self.model.beginExpand()
            Task { await self.model.refreshPlayback() }
        }
    }

    private func close() {
        guard isPanelOpen else { return }
        isPanelOpen = false
        model.beginCollapse()
        // Wait for the collapse spring to settle before shrinking NSPanel and clearing transient state.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.44) { [weak self] in
            guard let self, !self.isPanelOpen, !self.model.expanded else { return }
            self.model.finishCollapse()
            self.panel.setFrame(self.frame(expanded: false), display: true)
        }
    }

    private func makeStatusItem() {
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        statusItem.button?.image = NSImage(named: "BezelaneMark")
        statusItem.button?.setAccessibilityLabel("Bezelane")
        let menu = NSMenu()
        menu.addItem(withTitle: "Open (keep open)", action: #selector(pinOpen), keyEquivalent: "")
        menu.addItem(withTitle: "Refresh limits", action: #selector(refreshNow), keyEquivalent: "r")
        let wings = menu.addItem(withTitle: "Show percentage beside notch",
                                 action: #selector(toggleWings(_:)), keyEquivalent: "")
        wings.state = model.showWings ? .on : .off
        for player in [NowPlaying.Player.safari, .chrome] {
            let browser = player == .safari ? "Safari" : "Chrome"
            let item = menu.addItem(withTitle: "Show YouTube from " + browser,
                                    action: #selector(toggleBrowser(_:)), keyEquivalent: "")
            item.representedObject = player.browserKey
            item.state = UserDefaults.standard.bool(forKey: player.browserKey) ? .on : .off
            item.toolTip = "Read the active tab and load thumbnails for YouTube videos."
        }
        for item in menu.items { item.target = self }
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Bezelane",
                     action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        statusItem.menu = menu
    }

    @objc private func pinOpen() {
        model.pinned = true
        open()
    }

    @objc private func refreshNow() { Task { await model.refreshAll() } }

    @objc private func toggleBrowser(_ item: NSMenuItem) {
        guard let key = item.representedObject as? String else { return }
        item.state = item.state == .on ? .off : .on
        UserDefaults.standard.set(item.state == .on, forKey: key)
    }

    @objc private func toggleWings(_ item: NSMenuItem) {
        model.showWings.toggle()
        UserDefaults.standard.set(model.showWings, forKey: "showWings")
        item.state = model.showWings ? .on : .off
        panel.setFrame(frame(expanded: model.expanded), display: true)
    }
}

@main
enum BezelaneApp {
    @MainActor static func main() {
        signal(SIGPIPE, SIG_IGN)   // a closed Codex pipe must not crash the app
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)   // no Dock icon
        withExtendedLifetime(delegate) { app.run() }
    }
}
