import Foundation

private final class CodexInitBox: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ai-status-bar.codex-init")
    private var initialized = false

    func markInitializedIfNeeded() -> Bool {
        queue.sync {
            if initialized { return false }
            initialized = true
            return true
        }
    }

    var isInitialized: Bool {
        queue.sync { initialized }
    }
}

private final class SettlementBox<T: Sendable>: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ai-status-bar.settlement")
    private var settled = false
    private let completion: (T) -> Void

    init(_ completion: @escaping (T) -> Void) {
        self.completion = completion
    }

    func finish(_ value: T, cleanup: (() -> Void)? = nil) {
        var shouldRun = false
        queue.sync {
            if !settled {
                settled = true
                shouldRun = true
            }
        }
        guard shouldRun else { return }
        cleanup?()
        completion(value)
    }
}

private final class DataAccumulator: @unchecked Sendable {
    private let queue = DispatchQueue(label: "ai-status-bar.accumulator")
    private var data = Data()
    private var buffer = ""

    func append(_ chunk: Data, maxBytes: Int = 1_048_576) -> Bool {
        queue.sync {
            data.append(chunk)
            return data.count <= maxBytes
        }
    }

    func snapshotData() -> Data {
        queue.sync { data }
    }

    func appendUTF8Lines(_ chunk: Data, maxBytes: Int = 1_048_576) -> (lines: [String], overflow: Bool) {
        queue.sync {
            guard let text = String(data: chunk, encoding: .utf8) else {
                return ([], false)
            }
            buffer += text
            if buffer.utf8.count > maxBytes {
                return ([], true)
            }
            var lines: [String] = []
            while let nl = buffer.firstIndex(of: "\n") {
                let line = String(buffer[..<nl])
                buffer.removeSubrange(...nl)
                lines.append(line)
            }
            return (lines, false)
        }
    }
}

