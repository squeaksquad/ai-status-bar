import Foundation

public struct BackendConfig: Sendable, Equatable, Codable {
    public var id: String
    public var name: String
    public var shortName: String
    public var url: String?
    public var apiKey: String?
    public var opencodeConfig: String?
    public var opencodeProviderPath: String?
    /// OpenCode provider id whose sessions count as this backend's activity.
    /// Defaults to the segment after `providers.` in `opencodeProviderPath`.
    public var opencodeProviderID: String?
    public var timeoutSeconds: Double?
    public var retries: Int?

    public init(
        id: String,
        name: String,
        shortName: String,
        url: String? = nil,
        apiKey: String? = nil,
        opencodeConfig: String? = nil,
        opencodeProviderPath: String? = nil,
        opencodeProviderID: String? = nil,
        timeoutSeconds: Double? = nil,
        retries: Int? = nil
    ) {
        self.id = id
        self.name = name
        self.shortName = shortName
        self.url = url
        self.apiKey = apiKey
        self.opencodeConfig = opencodeConfig
        self.opencodeProviderPath = opencodeProviderPath
        self.opencodeProviderID = opencodeProviderID
        self.timeoutSeconds = timeoutSeconds
        self.retries = retries
    }
}

public struct AppConfig: Sendable, Equatable, Codable {
    public var backends: [BackendConfig]
    public var workerLogPath: String?
    /// Worker-log locality → label in the dropdown, floating bar and full menu bar.
    public var localityLabels: [String: String]?
    /// Worker-log locality → label in the compact menu bar (defaults: local → Mac, pc → PC).
    public var compactLocalityLabels: [String: String]?

    public init(
        backends: [BackendConfig] = [],
        workerLogPath: String? = nil,
        localityLabels: [String: String]? = nil,
        compactLocalityLabels: [String: String]? = nil
    ) {
        self.backends = backends
        self.workerLogPath = workerLogPath
        self.localityLabels = localityLabels
        self.compactLocalityLabels = compactLocalityLabels
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.backends = try container.decodeIfPresent([BackendConfig].self, forKey: .backends) ?? []
        self.workerLogPath = try container.decodeIfPresent(String.self, forKey: .workerLogPath)
        self.localityLabels = try container.decodeIfPresent([String: String].self, forKey: .localityLabels)
        self.compactLocalityLabels = try container.decodeIfPresent([String: String].self, forKey: .compactLocalityLabels)
    }

    public static var defaultConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/ai-status-bar/config.json")
    }

    public static var defaultOpenCodeConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".config/opencode/opencode.json")
    }

    public static func expandTilde(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed == "~" || trimmed.hasPrefix("~/") else {
            return trimmed
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        if trimmed == "~" { return home }
        let suffix = trimmed.dropFirst(2)
        return (home as NSString).appendingPathComponent(String(suffix))
    }

    /// The config file in use: `AI_STATUS_BAR_CONFIG` if set, else `~/.config/ai-status-bar/config.json`.
    public static func resolvedConfigURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let envPath = environment["AI_STATUS_BAR_CONFIG"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envPath.isEmpty {
            return URL(fileURLWithPath: expandTilde(envPath))
        }
        return defaultConfigURL
    }

    public static func load(
        configURL: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AppConfig {
        let targetURL = configURL ?? resolvedConfigURL(environment: environment)

        guard let data = try? Data(contentsOf: targetURL),
              let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return AppConfig()
        }
        return decoded
    }

    /// Writes the config as pretty-printed JSON, creating the parent directory if needed.
    public func save(
        to configURL: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) throws {
        let targetURL = (configURL ?? Self.resolvedConfigURL(environment: environment)).resolvingSymlinksInPath()
        try FileManager.default.createDirectory(
            at: targetURL.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(self).write(to: targetURL, options: .atomic)
    }

    public func resolvedWorkerLogURL(
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> URL {
        if let envLog = environment["AI_STATUS_BAR_LOG"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !envLog.isEmpty {
            return URL(fileURLWithPath: Self.expandTilde(envLog))
        }
        if let workerLogPath {
            let trimmed = workerLogPath.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return URL(fileURLWithPath: Self.expandTilde(trimmed))
            }
        }
        return WorkerLog.defaultLogURL
    }
}

public enum Config {
    public static func extractDotPath(_ path: String, from dict: [String: Any]) -> [String: Any]? {
        let segments = path.split(separator: ".").map(String.init).filter { !$0.isEmpty }
        guard !segments.isEmpty else { return nil }
        var current: Any = dict
        for key in segments {
            guard let object = current as? [String: Any], let next = object[key] else {
                return nil
            }
            current = next
        }
        return current as? [String: Any]
    }
}
