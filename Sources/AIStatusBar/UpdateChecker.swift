import AppKit
import AIStatusBarCore
import Foundation

/// Polls GitHub Releases for a newer version and installs a notarized DMG in place.
@MainActor
final class UpdateChecker {
    private enum DefaultsKey {
        static let autoCheck = "aiStatusBar.updates.autoCheck.v1"
        static let lastCheckEpoch = "aiStatusBar.updates.lastCheckEpoch.v1"
    }

    private static let checkInterval: TimeInterval = 24 * 60 * 60

    enum InstallError: LocalizedError {
        case message(String)
        var errorDescription: String? {
            if case .message(let text) = self { return text }
            return nil
        }
    }

    private(set) var available: ReleaseInfo?
    private(set) var isChecking = false
    private(set) var isInstalling = false
    private(set) var lastError: String?

    var onUpdate: (() -> Void)?

    private var timer: Timer?

    let currentVersion: AppVersion? = (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String)
        .flatMap(AppVersion.init)

    var autoCheckEnabled: Bool {
        get { UserDefaults.standard.object(forKey: DefaultsKey.autoCheck) as? Bool ?? true }
        set {
            UserDefaults.standard.set(newValue, forKey: DefaultsKey.autoCheck)
            if newValue { checkIfDue() }
            onUpdate?()
        }
    }

    private var lastCheck: Date? {
        let epoch = UserDefaults.standard.double(forKey: DefaultsKey.lastCheckEpoch)
        return epoch > 0 ? Date(timeIntervalSince1970: epoch) : nil
    }

    func start() {
        // Short delay so launch-time quota probes go first.
        DispatchQueue.main.asyncAfter(deadline: .now() + 10) { [weak self] in
            self?.checkIfDue()
        }
        timer = Timer.scheduledTimer(withTimeInterval: 60 * 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkIfDue() }
        }
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func checkIfDue() {
        guard autoCheckEnabled, currentVersion != nil else { return }
        if let lastCheck, Date().timeIntervalSince(lastCheck) < Self.checkInterval { return }
        Task { await check() }
    }

    /// Returns the newer release, or nil when up to date or the check failed (see `lastError`).
    @discardableResult
    func check() async -> ReleaseInfo? {
        guard !isChecking else { return available }
        isChecking = true
        onUpdate?()
        defer {
            isChecking = false
            onUpdate?()
        }

        var request = URLRequest(url: Updates.latestReleaseAPI, timeoutInterval: 15)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("AIStatusBar/\(currentVersion?.description ?? "dev")", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200 else {
                lastError = "Update check failed (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0))"
                return nil
            }
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: DefaultsKey.lastCheckEpoch)
            lastError = nil
            available = Updates.newerRelease(Updates.parseLatestRelease(data), than: currentVersion)
            return available
        } catch {
            lastError = "Update check failed: \(error.localizedDescription)"
            return nil
        }
    }

    /// Downloads, verifies (same Developer ID team + Gatekeeper), replaces the running bundle, and relaunches.
    /// Falls back to the release page for source builds that aren't Developer ID signed.
    func install() {
        guard let release = available, !isInstalling else { return }
        let bundleURL = Bundle.main.bundleURL

        Task {
            let ownTeam = await Self.teamIdentifier(of: bundleURL)
            guard bundleURL.pathExtension == "app", let ownTeam, let dmgURL = release.dmgURL else {
                NSWorkspace.shared.open(release.pageURL)
                return
            }

            isInstalling = true
            onUpdate?()
            do {
                try await Self.performInstall(dmgURL: dmgURL, expectedTeam: ownTeam, destination: bundleURL)
                Self.relaunch(bundleURL)
            } catch {
                isInstalling = false
                onUpdate?()
                NSApp.activate(ignoringOtherApps: true)
                let alert = NSAlert()
                alert.messageText = "Couldn't install AI Status Bar \(release.version)"
                alert.informativeText = error.localizedDescription
                alert.addButton(withTitle: "Open Release Page")
                alert.addButton(withTitle: "Cancel")
                if alert.runModal() == .alertFirstButtonReturn {
                    NSWorkspace.shared.open(release.pageURL)
                }
            }
        }
    }

    // MARK: - Install steps

    private static func performInstall(dmgURL: URL, expectedTeam: String, destination: URL) async throws {
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("ai-status-bar-update-\(UUID().uuidString)")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: work) }

        let (downloaded, response) = try await URLSession.shared.download(from: dmgURL)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw InstallError.message("Download failed (HTTP \((response as? HTTPURLResponse)?.statusCode ?? 0)).")
        }
        let dmg = work.appendingPathComponent("update.dmg")
        try fm.moveItem(at: downloaded, to: dmg)

        let mountPoint = work.appendingPathComponent("mnt")
        try fm.createDirectory(at: mountPoint, withIntermediateDirectories: true)
        try await run("/usr/bin/hdiutil", ["attach", dmg.path, "-nobrowse", "-readonly", "-noautoopen", "-mountpoint", mountPoint.path])
        defer {
            let detach = Process()
            detach.executableURL = URL(fileURLWithPath: "/usr/bin/hdiutil")
            detach.arguments = ["detach", mountPoint.path, "-force"]
            try? detach.run()
            detach.waitUntilExit()
        }

        guard let appName = try fm.contentsOfDirectory(atPath: mountPoint.path).first(where: { $0.hasSuffix(".app") }) else {
            throw InstallError.message("No app found in the downloaded disk image.")
        }
        let newApp = mountPoint.appendingPathComponent(appName)

        try await run("/usr/bin/codesign", ["--verify", "--deep", "--strict", newApp.path])
        guard await teamIdentifier(of: newApp) == expectedTeam else {
            throw InstallError.message("The downloaded app isn't signed by the same developer (\(expectedTeam)).")
        }
        try await run("/usr/sbin/spctl", ["--assess", "--type", "execute", newApp.path])

        let staged = destination.deletingLastPathComponent().appendingPathComponent(".AIStatusBar-update.app")
        try? fm.removeItem(at: staged)
        try await run("/usr/bin/ditto", [newApp.path, staged.path])
        _ = try fm.replaceItemAt(destination, withItemAt: staged)
    }

    private static func relaunch(_ bundleURL: URL) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", bundleURL.path]
        try? process.run()
        NSApp.terminate(nil)
    }

    private static func teamIdentifier(of app: URL) async -> String? {
        guard let output = try? await run("/usr/bin/codesign", ["-dv", app.path]) else { return nil }
        return Updates.parseTeamIdentifier(codesignOutput: output)
    }

    /// Runs a tool off the main thread; returns combined stdout+stderr, throws on non-zero exit.
    @discardableResult
    private static func run(_ tool: String, _ args: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = args
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = pipe
                do {
                    try process.run()
                } catch {
                    continuation.resume(throwing: error)
                    return
                }
                let data = pipe.fileHandleForReading.readDataToEndOfFile()
                process.waitUntilExit()
                let output = String(decoding: data, as: UTF8.self)
                if process.terminationStatus == 0 {
                    continuation.resume(returning: output)
                } else {
                    let name = (tool as NSString).lastPathComponent
                    let detail = output.trimmingCharacters(in: .whitespacesAndNewlines)
                    continuation.resume(throwing: InstallError.message("\(name) failed: \(detail)"))
                }
            }
        }
    }
}