public enum Probes {
    public static func resolveExecutable(
        explicit: String? = nil,
        preferredPaths: [String],
        fallbackName: String
    ) -> String? {
        let fm = FileManager.default
        if let explicit, !explicit.isEmpty {
            return fm.isExecutableFile(atPath: explicit) ? explicit : nil
        }
        for path in preferredPaths {
            if fm.isExecutableFile(atPath: path) {
                return path
            }
        }
        var searchDirs = (ProcessInfo.processInfo.environment["PATH"] ?? "")
            .split(separator: ":")
            .map(String.init)
        let home = fm.homeDirectoryForCurrentUser.path
        for extra in ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "/usr/bin", "/bin"] {
            if !searchDirs.contains(extra) {
                searchDirs.append(extra)
            }
        }
        for dir in searchDirs where !dir.isEmpty {
            let candidate = (dir as NSString).appendingPathComponent(fallbackName)
            if fm.isExecutableFile(atPath: candidate) {
                return candidate
            }
        }
        return nil
    }

    private static func childEnvironment(dropping keysToDrop: [String] = []) -> [String: String] {
        var env = ProcessInfo.processInfo.environment
        for key in keysToDrop {
            env.removeValue(forKey: key)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let extra = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"]
        let currentPath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        let currentParts = currentPath.split(separator: ":").map(String.init)
        let merged = (extra.filter { !currentParts.contains($0) } + currentParts).joined(separator: ":")
        env["PATH"] = merged
        return env
    }

    private static func stopProcess(
        _ process: Process,
        stdin: FileHandle? = nil,
        stdout: FileHandle? = nil,
        stderr: FileHandle? = nil
    ) {
        stdout?.readabilityHandler = nil
        stderr?.readabilityHandler = nil
        try? stdin?.close()
        try? stdout?.close()
        try? stderr?.close()
        if process.isRunning {
            process.terminate()
        }
    }

    // MARK: - Claude

    public static func probeClaudeQuota(
        claudePath: String? = nil,
        timeout: TimeInterval = 20
    ) async -> ProviderQuota {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard let binary = resolveExecutable(
            explicit: claudePath,
            preferredPaths: ["\(home)/.local/bin/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"],
            fallbackName: "claude"
        ) else {
            return ProviderQuota(status: .missing, windows: [], updatedAt: Date(), detail: "claude binary not found")
        }

        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.currentDirectoryURL = FileManager.default.temporaryDirectory
            process.environment = childEnvironment(dropping: [
                "ANTHROPIC_API_KEY",
                "ANTHROPIC_AUTH_TOKEN",
                "ANTHROPIC_BASE_URL",
            ])
            process.arguments = [
                "-p",
                "--input-format", "stream-json",
                "--output-format", "stream-json",
                "--verbose",
                "--no-session-persistence",
                "--setting-sources", "project",
                "--strict-mcp-config",
            ]

            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = FileHandle.nullDevice

            let stdinHandle = stdinPipe.fileHandleForWriting
            let stdoutHandle = stdoutPipe.fileHandleForReading
            let linesAcc = DataAccumulator()
            let timerQueue = DispatchQueue(label: "ai-status-bar.claude-timeout")
            var timer: DispatchWorkItem?

            let box = SettlementBox<ProviderQuota> { result in
                timer?.cancel()
                continuation.resume(returning: result)
            }

            let cleanup: () -> Void = {
                stopProcess(process, stdin: stdinHandle, stdout: stdoutHandle)
            }

            let work = DispatchWorkItem {
                box.finish(
                    ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Claude probe timed out"),
                    cleanup: cleanup
                )
            }
            timer = work
            timerQueue.asyncAfter(deadline: .now() + timeout, execute: work)

            stdoutHandle.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    box.finish(
                        ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Claude closed output"),
                        cleanup: cleanup
                    )
                    return
                }
                let (lines, overflow) = linesAcc.appendUTF8Lines(chunk)
                if overflow {
                    box.finish(
                        ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Claude output overflow"),
                        cleanup: cleanup
                    )
                    return
                }
                for line in lines {
                    guard let data = line.data(using: .utf8),
                          let parsed = parseClaudeControlResponse(data) else {
                        continue
                    }
                    box.finish(parsed, cleanup: cleanup)
                    return
                }
            }

            process.terminationHandler = { _ in
                box.finish(
                    ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Claude exited before usage response"),
                    cleanup: cleanup
                )
            }

            do {
                try process.run()
                let request = #"{"type":"control_request","request_id":"usage","request":{"subtype":"get_usage","skip_behaviors":true}}"# + "\n"
                if let reqData = request.data(using: .utf8) {
                    try stdinHandle.write(contentsOf: reqData)
                }
            } catch {
                box.finish(
                    ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Failed to launch claude"),
                    cleanup: cleanup
                )
            }
        }
    }

    // MARK: - Codex

    public static func probeCodexQuota(
        codexPath: String? = nil,
        timeout: TimeInterval = 15
    ) async -> ProviderQuota {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard let binary = resolveExecutable(
            explicit: codexPath,
            preferredPaths: [
                "/Applications/ChatGPT.app/Contents/Resources/codex-cli/bin/codex",
                "\(home)/.local/bin/codex",
                "/opt/homebrew/bin/codex",
                "/usr/local/bin/codex",
            ],
            fallbackName: "codex"
        ) else {
            return ProviderQuota(status: .missing, windows: [], updatedAt: Date(), detail: "codex binary not found")
        }

        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.currentDirectoryURL = FileManager.default.homeDirectoryForCurrentUser
            process.environment = childEnvironment()
            process.arguments = ["app-server", "--listen", "stdio://"]

            let stdinPipe = Pipe()
            let stdoutPipe = Pipe()
            process.standardInput = stdinPipe
            process.standardOutput = stdoutPipe
            process.standardError = FileHandle.nullDevice

            let stdinHandle = stdinPipe.fileHandleForWriting
            let stdoutHandle = stdoutPipe.fileHandleForReading
            let linesAcc = DataAccumulator()
            let initBox = CodexInitBox()
            let timerQueue = DispatchQueue(label: "ai-status-bar.codex-timeout")
            var timer: DispatchWorkItem?

            let box = SettlementBox<ProviderQuota> { result in
                timer?.cancel()
                continuation.resume(returning: result)
            }

            let cleanup: () -> Void = {
                stopProcess(process, stdin: stdinHandle, stdout: stdoutHandle)
            }

            let work = DispatchWorkItem {
                box.finish(
                    ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Codex probe timed out"),
                    cleanup: cleanup
                )
            }
            timer = work
            timerQueue.asyncAfter(deadline: .now() + timeout, execute: work)

            let sendJSON: @Sendable ([String: Any]) -> Void = { payload in
                guard let jsonData = try? JSONSerialization.data(withJSONObject: payload),
                      var line = String(data: jsonData, encoding: .utf8) else { return }
                line += "\n"
                if let out = line.data(using: .utf8) {
                    try? stdinHandle.write(contentsOf: out)
                }
            }

            stdoutHandle.readabilityHandler = { handle in
                let chunk = handle.availableData
                if chunk.isEmpty {
                    box.finish(
                        ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Codex closed output"),
                        cleanup: cleanup
                    )
                    return
                }
                let (lines, overflow) = linesAcc.appendUTF8Lines(chunk)
                if overflow {
                    box.finish(
                        ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Codex output overflow"),
                        cleanup: cleanup
                    )
                    return
                }
                for line in lines {
                    guard let data = line.data(using: .utf8),
                          let msg = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                          let msgId = (msg["id"] as? NSNumber)?.intValue else {
                        continue
                    }

                    if msgId == 0 {
                        guard initBox.markInitializedIfNeeded() else { continue }
                        if msg["error"] != nil || msg["result"] == nil {
                            box.finish(
                                ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Codex init failed"),
                                cleanup: cleanup
                            )
                            return
                        }
                        sendJSON(["method": "initialized"])
                        sendJSON(["method": "account/rateLimits/read", "id": 1])
                    } else if msgId == 1 {
                        guard initBox.isInitialized else { continue }
                        if msg["error"] != nil {
                            box.finish(
                                ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Codex rate limit read error"),
                                cleanup: cleanup
                            )
                            return
                        }
                        guard let resultObj = msg["result"] as? [String: Any] else {
                            box.finish(
                                ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Missing Codex result"),
                                cleanup: cleanup
                            )
                            return
                        }
                        box.finish(parseCodexRateLimits(resultObj), cleanup: cleanup)
                        return
                    }
                }
            }

            process.terminationHandler = { _ in
                box.finish(
                    ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Codex exited before response"),
                    cleanup: cleanup
                )
            }

            do {
                try process.run()
                sendJSON([
                    "method": "initialize",
                    "id": 0,
                    "params": [
                        "clientInfo": [
                            "name": "ai_status_bar",
                            "title": "AI Status Bar",
                            "version": "0.1.0",
                        ]
                    ],
                ])
            } catch {
                box.finish(
                    ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Failed to launch codex"),
                    cleanup: cleanup
                )
            }
        }
    }

    // MARK: - Antigravity

    public static func probeAntigravityQuota(
        agyPath: String? = nil,
        timeout: TimeInterval = 25
    ) async -> ProviderQuota {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        guard let binary = resolveExecutable(
            explicit: agyPath,
            preferredPaths: ["\(home)/.local/bin/agy", "/opt/homebrew/bin/agy", "/usr/local/bin/agy"],
            fallbackName: "agy"
        ) else {
            return ProviderQuota(status: .missing, windows: [], updatedAt: Date(), detail: "agy binary not found")
        }

        return await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = URL(fileURLWithPath: binary)
            process.currentDirectoryURL = FileManager.default.temporaryDirectory
            process.environment = childEnvironment()
            process.arguments = ["usage", "--json"]

            let stdoutPipe = Pipe()
            let stderrPipe = Pipe()
            process.standardOutput = stdoutPipe
            process.standardError = stderrPipe

            let stdoutHandle = stdoutPipe.fileHandleForReading
            let stderrHandle = stderrPipe.fileHandleForReading
            let stdoutAcc = DataAccumulator()
            let stderrAcc = DataAccumulator()
            let timerQueue = DispatchQueue(label: "ai-status-bar.agy-timeout")
            var timer: DispatchWorkItem?

            let box = SettlementBox<ProviderQuota> { result in
                timer?.cancel()
                continuation.resume(returning: result)
            }

            let cleanup: () -> Void = {
                stopProcess(process, stdout: stdoutHandle, stderr: stderrHandle)
            }

            let work = DispatchWorkItem {
                box.finish(
                    ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Antigravity probe timed out"),
                    cleanup: cleanup
                )
            }
            timer = work
            timerQueue.asyncAfter(deadline: .now() + timeout, execute: work)

            stdoutHandle.readabilityHandler = { handle in
                let chunk = handle.availableData
                if !chunk.isEmpty {
                    _ = stdoutAcc.append(chunk, maxBytes: 2_097_152)
                } else {
                    handle.readabilityHandler = nil
                }
            }

            stderrHandle.readabilityHandler = { handle in
                let chunk = handle.availableData
                if !chunk.isEmpty {
                    _ = stderrAcc.append(chunk, maxBytes: 512_000)
                } else {
                    handle.readabilityHandler = nil
                }
            }

            process.terminationHandler = { proc in
                stdoutHandle.readabilityHandler = nil
                stderrHandle.readabilityHandler = nil
                let remainingOut = (try? stdoutHandle.readToEnd()) ?? Data()
                let remainingErr = (try? stderrHandle.readToEnd()) ?? Data()
                if !remainingOut.isEmpty { _ = stdoutAcc.append(remainingOut, maxBytes: 2_097_152) }
                if !remainingErr.isEmpty { _ = stderrAcc.append(remainingErr, maxBytes: 512_000) }

                let outData = stdoutAcc.snapshotData()
                let errText = String(data: stderrAcc.snapshotData(), encoding: .utf8) ?? ""
                let outText = String(data: outData, encoding: .utf8) ?? ""
                let combined = outText + "\n" + errText

                if proc.terminationStatus != 0 {
                    if combined.contains("unknown subcommand: usage") {
                        box.finish(
                            ProviderQuota(status: .needsUpdate, windows: [], updatedAt: Date(), detail: "Run `agy update` (v1.5.22+ required)"),
                            cleanup: cleanup
                        )
                        return
                    }
                    let parsed = parseAntigravityUsageJSON(outData)
                    if parsed.status == .ok {
                        box.finish(parsed, cleanup: cleanup)
                    } else {
                        box.finish(
                            ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "agy usage exited \(proc.terminationStatus)"),
                            cleanup: cleanup
                        )
                    }
                    return
                }

                box.finish(parseAntigravityUsageJSON(outData), cleanup: cleanup)
            }

            do {
                try process.run()
            } catch {
                box.finish(
                    ProviderQuota(status: .unavailable, windows: [], updatedAt: Date(), detail: "Failed to launch agy"),
                    cleanup: cleanup
                )
            }
        }
    }

    // MARK: - Configurable HTTP Backends

    public static func resolveSecretRef(
        _ value: String?,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> String {
        guard let trimmed = value?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return ""
        }
        if trimmed.hasPrefix("{env:") && trimmed.hasSuffix("}") {
            let start = trimmed.index(trimmed.startIndex, offsetBy: 5)
            let end = trimmed.index(before: trimmed.endIndex)
            let varName = String(trimmed[start..<end])
            return (environment[varName] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        if trimmed.hasPrefix("{file:") && trimmed.hasSuffix("}") {
            let start = trimmed.index(trimmed.startIndex, offsetBy: 6)
            let end = trimmed.index(before: trimmed.endIndex)
            let path = AppConfig.expandTilde(String(trimmed[start..<end]))
            let contents = (try? String(contentsOfFile: path, encoding: .utf8)) ?? ""
            return contents.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    public static func resolveBackendEndpoint(
        _ config: BackendConfig,
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) -> (modelsURL: String?, bearerToken: String) {
        if let directURL = config.url?.trimmingCharacters(in: .whitespacesAndNewlines), !directURL.isEmpty {
            let token = resolveSecretRef(config.apiKey, environment: environment)
            return (directURL, token)
        }

        if let dotPath = config.opencodeProviderPath?.trimmingCharacters(in: .whitespacesAndNewlines), !dotPath.isEmpty {
            let cfgURL: URL
            if let ocPath = config.opencodeConfig?.trimmingCharacters(in: .whitespacesAndNewlines), !ocPath.isEmpty {
                cfgURL = URL(fileURLWithPath: AppConfig.expandTilde(ocPath))
            } else {
                cfgURL = AppConfig.defaultOpenCodeConfigURL
            }

            guard let data = try? Data(contentsOf: cfgURL),
                  let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let section = Config.extractDotPath(dotPath, from: root),
                  let rawBase = section["baseURL"] as? String else {
                return (nil, "")
            }

            let cleaned = rawBase
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
            guard !cleaned.isEmpty else {
                return (nil, "")
            }

            let rawKey = config.apiKey ?? (section["apiKey"] as? String)
            let token = resolveSecretRef(rawKey, environment: environment)
            return ("\(cleaned)/models", token)
        }

        return (nil, "")
    }

    private static func httpGetOK(urlString: String, timeout: TimeInterval, bearerToken: String? = nil) async -> Bool {
        guard let url = URL(string: urlString) else { return false }
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }

        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }

        do {
            let (_, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200..<300).contains(http.statusCode)
        } catch {
            return false
        }
    }

    /// `<base>/status` for a `<base>/models` URL, or nil when the URL doesn't end in `/models`.
    public static func statusURL(forModelsURL modelsURL: String) -> String? {
        let trimmed = modelsURL.replacingOccurrences(of: "/+$", with: "", options: .regularExpression)
        guard trimmed.hasSuffix("/models") else { return nil }
        return String(trimmed.dropLast("/models".count)) + "/status"
    }

    /// Parses a Basalt-style status document. Returns nil unless it carries timings or activity.
    public static func parseServerActivity(_ data: Data) -> ServerActivity? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let timings = root["last_timings"] as? [String: Any]
        let activity = root["activity"] as? [String: Any]
        guard timings != nil || activity != nil else { return nil }
        let tps = (timings?["predicted_per_second"] as? NSNumber)?.doubleValue
        let at = ((timings?["at"] ?? activity?["last_request_at"]) as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue) }
        let inFlight = (activity?["in_flight"] as? NSNumber)?.intValue
        let queued = ((root["concurrency"] as? [String: Any])?["queued"] as? NSNumber)?.intValue
        return ServerActivity(
            outputTokensPerSecond: tps.flatMap { $0 > 0 ? $0 : nil }, lastRequestAt: at, inFlight: inFlight,
            queued: queued, loading: root["loading"] as? Bool, asleep: root["asleep"] as? Bool
        )
    }

    private static func fetchServerActivity(modelsURL: String, timeout: TimeInterval, bearerToken: String?) async -> ServerActivity? {
        guard let statusURL = statusURL(forModelsURL: modelsURL), let url = URL(string: statusURL) else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = timeout
        config.timeoutIntervalForResource = timeout
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let bearerToken, !bearerToken.isEmpty {
            request.setValue("Bearer \(bearerToken)", forHTTPHeaderField: "Authorization")
        }
        guard let (data, response) = try? await session.data(for: request),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
        return parseServerActivity(data)
    }

    public static func probeBackends(
        configs: [BackendConfig],
        environment: [String: String] = ProcessInfo.processInfo.environment
    ) async -> BackendHealth {
        guard !configs.isEmpty else {
            return BackendHealth(items: [], updatedAt: Date())
        }

        var indexedResults: [(Int, BackendStatus)] = []
        await withTaskGroup(of: (Int, BackendStatus).self) { group in
            for (index, cfg) in configs.enumerated() {
                group.addTask {
                    let resolved = resolveBackendEndpoint(cfg, environment: environment)
                    guard let modelsURL = resolved.modelsURL, !modelsURL.isEmpty else {
                        return (index, BackendStatus(id: cfg.id, name: cfg.name, shortName: cfg.shortName, online: nil, configured: false))
                    }

                    let timeout = max(0.5, cfg.timeoutSeconds ?? 2.5)
                    let maxRetries = max(0, cfg.retries ?? 0)
                    var ok = false
                    for attempt in 0...maxRetries {
                        if await httpGetOK(urlString: modelsURL, timeout: timeout, bearerToken: resolved.bearerToken) {
                            ok = true
                            break
                        }
                        if attempt < maxRetries {
                            try? await Task.sleep(nanoseconds: 500_000_000)
                        }
                    }

                    // Servers without a status endpoint (404, other format) just report no activity.
                    let server = ok ? await fetchServerActivity(modelsURL: modelsURL, timeout: timeout, bearerToken: resolved.bearerToken) : nil
                    return (index, BackendStatus(id: cfg.id, name: cfg.name, shortName: cfg.shortName, online: ok, configured: true, server: server))
                }
            }

            for await result in group {
                indexedResults.append(result)
            }
        }

        let ordered = indexedResults.sorted { $0.0 < $1.0 }.map(\.1)
        return BackendHealth(items: ordered, updatedAt: Date())
    }
}
