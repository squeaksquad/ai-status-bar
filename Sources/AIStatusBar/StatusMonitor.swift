import AppKit
import AIStatusBarCore
import Foundation

@MainActor
final class StatusMonitor {
    private enum DefaultsKey {
        static let preferences = "aiStatusBar.displayPreferences.v1"
        static let resetCutoffEpoch = "aiStatusBar.resetCutoffEpoch.v1"
    }

    private(set) var config = AppConfig.load()
    private(set) var snapshot = AppSnapshot()
    private(set) var preferences: DisplayPreferences
    private(set) var isRefreshingQuotas = false
    private(set) var isRefreshingBackends = false

    var isRefreshing: Bool {
        isRefreshingQuotas || isRefreshingBackends
    }

    var onUpdate: (() -> Void)?

    private var quotaTimer: Timer?
    private var backendTimer: Timer?
    private var uiTimer: Timer?
    private var sessionTimer: Timer?
    private var isReadingSessions = false
    private var wakeObserver: NSObjectProtocol?

    private var watchedDirectoryPath: String?
    private var dirFD: Int32 = -1
    private var dirSource: DispatchSourceFileSystemObject?
    private var logDebounceWork: DispatchWorkItem?

    init() {
        if let data = UserDefaults.standard.data(forKey: DefaultsKey.preferences),
           let decoded = try? JSONDecoder().decode(DisplayPreferences.self, from: data) {
            self.preferences = decoded
        } else {
            self.preferences = DisplayPreferences()
        }
        reloadWorkerLog(notify: false)
    }

    func start() {
        config = AppConfig.load()
        setupWorkerLogWatcherIfNeeded()
        reloadWorkerLog(notify: false)
        refreshAll()

        quotaTimer = Timer.scheduledTimer(withTimeInterval: 180, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshQuotas()
            }
        }
        backendTimer = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refreshBackends()
            }
        }
        uiTimer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.reloadWorkerLog(notify: true)
            }
        }
        sessionTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.reloadLocalSessions()
            }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.refreshAll()
            }
        }
    }

    func stop() {
        quotaTimer?.invalidate()
        backendTimer?.invalidate()
        uiTimer?.invalidate()
        sessionTimer?.invalidate()
        sessionTimer = nil
        quotaTimer = nil
        backendTimer = nil
        uiTimer = nil
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        teardownWatcher()
    }

    func updatePreferences(_ mutate: (inout DisplayPreferences) -> Void) {
        mutate(&preferences)
        if let encoded = try? JSONEncoder().encode(preferences) {
            UserDefaults.standard.set(encoded, forKey: DefaultsKey.preferences)
        }
        onUpdate?()
    }

    func effectiveCutoffDate(now: Date = Date()) -> Date {
        let midnight = WorkerLog.defaultStartOfToday(now: now)
        let savedEpoch = UserDefaults.standard.double(forKey: DefaultsKey.resetCutoffEpoch)
        if savedEpoch > 0 {
            let savedDate = Date(timeIntervalSince1970: savedEpoch)
            return max(midnight, savedDate)
        }
        return midnight
    }

    func resetTodayCounter() {
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: DefaultsKey.resetCutoffEpoch)
        reloadWorkerLog(notify: true)
    }

    func reloadWorkerLog(notify: Bool = true) {
        let now = Date()
        let cutoff = effectiveCutoffDate(now: now)
        let logURL = config.resolvedWorkerLogURL()
        snapshot.workers = WorkerLog.readSummary(from: logURL, cutoffDate: cutoff, now: now)
        if notify {
            onUpdate?()
        }
    }

    /// Reads OpenCode's session DB off the main thread; notifies only when something changed.
    func reloadLocalSessions() {
        guard !isReadingSessions else { return }
        let backends = config.backends
        guard !backends.isEmpty else {
            if !snapshot.localSessions.isEmpty {
                snapshot.localSessions = []
                onUpdate?()
            }
            return
        }
        isReadingSessions = true
        Task.detached(priority: .utility) { [weak self] in
            let sessions = OpenCodeSessions.read(backends: backends)
            await MainActor.run {
                guard let self else { return }
                self.isReadingSessions = false
                if self.snapshot.localSessions != sessions {
                    self.snapshot.localSessions = sessions
                    self.onUpdate?()
                }
            }
        }
    }

    func refreshAll() {
        config = AppConfig.load()
        setupWorkerLogWatcherIfNeeded()
        reloadWorkerLog(notify: false)
        reloadLocalSessions()
        refreshQuotas()
        refreshBackends()
        onUpdate?()
    }

    func refreshQuotas() {
        guard !isRefreshingQuotas else { return }
        isRefreshingQuotas = true
        onUpdate?()

        Task { [weak self] in
            guard let self else { return }
            await withTaskGroup(of: Void.self) { group in
                group.addTask {
                    let result = await Probes.probeClaudeQuota()
                    await MainActor.run { [weak self] in
                        self?.snapshot.claude = result
                        self?.onUpdate?()
                    }
                }
                group.addTask {
                    let result = await Probes.probeCodexQuota()
                    await MainActor.run { [weak self] in
                        self?.snapshot.codex = result
                        self?.onUpdate?()
                    }
                }
                group.addTask {
                    let result = await Probes.probeAntigravityQuota()
                    await MainActor.run { [weak self] in
                        self?.snapshot.antigravity = result
                        self?.onUpdate?()
                    }
                }
            }
            self.isRefreshingQuotas = false
            self.onUpdate?()
        }
    }

    func refreshBackends() {
        guard !isRefreshingBackends else { return }
        let backendConfigs = config.backends
        guard !backendConfigs.isEmpty else {
            snapshot.backends = BackendHealth(items: [], updatedAt: Date())
            onUpdate?()
            return
        }

        isRefreshingBackends = true
        onUpdate?()

        Task { [weak self] in
            let health = await Probes.probeBackends(configs: backendConfigs)
            await MainActor.run {
                guard let self else { return }
                self.snapshot.backends = health
                self.isRefreshingBackends = false
                self.onUpdate?()
            }
        }
    }

    private func teardownWatcher() {
        logDebounceWork?.cancel()
        logDebounceWork = nil
        dirSource?.cancel()
        dirSource = nil
        if dirFD >= 0 {
            close(dirFD)
            dirFD = -1
        }
        watchedDirectoryPath = nil
    }

    private func setupWorkerLogWatcherIfNeeded() {
        let dirURL = config.resolvedWorkerLogURL().deletingLastPathComponent()
        if watchedDirectoryPath == dirURL.path, dirSource != nil {
            return
        }

        teardownWatcher()
        try? FileManager.default.createDirectory(at: dirURL, withIntermediateDirectories: true)

        let fd = open(dirURL.path, O_EVTONLY)
        guard fd >= 0 else { return }
        self.dirFD = fd
        self.watchedDirectoryPath = dirURL.path

        let watchQueue = DispatchQueue(label: "ai-status-bar.log-watcher")
        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: fd,
            eventMask: [.write, .extend, .rename, .delete, .attrib],
            queue: watchQueue
        )
        source.setEventHandler { [weak self] in
            Task { @MainActor in
                self?.scheduleDebouncedLogReload()
            }
        }
        source.setCancelHandler { [fd] in
            close(fd)
        }
        self.dirSource = source
        source.resume()
    }

    private func scheduleDebouncedLogReload() {
        logDebounceWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            self?.reloadWorkerLog(notify: true)
        }
        logDebounceWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }
}
