import AppKit
import AIStatusBarCore
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let monitor = StatusMonitor()
    private var statusItem: NSStatusItem?
    private var floatingPanel: FloatingBarPanel?
    private let menu = NSMenu()

    private let launchAgentLabel = "io.github.squeaksquad.ai-status-bar"

    private var launchAgentURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(launchAgentLabel).plist")
    }

    private var installedExecutablePath: String {
        if Bundle.main.bundleURL.pathExtension == "app",
           let execPath = Bundle.main.executablePath,
           FileManager.default.isExecutableFile(atPath: execPath) {
            return execPath
        }
        let systemApp = "/Applications/AIStatusBar.app/Contents/MacOS/AIStatusBar"
        if FileManager.default.isExecutableFile(atPath: systemApp) {
            return systemApp
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Applications/AIStatusBar.app/Contents/MacOS/AIStatusBar")
            .path
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        menu.delegate = self
        menu.autoenablesItems = false
        item.menu = menu
        self.statusItem = item

        monitor.onUpdate = { [weak self] in
            self?.render()
        }
        monitor.start()
        render()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
    }

    func menuWillOpen(_ menu: NSMenu) {
        monitor.reloadWorkerLog(notify: false)
        rebuildMenu()
    }

    private func render() {
        updateStatusItemTitle()
        updateFloatingBar()
        if menu.items.isEmpty || statusItem?.menu != nil {
            rebuildMenu()
        }
    }

    private func updateStatusItemTitle() {
        guard let button = statusItem?.button else { return }
        let title = Formatting.formatMenuBarTitle(
            monitor.snapshot,
            prefs: monitor.preferences,
            localityLabels: monitor.config.localityLabels
        )
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        button.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: font,
                .foregroundColor: NSColor.labelColor,
            ]
        )
    }

    private func updateFloatingBar() {
        if monitor.preferences.showFloatingBar {
            if floatingPanel == nil {
                let panel = FloatingBarPanel()
                panel.onRefresh = { [weak self] in
                    self?.monitor.refreshAll()
                }
                panel.onClose = { [weak self] in
                    self?.monitor.updatePreferences { $0.showFloatingBar = false }
                }
                self.floatingPanel = panel
            }
            floatingPanel?.update(
                snapshot: monitor.snapshot,
                localityLabels: monitor.config.localityLabels,
                isRefreshing: monitor.isRefreshing
            )
            floatingPanel?.orderFrontRegardless()
        } else {
            floatingPanel?.orderOut(nil)
        }
    }

    // MARK: - Menu Construction

    private func rebuildMenu() {
        menu.removeAllItems()
        let now = Date()
        let snap = monitor.snapshot

        let headerTitle = monitor.isRefreshing ? "AI Status (refreshing…)" : "AI Status"
        menu.addItem(makeHeaderItem(headerTitle))

        let anyCLIInstalled = snap.claude.status != .missing
            || snap.codex.status != .missing
            || snap.antigravity.status != .missing

        if !anyCLIInstalled {
            menu.addItem(.separator())
            menu.addItem(makeInfoItem("  No supported CLIs found (claude, codex, agy)", color: .secondaryLabelColor))
        } else {
            if snap.claude.status != .missing {
                menu.addItem(.separator())
                addProviderSection(title: "Claude", quota: snap.claude, now: now)
            }
            if snap.codex.status != .missing {
                menu.addItem(.separator())
                addProviderSection(title: "Codex", quota: snap.codex, now: now)
            }
            if snap.antigravity.status != .missing {
                menu.addItem(.separator())
                addAntigravitySection(quota: snap.antigravity, now: now)
            }
        }

        if Formatting.shouldShowWorkers(snap) {
            menu.addItem(.separator())
            addWorkersSection(snap: snap)
        }

        menu.addItem(.separator())
        addDisplaySection()
        menu.addItem(.separator())

        let refreshItem = NSMenuItem(title: "Refresh Now", action: #selector(handleRefreshNow), keyEquivalent: "r")
        refreshItem.target = self
        menu.addItem(refreshItem)

        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(handleToggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = isLaunchAtLoginEnabled() ? .on : .off
        menu.addItem(loginItem)

        let quitItem = NSMenuItem(title: "Quit AI Status Bar", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private func makeHeaderItem(_ title: String, font: NSFont = .systemFont(ofSize: 12, weight: .semibold)) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(
            string: title,
            attributes: [.font: font, .foregroundColor: NSColor.secondaryLabelColor]
        )
        return item
    }

    private func makeInfoItem(_ title: String, color: NSColor = .labelColor) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: nil, keyEquivalent: "")
        item.isEnabled = false
        item.attributedTitle = NSAttributedString(
            string: title,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .regular),
                .foregroundColor: color,
            ]
        )
        return item
    }

    private func menuColor(for tone: StatusTone) -> NSColor {
        switch tone {
        case .success: return .systemGreen
        case .warning: return .systemOrange
        case .danger: return .systemRed
        case .normal: return .labelColor
        }
    }

    private func addProviderSection(title: String, quota: ProviderQuota, now: Date) {
        menu.addItem(makeHeaderItem(title))
        switch quota.status {
        case .ok where !quota.windows.isEmpty:
            for w in quota.windows {
                let pct = Int(w.remainingPercent.rounded())
                let resetText = Formatting.formatResetSuffix(w.resetsAt, now: now)
                let line = "  \(w.label): \(pct)% left\(resetText)"
                let tone = Formatting.toneForRemaining(w.remainingPercent)
                menu.addItem(makeInfoItem(line, color: tone == .normal ? .labelColor : menuColor(for: tone)))
            }
        case .noPlan:
            menu.addItem(makeInfoItem("  No active subscription plan", color: .secondaryLabelColor))
        case .needsUpdate:
            menu.addItem(makeInfoItem("  Update CLI (`agy update`)", color: .systemOrange))
        default:
            let note = quota.detail ?? "Unavailable"
            menu.addItem(makeInfoItem("  \(note)", color: .secondaryLabelColor))
        }
    }

    private func addAntigravitySection(quota: ProviderQuota, now: Date) {
        menu.addItem(makeHeaderItem("Antigravity"))
        guard quota.status == .ok, !quota.windows.isEmpty else {
            switch quota.status {
            case .needsUpdate:
                menu.addItem(makeInfoItem("  Run `agy update` (v1.5.22+)", color: .systemOrange))
            default:
                menu.addItem(makeInfoItem("  \(quota.detail ?? "Unavailable")", color: .secondaryLabelColor))
            }
            return
        }

        var groupOrder: [String] = []
        var grouped: [String: [QuotaWindow]] = [:]
        for window in quota.windows {
            let groupName = window.group ?? "Models"
            if grouped[groupName] == nil {
                groupOrder.append(groupName)
                grouped[groupName] = []
            }
            grouped[groupName]?.append(window)
        }

        for groupName in groupOrder {
            menu.addItem(makeInfoItem("  \(groupName)", color: .secondaryLabelColor))
            for w in grouped[groupName] ?? [] {
                let pct = Int(w.remainingPercent.rounded())
                let resetText = Formatting.formatResetSuffix(w.resetsAt, now: now)
                let line = "    \(w.label): \(pct)% left\(resetText)"
                let tone = Formatting.toneForRemaining(w.remainingPercent)
                menu.addItem(makeInfoItem(line, color: tone == .normal ? .labelColor : menuColor(for: tone)))
            }
        }
    }

    private func addWorkersSection(snap: AppSnapshot) {
        menu.addItem(makeHeaderItem("Workers & Backends"))

        for backend in snap.backends.items {
            let text: String
            let color: NSColor
            if !backend.configured {
                text = "  \(backend.name): ● Not configured"
                color = .secondaryLabelColor
            } else if backend.online == true {
                let speed = snap.localSessions.first(where: { $0.backendId == backend.id && $0.outputTokensPerSecond != nil })
                    .flatMap { Formatting.formatTokensPerSecond($0.outputTokensPerSecond) }
                text = "  \(backend.name): ● Online" + (speed.map { " · \($0)" } ?? "")
                color = .systemGreen
            } else if backend.online == false {
                text = "  \(backend.name): ● Offline"
                color = .systemRed
            } else {
                text = "  \(backend.name): ● Checking…"
                color = .secondaryLabelColor
            }
            menu.addItem(makeInfoItem(text, color: color))

            for session in snap.localSessions.filter({ $0.backendId == backend.id }).prefix(3) {
                let ctxTone = Formatting.toneForContext(session.contextPercent)
                let sessionColor: NSColor = ctxTone != .normal
                    ? menuColor(for: ctxTone)
                    : (session.busy ? .labelColor : .secondaryLabelColor)
                menu.addItem(makeInfoItem("    \(Formatting.formatSessionLine(session))", color: sessionColor))
            }
        }

        let statusLine = Formatting.formatWorkerStatusLine(
            snap.workers,
            localityLabels: monitor.config.localityLabels
        )
        menu.addItem(makeInfoItem("  \(statusLine.text)", color: statusLine.tone == .normal ? .labelColor : menuColor(for: statusLine.tone)))

        let recentItem = NSMenuItem(title: "Recent Runs (\(snap.workers.counts.total) today)", action: nil, keyEquivalent: "")
        let recentMenu = NSMenu()
        if snap.workers.recent.isEmpty {
            recentMenu.addItem(makeInfoItem("No worker runs since reset", color: .secondaryLabelColor))
        } else {
            let timeFmt = DateFormatter()
            timeFmt.dateFormat = "HH:mm:ss"
            for rec in snap.workers.recent {
                let place = Formatting.formatLocalityLabel(rec.locality, labels: monitor.config.localityLabels)
                let dur = rec.durationSeconds.map { String(format: "%.1fs", $0) } ?? "running"
                let outcome = rec.outcome ?? "done"
                let started = timeFmt.string(from: rec.startedAt)
                let title = "\(started)  \(rec.agent) · \(place) · \(dur) · \(outcome)"
                recentMenu.addItem(makeInfoItem(title))
            }
        }
        recentItem.submenu = recentMenu
        menu.addItem(recentItem)

        let resetCounterItem = NSMenuItem(title: "Reset Today's Counter", action: #selector(handleResetCounter), keyEquivalent: "")
        resetCounterItem.target = self
        menu.addItem(resetCounterItem)
    }

    private func addDisplaySection() {
        let prefs = monitor.preferences

        let floatingItem = NSMenuItem(title: "Show Floating Bar", action: #selector(handleToggleFloatingBar), keyEquivalent: "")
        floatingItem.target = self
        floatingItem.state = prefs.showFloatingBar ? .on : .off
        menu.addItem(floatingItem)

        let compactItem = NSMenuItem(title: "Compact Menu Bar", action: #selector(handleToggleCompact), keyEquivalent: "")
        compactItem.target = self
        compactItem.state = prefs.compactMenuBar ? .on : .off
        menu.addItem(compactItem)

        let itemsSubmenuParent = NSMenuItem(title: "Menu Bar Items", action: nil, keyEquivalent: "")
        let itemsMenu = NSMenu()
        itemsMenu.addItem(makeToggleItem("Claude", checked: prefs.showClaude, action: #selector(handleToggleClaude)))
        itemsMenu.addItem(makeToggleItem("Codex", checked: prefs.showCodex, action: #selector(handleToggleCodex)))
        itemsMenu.addItem(makeToggleItem("Antigravity", checked: prefs.showAntigravity, action: #selector(handleToggleAntigravity)))
        itemsMenu.addItem(makeToggleItem("Workers", checked: prefs.showWorkers, action: #selector(handleToggleWorkers)))
        itemsSubmenuParent.submenu = itemsMenu
        menu.addItem(itemsSubmenuParent)
    }

    private func makeToggleItem(_ title: String, checked: Bool, action: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
        item.target = self
        item.state = checked ? .on : .off
        return item
    }

    // MARK: - Actions

    @objc private func handleRefreshNow() {
        monitor.refreshAll()
    }

    @objc private func handleResetCounter() {
        monitor.resetTodayCounter()
    }

    @objc private func handleToggleFloatingBar() {
        monitor.updatePreferences { $0.showFloatingBar.toggle() }
    }

    @objc private func handleToggleCompact() {
        monitor.updatePreferences { $0.compactMenuBar.toggle() }
    }

    @objc private func handleToggleClaude() {
        monitor.updatePreferences { $0.showClaude.toggle() }
    }

    @objc private func handleToggleCodex() {
        monitor.updatePreferences { $0.showCodex.toggle() }
    }

    @objc private func handleToggleAntigravity() {
        monitor.updatePreferences { $0.showAntigravity.toggle() }
    }

    @objc private func handleToggleWorkers() {
        monitor.updatePreferences { $0.showWorkers.toggle() }
    }

    @objc private func handleToggleLaunchAtLogin() {
        if isLaunchAtLoginEnabled() {
            try? FileManager.default.removeItem(at: launchAgentURL)
        } else {
            let plist: [String: Any] = [
                "Label": launchAgentLabel,
                "ProgramArguments": [installedExecutablePath],
                "RunAtLoad": true,
                "KeepAlive": false,
            ]
            let dir = launchAgentURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let data = try? PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0) {
                try? data.write(to: launchAgentURL, options: .atomic)
            }
        }
        rebuildMenu()
    }

    @objc private func handleQuit() {
        NSApplication.shared.terminate(nil)
    }

    private func isLaunchAtLoginEnabled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }
}
