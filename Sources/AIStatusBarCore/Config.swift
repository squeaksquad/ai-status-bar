import Foundation

public struct BackendConfig: Sendable, Equatable, Codable {
    public let id: String
    public let name: String
    public let shortName: String
    public let url: String?
    public let apiKey: String?
    public let opencodeConfig: String?
    public let opencodeProviderPath: String?
    /// OpenCode provider id whose sessions count as this backend's activity.
    /// Defaults to the segment after `providers.` in `opencodeProviderPath`.
    public let opencodeProviderID: String?
    public let timeoutSeconds: Double?
    public let retries: Int?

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
    public let backends: [BackendConfig]
    public let workerLogPath: String?
    public let localityLabels: [String: String]?

    public init(
        backends: [BackendConfig] = [],
        workerLogPath: String? = nil,
        localityLabels: [String: String]? = nil
    ) {
        self.backends = backends
        self.workerLogPath = workerLogPath
        self.localityLabels = localityLabels
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.backends = try container.decodeIfPresent([BackendConfig].self, forKey: .backends) ?? []
        self.workerLogPath = try container.decodeIfPresent(String.self, forKey: .workerLogPath)
        self.localityLabels = try container.decodeIfPresent([String: String].self, forKey: .localityLabels)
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

    public static func load(
        configURL: URL? = nil,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> AppConfig {
        let targetURL: URL
        if let configURL {
            targetURL = configURL
        } else if let envPath = environment["AI_STATUS_BAR_CONFIG"]?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !envPath.isEmpty {
            targetURL = URL(fileURLWithPath: expandTilde(envPath))
        } else {
            targetURL = defaultConfigURL
        }

        guard let data = try? Data(contentsOf: targetURL),
              let decoded = try? JSONDecoder().decode(AppConfig.self, from: data) else {
            return AppConfig()
        }
        return decoded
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
