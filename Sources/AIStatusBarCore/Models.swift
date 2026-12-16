import Foundation

public enum StatusTone: String, Sendable, Equatable, Codable {
    case normal
    case success
    case warning
    case danger
    /// Getting low (30–50% of a quota left): yellow, darker on a light menu bar.
    case caution
    /// Waiting (a queued request): yellow in dark mode, orange in light.
    case pending
    /// Preparing (a model loading or waking).
    case info
    /// Quiet (idle or asleep).
    case muted
}

public struct QuotaWindow: Sendable, Equatable, Codable {
    public let id: String
    public let label: String
    public let shortLabel: String
    public let group: String?
    public let remainingPercent: Double
    public let resetsAt: Date?

    public init(
        id: String,
        label: String,
        shortLabel: String,
        group: String? = nil,
        remainingPercent: Double,
        resetsAt: Date? = nil
    ) {
        self.id = id
        self.label = label
        self.shortLabel = shortLabel
        self.group = group
        self.remainingPercent = remainingPercent
        self.resetsAt = resetsAt
    }
}

public enum QuotaStatus: String, Sendable, Equatable, Codable {
    case ok
    case missing
    case unavailable
    case noPlan
    case needsUpdate
}

public struct ProviderQuota: Sendable, Equatable, Codable {
    public let status: QuotaStatus
    public let windows: [QuotaWindow]
    public let updatedAt: Date?
    public let detail: String?

    public init(
        status: QuotaStatus,
        windows: [QuotaWindow] = [],
        updatedAt: Date? = nil,
        detail: String? = nil
    ) {
        self.status = status
        self.windows = windows
        self.updatedAt = updatedAt
        self.detail = detail
    }

    public static let initial = ProviderQuota(status: .unavailable, windows: [], updatedAt: nil, detail: nil)
}

/// What a server reports about itself on `<base>/status` (Basalt's `/v1/status`), if it has one.
public struct ServerActivity: Sendable, Equatable, Codable {
    /// Decode speed of the server's most recent request, from any client.
    public let outputTokensPerSecond: Double?
    /// When that request finished.
    public let lastRequestAt: Date?
    /// Requests the server is working on right now, from any client.
    public let inFlight: Int?
    /// Requests waiting for a slot.
    public let queued: Int?
    /// The model is loading.
    public let loading: Bool?
    /// The server has unloaded the model to sleep.
    public let asleep: Bool?

    public init(
        outputTokensPerSecond: Double? = nil,
        lastRequestAt: Date? = nil,
        inFlight: Int? = nil,
        queued: Int? = nil,
        loading: Bool? = nil,
        asleep: Bool? = nil
    ) {
        self.outputTokensPerSecond = outputTokensPerSecond
        self.lastRequestAt = lastRequestAt
        self.inFlight = inFlight
        self.queued = queued
        self.loading = loading
        self.asleep = asleep
    }

    public var busy: Bool { (inFlight ?? 0) > 0 }
}

public struct BackendStatus: Sendable, Equatable, Codable {
    public let id: String
    public let name: String
    public let shortName: String
    public let online: Bool?
    public let configured: Bool
    public let server: ServerActivity?

    public init(
        id: String,
        name: String,
        shortName: String,
        online: Bool? = nil,
        configured: Bool = true,
        server: ServerActivity? = nil
    ) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.online = online
        self.configured = configured
        self.server = server
    }
}

public struct BackendHealth: Sendable, Equatable, Codable {
    public let items: [BackendStatus]
    public let updatedAt: Date?

    public init(items: [BackendStatus] = [], updatedAt: Date? = nil) {
        self.items = items
        self.updatedAt = updatedAt
    }

    public static let initial = BackendHealth(items: [], updatedAt: nil)
}

public struct WorkerRunEvent: Sendable, Equatable, Codable {
    public let ts: Double
    public let run_id: String
    public let pid: Int32
    public let event: String
    public let agent: String
    public let backend: String
    public let locality: String
    public let mode: String?
    public let duration_s: Double?
    public let exit_code: Int?
    public let outcome: String?

    public init(
        ts: Double,
        run_id: String,
        pid: Int32,
        event: String,
        agent: String,
        backend: String,
        locality: String,
        mode: String? = nil,
        duration_s: Double? = nil,
        exit_code: Int? = nil,
        outcome: String? = nil
    ) {
        self.ts = ts
        self.run_id = run_id
        self.pid = pid
        self.event = event
        self.agent = agent
        self.backend = backend
        self.locality = locality
        self.mode = mode
        self.duration_s = duration_s
        self.exit_code = exit_code
        self.outcome = outcome
    }
}

