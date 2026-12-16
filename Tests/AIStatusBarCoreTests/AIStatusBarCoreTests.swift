import AIStatusBarCore
import Foundation
import Testing

@Suite("AIStatusBarCore")
struct AIStatusBarCoreTests {
    // MARK: - Claude parser

    @Test("Parses Claude control_response with model_scoped Fable window")
    func parseClaudeControlResponseModelScoped() throws {
        let json = """
        {
          "type": "control_response",
          "response": {
            "request_id": "usage",
            "subtype": "success",
            "response": {
              "rate_limits_available": true,
              "rate_limits": {
                "five_hour": { "utilization": 3, "resets_at": "2026-12-07T22:00:00Z" },
                "seven_day": { "utilization": 23, "resets_at": "2026-12-11T18:00:00Z" },
                "model_scoped": [
                  { "display_name": "Fable", "utilization": 37, "resets_at": 1797012000 }
                ]
              }
            }
          }
        }
        """.data(using: .utf8)!

        let quota = try #require(parseClaudeControlResponse(json))
        #expect(quota.status == .ok)
        #expect(quota.windows.map(\.id) == ["five_hour", "seven_day", "fable"])
        #expect(abs(quota.windows[0].remainingPercent - 97) < 0.01)
        #expect(abs(quota.windows[1].remainingPercent - 77) < 0.01)
        #expect(abs(quota.windows[2].remainingPercent - 63) < 0.01)
        #expect(quota.windows[0].resetsAt != nil)
        #expect(quota.windows[2].resetsAt != nil)
    }

    @Test("Parses Claude limits[] fallback and clamps percentages")
    func parseClaudeControlResponseLimitsFallbackAndClamping() throws {
        let json = """
        {
          "type": "control_response",
          "response": {
            "request_id": "usage",
            "subtype": "success",
            "response": {
              "rate_limits": {
                "five_hour": { "utilization": 120 },
                "seven_day": { "utilization": -5 },
                "limits": [
                  {
                    "kind": "weekly_scoped",
                    "scope": { "model": { "display_name": "Claude Fable 5.2" } },
                    "percent": 12.5,
                    "resets_at": "2026-12-12T00:00:00.500Z"
                  }
                ]
              }
            }
          }
        }
        """.data(using: .utf8)!

        let quota = try #require(parseClaudeControlResponse(json))
        #expect(quota.status == .ok)
        #expect(abs(quota.windows[0].remainingPercent - 0) < 0.01)
        #expect(abs(quota.windows[1].remainingPercent - 100) < 0.01)
        #expect(quota.windows[2].id == "fable")
        #expect(abs(quota.windows[2].remainingPercent - 87.5) < 0.01)
    }

    @Test("Handles Claude noPlan, error, and non-usage lines")
    func parseClaudeControlResponseNoPlanAndError() {
        let noPlan = """
        {
          "type": "control_response",
          "response": {
            "request_id": "usage",
            "subtype": "success",
            "response": { "rate_limits_available": false }
          }
        }
        """.data(using: .utf8)!
        #expect(parseClaudeControlResponse(noPlan)?.status == .noPlan)

        let failed = """
        {
          "type": "control_response",
          "response": { "request_id": "usage", "subtype": "error" }
        }
        """.data(using: .utf8)!
        #expect(parseClaudeControlResponse(failed)?.status == .unavailable)

        let unrelated = #"{"type":"system","subtype":"init"}"#.data(using: .utf8)!
        #expect(parseClaudeControlResponse(unrelated) == nil)
    }

    // MARK: - Codex parser

    @Test("Parses Codex rateLimitsByLimitId and legacy rateLimits")
    func parseCodexRateLimitsByIdAndLegacy() {
        let byId: [String: Any] = [
            "rateLimitsByLimitId": [
                "codex": [
                    "secondary": ["windowDurationMins": 10080, "usedPercent": 19, "resetsAt": 1797012000],
                    "primary": ["windowDurationMins": 300, "usedPercent": 5, "resetsAt": 1796670000],
                ]
            ]
        ]
        let q1 = parseCodexRateLimits(byId)
        #expect(q1.status == .ok)
        #expect(q1.windows.map(\.id) == ["300", "10080"])
        #expect(abs(q1.windows[0].remainingPercent - 95) < 0.01)
        #expect(abs(q1.windows[1].remainingPercent - 81) < 0.01)

        let legacy: [String: Any] = [
            "rateLimits": [
                "limitId": "codex",
                "primary": ["windowDurationMins": 300, "usedPercent": 10, "resetsAt": 0],
                "secondary": ["windowDurationMins": 10080, "usedPercent": 40, "resetsAt": 1797012000],
            ]
        ]
        let q2 = parseCodexRateLimits(legacy)
        #expect(q2.status == .ok)
        #expect(abs(q2.windows[0].remainingPercent - 90) < 0.01)
        #expect(q2.windows[0].resetsAt == nil)
        #expect(abs(q2.windows[1].remainingPercent - 60) < 0.01)
    }

