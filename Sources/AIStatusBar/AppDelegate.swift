import AppKit
import AIStatusBarCore
import Foundation

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuDelegate {
    private let monitor = StatusMonitor()
    private let updater = UpdateChecker()
    private let settings = SettingsWindowController()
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
        installEditMenu()
        settings.onSaved = { [weak self] in
            self?.monitor.refreshAll()
        }

        monitor.onUpdate = { [weak self] in
            self?.render()
        }
        monitor.start()
        updater.onUpdate = { [weak self] in
            self?.render()
        }
        updater.start()
        render()
    }

    func applicationWillTerminate(_ notification: Notification) {
        monitor.stop()
        updater.stop()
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
        let prefs = monitor.preferences
        let segments = Formatting.formatMenuBarSegments(
            monitor.snapshot,
            prefs: prefs,
            localityLabels: monitor.config.localityLabels,
            compactLocalityLabels: monitor.config.compactLocalityLabels
        )
        let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .medium)
        let title = ProviderIcons.attributedBar(
            segments,
            separator: Formatting.menuBarSeparator(prefs),
            font: font,
            separatorColor: .labelColor,
            monoColor: .labelColor,
            color: { _ in .labelColor },
            spanColor: { tone in
                switch tone {
                case .danger: return .systemRed
                case .warning: return .systemOrange
                case .success: return .systemGreen
                case .caution: return ProviderIcons.cautionColor
                case .pending: return ProviderIcons.pendingColor
                case .info: return .systemBlue
                case .muted: return .secondaryLabelColor
                case .normal: return nil
                }
            }
        )
        var plain = segments.map(\.text).joined(separator: Formatting.menuBarSeparator(prefs))
        if updater.available != nil {
            title.append(NSAttributedString(string: " ↑", attributes: [.font: font, .foregroundColor: NSColor.labelColor]))
            plain += " ↑"
        }
        button.attributedTitle = title
        button.setAccessibilityLabel(plain)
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

        let settingsItem = NSMenuItem(title: "Settings…", action: #selector(handleOpenSettings), keyEquivalent: ",")
        settingsItem.target = self
        menu.addItem(settingsItem)

        addUpdateItems()

        let sourceItem = NSMenuItem(title: "View Source on GitHub", action: #selector(handleOpenSource), keyEquivalent: "")
        sourceItem.target = self
        menu.addItem(sourceItem)

        let loginItem = NSMenuItem(title: "Launch at Login", action: #selector(handleToggleLaunchAtLogin), keyEquivalent: "")
        loginItem.target = self
        loginItem.state = isLaunchAtLoginEnabled() ? .on : .off
        menu.addItem(loginItem)

        let quitItem = NSMenuItem(title: "Quit AI Status Bar", action: #selector(handleQuit), keyEquivalent: "q")
        quitItem.target = self
        menu.addItem(quitItem)
    }

    private static let menuFontSize = NSFont.menuFont(ofSize: 0).pointSize
    private static let textInset: CGFloat = 22
    private static let indentStep: CGFloat = 12

    private func makeHeaderItem(_ title: String, font: NSFont? = nil) -> NSMenuItem {
        makeViewItem(NSAttributedString(
            string: title,
            attributes: [
                .font: font ?? .systemFont(ofSize: Self.menuFontSize, weight: .bold),
                .foregroundColor: NSColor.labelColor,
            ]
        ), topPadding: 2)
    }

    private func makeInfoItem(_ title: String, color: NSColor = .labelColor) -> NSMenuItem {
        let (level, text) = Self.splitIndent(title)
        return makeViewItem(NSAttributedString(
            string: text,
            attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: Self.menuFontSize, weight: .regular),
                .foregroundColor: color,
            ]
        ), level: level)
    }

    /// `5h  97%  · resets in 3h 56m (1:09 PM)` with the percentage emphasized and the reset text muted.
    private func makeQuotaItem(_ window: QuotaWindow, level: Int, now: Date) -> NSMenuItem {
        let size = Self.menuFontSize
        let tone = Formatting.toneForRemaining(window.remainingPercent)
        let pctColor = tone == .normal ? NSColor.labelColor : menuColor(for: tone)
        let line = NSMutableAttributedString()
        line.append(NSAttributedString(string: "\(window.label)  ", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ]))
        line.append(NSAttributedString(string: "\(Int(window.remainingPercent.rounded()))%", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .bold),
            .foregroundColor: pctColor,
        ]))
        line.append(NSAttributedString(string: " left", attributes: [
            .font: NSFont.monospacedDigitSystemFont(ofSize: size, weight: .regular),
            .foregroundColor: NSColor.labelColor,
        ]))
        let reset = Formatting.formatResetSuffix(window.resetsAt, now: now)
        if !reset.isEmpty {
            line.append(NSAttributedString(string: reset, attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: size - 1, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor,
            ]))
        }
        return makeViewItem(line, level: level)
    }

    /// Disabled menu items are always drawn faded by AppKit; a custom view keeps informational rows at full contrast.
    private func makeViewItem(_ text: NSAttributedString, level: Int = 0, topPadding: CGFloat = 0) -> NSMenuItem {
        let label = NSTextField(labelWithAttributedString: text)
        label.lineBreakMode = .byClipping
        label.sizeToFit()
        let inset = Self.textInset + CGFloat(level) * Self.indentStep
        let height = ceil(label.frame.height) + 5 + topPadding
        let container = NSView(frame: NSRect(x: 0, y: 0, width: inset + ceil(label.frame.width) + 16, height: height))
        label.frame.origin = NSPoint(x: inset, y: 2)
        container.addSubview(label)
        let item = NSMenuItem(title: text.string, action: nil, keyEquivalent: "")
        item.view = container
        return item
    }

    /// Converts the leading-space indentation used in row strings into an indent level.
    private static func splitIndent(_ title: String) -> (Int, String) {
        let spaces = title.prefix(while: { $0 == " " }).count
        return (max(0, spaces / 2 - 1), String(title.dropFirst(spaces)))
    }

    private func menuColor(for tone: StatusTone) -> NSColor {
        switch tone {
        case .success: return .systemGreen
        case .warning: return .systemOrange
        case .danger: return .systemRed
        case .caution: return ProviderIcons.cautionColor
        case .pending: return ProviderIcons.pendingColor
        case .info: return .systemBlue
        case .muted: return .secondaryLabelColor
        case .normal: return .labelColor
        }
    }

    private func addProviderSection(title: String, quota: ProviderQuota, now: Date) {
        menu.addItem(makeHeaderItem(title))
        switch quota.status {
        case .ok where !quota.windows.isEmpty:
            for w in quota.windows {
                menu.addItem(makeQuotaItem(w, level: 0, now: now))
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
            menu.addItem(makeHeaderItem(groupName, font: .systemFont(ofSize: Self.menuFontSize - 1, weight: .semibold)))
            for w in grouped[groupName] ?? [] {
                menu.addItem(makeQuotaItem(w, level: 1, now: now))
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
                // Local OpenCode sessions win; otherwise use what the server reports about its own last request.
                let detail = speed.map { " · \($0)" } ?? Formatting.formatServerActivity(backend.server) ?? ""
                text = "  \(backend.name): ● Online" + detail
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
        itemsMenu.addItem(makeToggleItem("Backend Speed", checked: prefs.showBackends, action: #selector(handleToggleBackends)))
        itemsSubmenuParent.submenu = itemsMenu
        menu.addItem(itemsSubmenuParent)
    }

    private func addUpdateItems() {
        if let release = updater.available {
            let title = updater.isInstalling
                ? "Installing \(release.version)…"
                : "Install Update \(release.version)…"
            let item = NSMenuItem(title: title, action: #selector(handleInstallUpdate), keyEquivalent: "")
            item.target = self
            item.isEnabled = !updater.isInstalling
            menu.addItem(item)
        }

        let checkTitle = updater.isChecking ? "Checking for Updates…" : "Check for Updates…"
        let checkItem = NSMenuItem(title: checkTitle, action: #selector(handleCheckForUpdates), keyEquivalent: "")
        checkItem.target = self
        checkItem.isEnabled = !updater.isChecking && !updater.isInstalling
        menu.addItem(checkItem)

        let autoItem = NSMenuItem(title: "Automatically Check for Updates", action: #selector(handleToggleAutoUpdate), keyEquivalent: "")
        autoItem.target = self
        autoItem.state = updater.autoCheckEnabled ? .on : .off
        menu.addItem(autoItem)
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

    @objc private func handleToggleBackends() {
        monitor.updatePreferences { $0.showBackends.toggle() }
    }

    @objc private func handleInstallUpdate() {
        updater.install()
    }

    @objc private func handleToggleAutoUpdate() {
        updater.autoCheckEnabled.toggle()
    }

    @objc private func handleCheckForUpdates() {
        Task {
            let release = await updater.check()
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            if let release {
                alert.messageText = "AI Status Bar \(release.version) is available"
                alert.informativeText = "You have \(updater.currentVersion?.description ?? "an unknown version")."
                alert.addButton(withTitle: "Install")
                alert.addButton(withTitle: "Later")
                if alert.runModal() == .alertFirstButtonReturn {
                    updater.install()
                }
            } else {
                alert.messageText = updater.lastError ?? "AI Status Bar is up to date"
                if updater.lastError == nil {
                    alert.informativeText = "Version \(updater.currentVersion?.description ?? "unknown") is the latest."
                }
                alert.runModal()
            }
        }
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

    @objc private func handleOpenSource() {
        NSWorkspace.shared.open(Updates.repositoryURL)
    }

    @objc private func handleOpenSettings() {
        settings.show()
    }

    /// Accessory apps have no visible main menu, but text fields still need its Edit key equivalents (⌘C/⌘V/⌘Z).
    private func installEditMenu() {
        let mainMenu = NSMenu()
        let editItem = NSMenuItem()
        let edit = NSMenu(title: "Edit")
        edit.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = edit.addItem(withTitle: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        edit.addItem(.separator())
        edit.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        edit.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        edit.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        edit.addItem(withTitle: "Select All", action: #selector(NSText.selectAll(_:)), keyEquivalent: "a")
        edit.addItem(withTitle: "Close Window", action: #selector(NSWindow.performClose(_:)), keyEquivalent: "w")
        editItem.submenu = edit
        mainMenu.addItem(editItem)
        NSApp.mainMenu = mainMenu
    }

    @objc private func handleQuit() {
        NSApplication.shared.terminate(nil)
    }

    private func isLaunchAtLoginEnabled() -> Bool {
        FileManager.default.fileExists(atPath: launchAgentURL.path)
    }
}