public struct WorkerRunRecord: Sendable, Equatable, Codable {
    public let runId: String
    public let pid: Int32
    public let agent: String
    public let backend: String
    public let locality: String
    public let mode: String
    public let startedAt: Date
    public let endedAt: Date?
    public let durationSeconds: Double?
    public let exitCode: Int?
    public let outcome: String?
    public let isRunning: Bool

    public init(
        runId: String,
        pid: Int32,
        agent: String,
        backend: String,
        locality: String,
        mode: String,
        startedAt: Date,
        endedAt: Date? = nil,
        durationSeconds: Double? = nil,
        exitCode: Int? = nil,
        outcome: String? = nil,
        isRunning: Bool
    ) {
        self.runId = runId
        self.pid = pid
        self.agent = agent
        self.backend = backend
        self.locality = locality
        self.mode = mode
        self.startedAt = startedAt
        self.endedAt = endedAt
        self.durationSeconds = durationSeconds
        self.exitCode = exitCode
        self.outcome = outcome
        self.isRunning = isRunning
    }
}

public struct LocalityCounts: Sendable, Equatable, Codable {
    public static let builtInOrder = ["local", "pc", "cloud"]

    /// Run count per worker-log `locality` value, including custom ones.
    public let byLocality: [String: Int]
    public let total: Int

    public var local: Int { byLocality["local"] ?? 0 }
    public var pc: Int { byLocality["pc"] ?? 0 }
    public var cloud: Int { byLocality["cloud"] ?? 0 }

    public init(byLocality: [String: Int]) {
        self.byLocality = byLocality.filter { $0.value > 0 }
        self.total = self.byLocality.values.reduce(0, +)
    }

    public init(local: Int = 0, pc: Int = 0, cloud: Int = 0, unknown: Int = 0) {
        self.init(byLocality: ["local": local, "pc": pc, "cloud": cloud, "": unknown])
    }

    /// Localities with runs: built-ins first, then custom ones alphabetically, then unlabeled.
    public var orderedLocalities: [String] {
        let custom = byLocality.keys.filter { !Self.builtInOrder.contains($0) && !$0.isEmpty }.sorted()
        return (Self.builtInOrder + custom + [""]).filter { byLocality[$0] != nil }
    }
}

public struct WorkerRunSummary: Sendable, Equatable, Codable {
    public let running: [WorkerRunRecord]
    public let last: WorkerRunRecord?
    public let recent: [WorkerRunRecord]
    public let counts: LocalityCounts

    public init(
        running: [WorkerRunRecord] = [],
        last: WorkerRunRecord? = nil,
        recent: [WorkerRunRecord] = [],
        counts: LocalityCounts = LocalityCounts()
    ) {
        self.running = running
        self.last = last
        self.recent = recent
        self.counts = counts
    }

    public static let empty = WorkerRunSummary()
}

public struct AppSnapshot: Sendable, Equatable, Codable {
    public var claude: ProviderQuota
    public var codex: ProviderQuota
    public var antigravity: ProviderQuota
    public var backends: BackendHealth
    public var workers: WorkerRunSummary
    public var localSessions: [LocalModelSession]

    public init(
        claude: ProviderQuota = .initial,
        codex: ProviderQuota = .initial,
        antigravity: ProviderQuota = .initial,
        backends: BackendHealth = .initial,
        workers: WorkerRunSummary = .empty,
        localSessions: [LocalModelSession] = []
    ) {
        self.claude = claude
        self.codex = codex
        self.antigravity = antigravity
        self.backends = backends
        self.workers = workers
        self.localSessions = localSessions
    }
}

public struct DisplayPreferences: Sendable, Equatable, Codable {
    public var compactMenuBar: Bool
    public var showClaude: Bool
    public var showCodex: Bool
    public var showAntigravity: Bool
    public var showWorkers: Bool
    public var showFloatingBar: Bool
    /// Optional so preferences saved by older versions still decode; nil means shown.
    public var showBackendsSetting: Bool?
    public var showBackends: Bool {
        get { showBackendsSetting ?? true }
        set { showBackendsSetting = newValue }
    }

    public init(
        compactMenuBar: Bool = true,
        showClaude: Bool = true,
        showCodex: Bool = true,
        showAntigravity: Bool = true,
        showWorkers: Bool = true,
        showFloatingBar: Bool = false
    ) {
        self.compactMenuBar = compactMenuBar
        self.showClaude = showClaude
        self.showCodex = showCodex
        self.showAntigravity = showAntigravity
        self.showWorkers = showWorkers
        self.showFloatingBar = showFloatingBar
    }
}