    // MARK: - Antigravity parser

    @Test("Parses Antigravity usage JSON and normalizes group order and epoch-0 resets")
    func parseAntigravityUsageJSONPayload() {
        let raw = """
        I1207 14:20:00 some pre-json log line
        {"conversation_id":"","status":"SUCCESS","command":{"name":"usage","data":{"groups":[{"name":"Claude and GPT models","buckets":[{"id":"3p-weekly","window":"weekly","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"},{"id":"3p-5h","window":"5h","remaining_fraction":1,"reset_time":"1970-01-01T00:00:00Z"}]},{"name":"Gemini Models","buckets":[{"id":"gemini-weekly","name":"Weekly Limit Remaining","window":"weekly","remaining_fraction":0.94006,"reset_time":"2026-12-14T16:14:15Z"},{"id":"gemini-5h","name":"Five Hour Limit Remaining","window":"5h","remaining_fraction":0.79025,"reset_time":"2026-12-07T21:14:15Z"}]}]}}}
        """.data(using: .utf8)!

        let quota = parseAntigravityUsageJSON(raw)
        #expect(quota.status == .ok)
        #expect(quota.windows.map(\.id) == ["gemini-5h", "gemini-weekly", "3p-5h", "3p-weekly"])
        #expect(abs(quota.windows[0].remainingPercent - 79.025) < 0.01)
        #expect(abs(quota.windows[1].remainingPercent - 94.006) < 0.01)
        #expect(quota.windows[0].resetsAt != nil)
        #expect(quota.windows[2].resetsAt == nil)
        #expect(quota.windows[3].resetsAt == nil)
    }

    // MARK: - Config & Backends

    @Test("AppConfig returns empty defaults when missing and resolves direct and OpenCode backend endpoints")
    func appConfigAndBackendResolution() throws {
        let missingURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-status-bar-missing-\(UUID().uuidString).json")
        let missing = AppConfig.load(configURL: missingURL, environment: [:])
        #expect(missing.backends.isEmpty)
        #expect(missing.workerLogPath == nil)

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-status-bar-cfg-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let ocConfigURL = tempDir.appendingPathComponent("opencode.json")
        let ocConfigJSON = """
        {
          "providers": {
            "remote": {
              "settings": {
                "baseURL": "http://192.168.1.50:8080/v1/",
                "apiKey": "{env:TEST_REMOTE_KEY}"
              }
            }
          }
        }
        """
        try ocConfigJSON.write(to: ocConfigURL, atomically: true, encoding: .utf8)

        let appCfgURL = tempDir.appendingPathComponent("config.json")
        let appCfgJSON = """
        {
          "backends": [
            {
              "id": "local",
              "name": "Local LLM",
              "shortName": "Local",
              "url": "http://127.0.0.1:8000/v1/models",
              "apiKey": "{env:TEST_LOCAL_KEY}"
            },
            {
              "id": "remote",
              "name": "Remote Server",
              "shortName": "Remote",
              "opencodeConfig": "\(ocConfigURL.path)",
              "opencodeProviderPath": "providers.remote.settings"
            }
          ],
          "workerLogPath": "\(tempDir.path)/runs.jsonl",
          "localityLabels": { "pc": "Server" }
        }
        """
        try appCfgJSON.write(to: appCfgURL, atomically: true, encoding: .utf8)

        let env = [
            "TEST_LOCAL_KEY": "local-secret",
            "TEST_REMOTE_KEY": "remote-secret",
        ]
        let loaded = AppConfig.load(configURL: appCfgURL, environment: env)
        #expect(loaded.backends.count == 2)
        #expect(loaded.localityLabels?["pc"] == "Server")
        #expect(loaded.resolvedWorkerLogURL(environment: [:]).path == "\(tempDir.path)/runs.jsonl")

        let localResolved = Probes.resolveBackendEndpoint(loaded.backends[0], environment: env)
        #expect(localResolved.modelsURL == "http://127.0.0.1:8000/v1/models")
        #expect(localResolved.bearerToken == "local-secret")

        let remoteResolved = Probes.resolveBackendEndpoint(loaded.backends[1], environment: env)
        #expect(remoteResolved.modelsURL == "http://192.168.1.50:8080/v1/models")
        #expect(remoteResolved.bearerToken == "remote-secret")
    }

