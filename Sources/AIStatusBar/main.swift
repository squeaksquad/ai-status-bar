import AppKit
import AIStatusBarCore
import Foundation

if CommandLine.arguments.contains("--probe-once") {
    let semaphore = DispatchSemaphore(value: 0)
    Task {
        let config = AppConfig.load()
        async let claude = Probes.probeClaudeQuota()
        async let codex = Probes.probeCodexQuota()
        async let agy = Probes.probeAntigravityQuota()
        async let backends = Probes.probeBackends(configs: config.backends)
        let workers = WorkerLog.readSummary(from: config.resolvedWorkerLogURL())

        let snapshot = AppSnapshot(
            claude: await claude,
            codex: await codex,
            antigravity: await agy,
            backends: await backends,
            workers: workers,
            localSessions: OpenCodeSessions.read(backends: config.backends)
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(snapshot),
           let output = String(data: data, encoding: .utf8) {
            print(output)
        }
        semaphore.signal()
    }
    semaphore.wait()
    exit(0)
}

MainActor.assumeIsolated {
    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    let delegate = AppDelegate()
    app.delegate = delegate
    app.run()
}