    // MARK: - Worker log

    @Test("Resolves {file:} secret references, trimming whitespace and returning empty when missing")
    func resolveFileSecretRef() throws {
        let keyURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-status-bar-key-\(UUID().uuidString).key")
        try "sk-test-123\n".write(to: keyURL, atomically: true, encoding: .utf8)
        defer { try? FileManager.default.removeItem(at: keyURL) }
        #expect(Probes.resolveSecretRef("{file:\(keyURL.path)}", environment: [:]) == "sk-test-123")
        #expect(Probes.resolveSecretRef("{file:/nonexistent/\(UUID().uuidString)}", environment: [:]) == "")
        #expect(Probes.resolveSecretRef("{env:K}", environment: ["K": " v "]) == "v")
    }

    @Test("Summarizes worker JSONL runs, PID liveness, cutoff filtering, and locality counts")
    func workerLogSummarize() {
        let now = Date(timeIntervalSince1970: 1_796_670_000)
        let cutoff = now.addingTimeInterval(-3600)
        let events = [
            WorkerRunEvent(ts: cutoff.timeIntervalSince1970 - 60, run_id: "old", pid: 100, event: "start", agent: "worker-a", backend: "remote", locality: "pc", mode: "tools"),
            WorkerRunEvent(ts: cutoff.timeIntervalSince1970 - 50, run_id: "old", pid: 100, event: "end", agent: "worker-a", backend: "remote", locality: "pc", mode: "tools", duration_s: 10, exit_code: 0, outcome: "succeeded"),
            WorkerRunEvent(ts: now.timeIntervalSince1970 - 300, run_id: "r1", pid: 101, event: "start", agent: "worker-local", backend: "omlx", locality: "local", mode: "tools"),
            WorkerRunEvent(ts: now.timeIntervalSince1970 - 290, run_id: "r1", pid: 101, event: "end", agent: "worker-local", backend: "omlx", locality: "local", mode: "tools", duration_s: 10, exit_code: 0, outcome: "succeeded"),
            WorkerRunEvent(ts: now.timeIntervalSince1970 - 120, run_id: "r2", pid: 102, event: "start", agent: "worker-a", backend: "remote", locality: "pc", mode: "tools"),
            WorkerRunEvent(ts: now.timeIntervalSince1970 - 10, run_id: "r3", pid: 103, event: "start", agent: "worker-b", backend: "remote", locality: "pc", mode: "analyst"),
        ]

        let summary = WorkerLog.summarize(events, cutoffDate: cutoff, now: now, isPidAlive: { pid in pid == 103 })
        #expect(summary.counts.total == 3)
        #expect(summary.counts.local == 1)
        #expect(summary.counts.pc == 2)
        #expect(summary.running.map(\.runId) == ["r3"])
        #expect(summary.last?.runId == "r3")
        let r2 = summary.recent.first { $0.runId == "r2" }
        #expect(r2?.isRunning == false)
        #expect(r2?.outcome == "interrupted")
    }

    // MARK: - Formatting

    @Test("Formats menu bar, floating bar, auto-hides missing CLIs, and hides idle workers when unconfigured")
    func formattingMenuBarFloatingBarAndMissingHiding() {
        let now = Date(timeIntervalSince1970: 1_796_670_000)
        #expect(Formatting.formatRelativeReset(now.addingTimeInterval(35), now: now) == "<1m")
        #expect(Formatting.formatRelativeReset(now.addingTimeInterval(6720), now: now) == "1h 52m")
        #expect(Formatting.formatRelativeReset(now.addingTimeInterval(590400), now: now) == "6d 20h")
        #expect(Formatting.formatRelativeReset(now.addingTimeInterval(-10), now: now) == nil)

        #expect(Formatting.toneForRemaining(10) == .danger)
        #expect(Formatting.toneForRemaining(25) == .warning)
        #expect(Formatting.toneForRemaining(40) == .caution)
        #expect(Formatting.toneForRemaining(80) == .success)

        var snap = AppSnapshot()
        snap.claude = ProviderQuota(status: .ok, windows: [
            QuotaWindow(id: "five_hour", label: "5h", shortLabel: "5h", remainingPercent: 97),
            QuotaWindow(id: "seven_day", label: "Weekly", shortLabel: "W", remainingPercent: 77),
            QuotaWindow(id: "fable", label: "Fable", shortLabel: "F", remainingPercent: 63),
        ])
        snap.codex = ProviderQuota(status: .ok, windows: [
            QuotaWindow(id: "300", label: "5h", shortLabel: "5h", remainingPercent: 95),
            QuotaWindow(id: "10080", label: "Weekly", shortLabel: "W", remainingPercent: 81),
        ])
        snap.antigravity = ProviderQuota(status: .ok, windows: [
            QuotaWindow(id: "gemini-5h", label: "5h", shortLabel: "5h", group: "Gemini Models", remainingPercent: 79),
            QuotaWindow(id: "gemini-weekly", label: "Weekly", shortLabel: "W", group: "Gemini Models", remainingPercent: 94),
            QuotaWindow(id: "3p-5h", label: "5h", shortLabel: "5h", group: "Claude and GPT models", remainingPercent: 100),
        ])
        snap.backends = BackendHealth(items: [
            BackendStatus(id: "remote", name: "Remote", shortName: "PC", online: true, configured: true),
            BackendStatus(id: "local", name: "Local", shortName: "Mac", online: false, configured: true),
        ])
        snap.workers = WorkerRunSummary(
            running: [],
            last: WorkerRunRecord(runId: "r1", pid: 1, agent: "worker-a", backend: "remote", locality: "pc", mode: "tools", startedAt: now, isRunning: false),
            recent: [],
            counts: LocalityCounts(local: 9, pc: 9)
        )

        var prefs = DisplayPreferences()
        #expect(Formatting.formatMenuBarTitle(snap, prefs: prefs) == "C 97·77·63  X 95·81  G 79·94  9M·9P")

        prefs.compactMenuBar = false
        #expect(
            Formatting.formatMenuBarTitle(snap, prefs: prefs)
            == "Claude 5h 97% W 77% F 63% | Codex 5h 95% W 81% | AG 5h 79% W 94% | Last ⇢ worker-a · PC · 18 (9 local, 9 PC)"
        )

        let segments = Formatting.formatFloatingBarSegments(snap)
        #expect(segments.map(\.text) == [
            "Claude 5h 97% W 77% F 63%",
            "Codex 5h 95% W 81%",
            "AG 5h 79% W 94%",
            "Last ⇢ worker-a · PC · 18 (9 local, 9 PC)",
            "● PC",
            "● Mac",
        ])
        #expect(segments.map(\.provider) == ["claude", "codex", "antigravity", nil, nil, nil])
        #expect(segments[0].detail == "5h 97% W 77% F 63%")
        #expect(segments[3].detail == segments[3].text)
        let compactSegs = Formatting.formatMenuBarSegments(snap, prefs: DisplayPreferences())
        #expect(compactSegs.map(\.detail) == ["97·77·63", "95·81", "79·94", "9M·9P"])
        #expect(compactSegs.map(\.provider) == ["claude", "codex", "antigravity", nil])
        let lowSnap: AppSnapshot = {
            var s = AppSnapshot()
            s.claude = ProviderQuota(status: .ok, windows: [
                QuotaWindow(id: "five_hour", label: "5h", shortLabel: "5h", remainingPercent: 12),
                QuotaWindow(id: "seven_day", label: "Weekly", shortLabel: "W", remainingPercent: 25),
                QuotaWindow(id: "fable", label: "Fable", shortLabel: "F", remainingPercent: 80),
            ])
            return s
        }()
        let lowSeg = Formatting.formatFloatingBarSegments(lowSnap)[0]
        #expect(lowSeg.detail == "5h 12% W 25% F 80%")
        #expect(lowSeg.spans.filter { $0.text.hasSuffix("%") }.map(\.tone) == [.danger, .warning, .success])
        #expect(lowSeg.spans.filter { !$0.text.hasSuffix("%") }.allSatisfy { $0.tone == .normal })
        #expect(segments[4].tone == .success)
        #expect(segments[5].tone == .danger)

        // Missing CLIs auto-hide, and idle workers with no backends stay hidden.
        var minimal = AppSnapshot()
        minimal.claude = snap.claude
        minimal.codex = ProviderQuota(status: .missing)
        minimal.antigravity = ProviderQuota(status: .missing)
        #expect(Formatting.formatMenuBarTitle(minimal, prefs: DisplayPreferences()) == "C 97·77·63")
        #expect(Formatting.formatFloatingBarSegments(minimal).map(\.text) == ["Claude 5h 97% W 77% F 63%"])
    }

    @Test("Custom localities and compact labels drive worker counts and the menu bar")
    func customLocalityLabels() {
        let now = Date()
        var snap = AppSnapshot()
        snap.claude = ProviderQuota(status: .missing)
        snap.codex = ProviderQuota(status: .missing)
        snap.antigravity = ProviderQuota(status: .missing)
        snap.workers = WorkerRunSummary(
            last: WorkerRunRecord(runId: "r1", pid: 1, agent: "worker-a", backend: "box2", locality: "pc2", mode: "tools", startedAt: now, isRunning: false),
            counts: LocalityCounts(byLocality: ["pc": 2, "pc2": 3, "local": 0])
        )
        #expect(snap.workers.counts.total == 5)
        #expect(snap.workers.counts.orderedLocalities == ["pc", "pc2"])

        let full = ["pc": "Tower", "pc2": "Laptop"]
        let compact = ["pc": "Tower", "pc2": "Lap"]
        #expect(Formatting.formatMenuBarTitle(snap, prefs: DisplayPreferences(), compactLocalityLabels: compact) == "2T·3L")
        #expect(Formatting.formatMenuBarTitle(snap, prefs: DisplayPreferences()) == "2P·3P")

        var prefs = DisplayPreferences()
        prefs.compactMenuBar = false
        let line = Formatting.formatWorkerStatusLine(snap.workers, localityLabels: full)
        #expect(line.text == "Last ⇢ worker-a · Laptop · 5 (2 Tower, 3 Laptop)")
        #expect(line.tone == .success)
        #expect(Formatting.formatMenuBarTitle(snap, prefs: prefs, localityLabels: full) == line.text)

        snap.workers = WorkerRunSummary(counts: LocalityCounts(local: 4))
        #expect(Formatting.formatMenuBarTitle(snap, prefs: DisplayPreferences()) == "Mac 4")
        #expect(Formatting.formatMenuBarTitle(snap, prefs: DisplayPreferences(), compactLocalityLabels: ["local": "Studio"]) == "Studio 4")
    }

    @Test("AppConfig saves and reloads backends and labels")
    func appConfigSaveRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("ai-status-bar-save-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appendingPathComponent("nested/config.json")
        let config = AppConfig(
            backends: [BackendConfig(id: "box", name: "Box", shortName: "Box", url: "http://10.0.0.5:8080/v1/models", apiKey: "{env:BOX_KEY}")],
            workerLogPath: "~/log.jsonl",
            localityLabels: ["pc": "Box"],
            compactLocalityLabels: ["pc": "B"]
        )
        try config.save(to: url)
        #expect(AppConfig.load(configURL: url, environment: [:]) == config)
        let text = try String(contentsOf: url, encoding: .utf8)
        #expect(text.contains("http://10.0.0.5:8080/v1/models"))
        #expect(!text.contains("opencodeProviderPath"))
        #expect(AppConfig.resolvedConfigURL(environment: ["AI_STATUS_BAR_CONFIG": url.path]) == url)
    }

    // MARK: - OpenCode local sessions

    @Test("Derives provider id and busy state from OpenCode session rows")
    func openCodeSessionState() {
        #expect(OpenCodeSessions.providerID(fromDotPath: "providers.strata.settings") == "strata")
        #expect(OpenCodeSessions.providerID(fromDotPath: "provider.lm-studio.options") == "lm-studio")
        #expect(OpenCodeSessions.providerID(fromDotPath: nil) == nil)

        let now = Date(timeIntervalSince1970: 1_000_000)
        let recent = now.addingTimeInterval(-30)
        #expect(OpenCodeSessions.isBusy(timeBusy: 100, timeIdle: nil, updatedAt: recent, now: now))
        #expect(OpenCodeSessions.isBusy(timeBusy: 200, timeIdle: 100, updatedAt: recent, now: now))
        #expect(!OpenCodeSessions.isBusy(timeBusy: 100, timeIdle: 200, updatedAt: recent, now: now))
        #expect(!OpenCodeSessions.isBusy(timeBusy: nil, timeIdle: nil, updatedAt: recent, now: now))
        #expect(!OpenCodeSessions.isBusy(timeBusy: 100, timeIdle: nil, updatedAt: now.addingTimeInterval(-3600), now: now))
    }

    @Test("Sums message tokens and reads the model context limit")
    func openCodeContextTokens() {
        let msg = #"{"tokens":{"input":602,"output":277,"reasoning":511,"cache":{"read":19846,"write":0}}}"#
        #expect(OpenCodeSessions.contextTokens(fromMessageData: Data(msg.utf8)) == 21236)
        #expect(OpenCodeSessions.contextTokens(fromMessageData: Data(#"{"content":[]}"#.utf8)) == nil)

        let cfg: [String: Any] = ["providers": ["strata": ["models": ["qwen": ["limit": ["context": 131072]]]]]]
        #expect(OpenCodeSessions.contextLimit(providerID: "strata", modelID: "qwen", openCodeConfig: cfg) == 131072)
        #expect(OpenCodeSessions.contextLimit(providerID: "strata", modelID: "other", openCodeConfig: cfg) == nil)
    }

    @Test("Derives the status URL from a models URL")
    func statusURLFromModelsURL() {
        #expect(Probes.statusURL(forModelsURL: "https://pc.example:8444/v1/models") == "https://pc.example:8444/v1/status")
        #expect(Probes.statusURL(forModelsURL: "http://127.0.0.1:8000/v1/models/") == "http://127.0.0.1:8000/v1/status")
        #expect(Probes.statusURL(forModelsURL: "https://pc.example:8444/v1") == nil)
    }

    @Test("Parses Basalt status timings and activity")
    func parsesServerActivity() throws {
        let json = """
        {"service": "basalt", "loading": false, "asleep": true, "concurrency": {"running": 0, "queued": 2},
         "activity": {"requests": 3259, "in_flight": 0, "last_request_at": 1797445937},
         "last_timings": {"predicted_n": 8314, "predicted_per_second": 322.5, "at": 1797445936}}
        """
        let server = try #require(Probes.parseServerActivity(Data(json.utf8)))
        #expect(server.outputTokensPerSecond == 322.5)
        #expect(server.lastRequestAt == Date(timeIntervalSince1970: 1797445936))
        #expect(server.busy == false)
        #expect(server.queued == 2 && server.loading == false && server.asleep == true)
        #expect(Probes.parseServerActivity(Data(#"{"object": "list", "data": []}"#.utf8)) == nil)
        #expect(Probes.parseServerActivity(Data("not json".utf8)) == nil)
    }

    @Test("Formats server activity for the menu and floating strip")
    func formatsServerActivity() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recent = ServerActivity(outputTokensPerSecond: 322.5, lastRequestAt: now.addingTimeInterval(-150), inFlight: 0)
        #expect(Formatting.formatServerActivity(recent, now: now) == " · last 323 tok/s · 2m ago")
        let stale = ServerActivity(outputTokensPerSecond: 322.5, lastRequestAt: now.addingTimeInterval(-7200), inFlight: 0)
        #expect(Formatting.formatServerActivity(stale, now: now) == nil)
        let busy = ServerActivity(outputTokensPerSecond: 300, lastRequestAt: now, inFlight: 1)
        #expect(Formatting.formatServerActivity(busy, now: now) == " · busy · last 300 tok/s")

        var snap = AppSnapshot()
        snap.claude = ProviderQuota(status: .missing)
        snap.codex = ProviderQuota(status: .missing)
        snap.antigravity = ProviderQuota(status: .missing)
        snap.backends = BackendHealth(items: [BackendStatus(id: "basalt", name: "Basalt", shortName: "Basalt", online: true, server: busy)])
        #expect(Formatting.formatFloatingBarSegments(snap).map(\.text).contains("● Basalt busy"))
    }

    @Test("Shows backend speed in the menu bar")
    func formatsBackendMenuBarSegments() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func health(_ online: Bool?, _ server: ServerActivity?) -> BackendHealth {
            BackendHealth(items: [
                BackendStatus(id: "basalt", name: "Basalt (PC)", shortName: "Basalt", online: online, server: server),
                BackendStatus(id: "strata", name: "Strata (PC)", shortName: "Strata", online: false),
            ])
        }
        let busy = ServerActivity(outputTokensPerSecond: 328.6, lastRequestAt: now, inFlight: 1)
        let recent = ServerActivity(outputTokensPerSecond: 328.6, lastRequestAt: now.addingTimeInterval(-300), inFlight: 0)
        let stale = ServerActivity(outputTokensPerSecond: 328.6, lastRequestAt: now.addingTimeInterval(-7200), inFlight: 0)
        let segs = { (h: BackendHealth, c: Bool) in Formatting.backendBarSegments(h, compact: c, now: now).map(\.text) }

        // Strata has no logo and no status endpoint, so it stays out of the bar.
        #expect(segs(health(true, busy), false) == ["Basalt busy · 329 tok/s"])
        #expect(segs(health(true, busy), true) == ["B 329"])
        #expect(segs(health(true, recent), false) == ["Basalt 329 tok/s"])
        #expect(segs(health(true, stale), false) == ["Basalt idle"])
        #expect(segs(health(true, nil), true) == ["B idle"])
        #expect(segs(health(false, nil), false) == ["Basalt offline"])
        #expect(segs(health(nil, nil), false).isEmpty)

        // Each state tints the readout; the logo's center is orange only while working.
        func look(_ server: ServerActivity?, online: Bool = true, compact: Bool = true) -> (String, StatusTone, String?) {
            let seg = Formatting.backendBarSegments(health(online, server), compact: compact, now: now)[0]
            return (seg.detail, seg.spans[0].tone, seg.provider)
        }
        let queued = ServerActivity(outputTokensPerSecond: 328.6, lastRequestAt: now, inFlight: 1, queued: 2)
        let loading = ServerActivity(lastRequestAt: now, inFlight: 1, loading: true)
        let asleep = ServerActivity(outputTokensPerSecond: 328.6, lastRequestAt: now.addingTimeInterval(-7200), inFlight: 0, asleep: true)
        #expect(look(busy) == ("329", .success, "basalt"))
        #expect(look(queued) == ("329", .pending, "basalt"))
        #expect(look(queued, compact: false) == ("queued · 329 tok/s", .pending, "basalt"))
        #expect(look(loading) == ("load", .info, "basalt"))
        #expect(look(recent) == ("329", .normal, "basalt-idle"))
        #expect(look(stale) == ("idle", .muted, "basalt-idle"))
        #expect(look(asleep, compact: false) == ("asleep", .muted, "basalt-idle"))
        #expect(look(nil, online: false) == ("off", .danger, "basalt-idle"))
        // Ids made in Settings are slugs of the name.
        let slugged = BackendHealth(items: [BackendStatus(id: "basalt-pc", name: "Basalt (PC)", shortName: "Basalt", online: true, server: recent)])
        #expect(Formatting.backendBarSegments(slugged, compact: false, now: now).first?.provider == "basalt-idle")

        var snap = AppSnapshot()
        snap.claude = ProviderQuota(status: .missing)
        snap.codex = ProviderQuota(status: .missing)
        snap.antigravity = ProviderQuota(status: .missing)
        snap.backends = health(true, recent)
        var prefs = DisplayPreferences(showWorkers: false)
        #expect(Formatting.formatMenuBarSegments(snap, prefs: prefs).last?.provider == "basalt-idle")
        prefs.showBackends = false
        #expect(Formatting.formatMenuBarTitle(snap, prefs: prefs) == "AI")

        // Preferences saved before this setting existed still decode, with backends shown.
        let old = #"{"compactMenuBar":true,"showClaude":true,"showCodex":true,"showAntigravity":true,"showWorkers":true,"showFloatingBar":false}"#
        let decoded = try JSONDecoder().decode(DisplayPreferences.self, from: Data(old.utf8))
        #expect(decoded.showBackends)
    }

    @Test("Shows a busy local session in the menu bar and floating pill")
    func formatsBusyLocalSession() {
        var snap = AppSnapshot()
        snap.claude = ProviderQuota(status: .missing)
        snap.codex = ProviderQuota(status: .missing)
        snap.antigravity = ProviderQuota(status: .missing)
        snap.backends = BackendHealth(items: [BackendStatus(id: "strata", name: "Strata", shortName: "PC", online: true)])
        let session = LocalModelSession(
            sessionId: "s1", backendId: "strata", title: "Disk cleanup", modelID: "qwen",
            busy: true, contextTokens: 21236, contextLimit: 131072, outputTokensPerSecond: 215.6, updatedAt: Date()
        )
        #expect(Formatting.formatContext(session) == "ctx 21.2k/131k (16%)")
        #expect(Formatting.formatMenuBarTitle(snap, prefs: DisplayPreferences()) == "AI")

        snap.localSessions = [session]
        #expect(Formatting.formatMenuBarTitle(snap, prefs: DisplayPreferences()) == "⇢ PC 16% 216t/s")
        var full = DisplayPreferences()
        full.compactMenuBar = false
        #expect(Formatting.formatMenuBarTitle(snap, prefs: full) == "PC generating · ctx 21.2k/131k (16%) · 216 tok/s")
        #expect(Formatting.formatFloatingBarSegments(snap).map(\.text) == ["● PC busy 16%"])
    }

    @Test("Computes decode speed and absolute reset times")
    func decodeSpeedAndResetMoment() {
        let msg = #"{"time":{"created":0,"firstToken":1000,"streamed":5000,"completed":9000},"tokens":{"output":300,"reasoning":500}}"#
        let sample = OpenCodeSessions.decodeSample(fromMessageData: Data(msg.utf8))
        #expect(sample?.tokens == 800)
        #expect(sample?.seconds == 4)
        #expect(OpenCodeSessions.tokensPerSecond([(800, 4), (200, 1)]) == 200)
        #expect(OpenCodeSessions.tokensPerSecond([]) == nil)
        #expect(OpenCodeSessions.decodeSample(fromMessageData: Data(#"{"time":{"firstToken":1,"streamed":2},"tokens":{"output":5}}"#.utf8)) == nil)

        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "America/New_York")!
        let locale = Locale(identifier: "en_US")
        let now = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 22, minute: 0))!
        let later = cal.date(from: DateComponents(year: 2026, month: 12, day: 7, hour: 23, minute: 30))!
        let tomorrow = cal.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: 3, minute: 19))!
        let friday = cal.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 14, minute: 0))!
        #expect(Formatting.formatResetMoment(later, now: now, calendar: cal, locale: locale)?.replacingOccurrences(of: "\u{202F}", with: " ") == "11:30 PM")
        #expect(Formatting.formatResetMoment(tomorrow, now: now, calendar: cal, locale: locale)?.replacingOccurrences(of: "\u{202F}", with: " ") == "tomorrow 3:19 AM")
        #expect(Formatting.formatResetMoment(friday, now: now, calendar: cal, locale: locale)?.replacingOccurrences(of: "\u{202F}", with: " ") == "Fri, Dec 11 at 2:00 PM")
        #expect(Formatting.formatResetMoment(now.addingTimeInterval(-5), now: now, calendar: cal, locale: locale) == nil)
    }

    // MARK: - Updates

    @Test("Compares dotted versions")
    func compareVersions() throws {
        let v012 = try #require(AppVersion("0.1.2"))
        #expect(try #require(AppVersion("v0.1.10")) > v012)
        #expect(try #require(AppVersion("0.2")) > v012)
        #expect(try #require(AppVersion("0.1.2.0")) == v012)
        #expect(try #require(AppVersion("0.1.2-beta.1")) == v012)
        #expect(AppVersion("abc") == nil)
        #expect(AppVersion("1..2") == nil)
    }

    @Test("Parses GitHub latest release and picks DMG asset")
    func parseLatestRelease() throws {
        let json = """
        {"tag_name":"v0.1.3","html_url":"https://github.com/squeaksquad/ai-status-bar/releases/tag/v0.1.3",
         "draft":false,"prerelease":false,"body":"notes",
         "assets":[{"name":"checksums.txt","browser_download_url":"https://example.com/c.txt"},
                   {"name":"AIStatusBar-0.1.3.dmg","browser_download_url":"https://github.com/x/AIStatusBar-0.1.3.dmg"}]}
        """.data(using: .utf8)!
        let release = try #require(Updates.parseLatestRelease(json))
        #expect(release.version.description == "0.1.3")
        #expect(release.dmgURL?.lastPathComponent == "AIStatusBar-0.1.3.dmg")
        #expect(Updates.newerRelease(release, than: AppVersion("0.1.2")) != nil)
        #expect(Updates.newerRelease(release, than: AppVersion("0.1.3")) == nil)
        #expect(Updates.newerRelease(release, than: nil) == nil)

        let pre = """
        {"tag_name":"v0.2.0","html_url":"https://github.com/x","prerelease":true,"assets":[]}
        """.data(using: .utf8)!
        #expect(Updates.parseLatestRelease(pre) == nil)
    }

    @Test("Parses codesign TeamIdentifier")
    func parseTeamIdentifier() {
        #expect(Updates.parseTeamIdentifier(codesignOutput: "Identifier=x\nTeamIdentifier=H674XZA5GP\n") == "H674XZA5GP")
        #expect(Updates.parseTeamIdentifier(codesignOutput: "Signature=adhoc\nTeamIdentifier=not set\n") == nil)
        #expect(Updates.parseTeamIdentifier(codesignOutput: "") == nil)
    }
}
