import Darwin
import Foundation

public enum WorkerLog {
    public static var defaultLogURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/state/ai-status-bar/worker-runs.jsonl")
    }

    public static var defaultStateDirectoryURL: URL {
        defaultLogURL.deletingLastPathComponent()
    }

    public static func defaultStartOfToday(now: Date = Date(), calendar: Calendar = .current) -> Date {
        calendar.startOfDay(for: now)
    }

    public static func defaultIsPidAlive(_ pid: Int32) -> Bool {
        guard pid > 0 else { return false }
        if Darwin.kill(pid, 0) == 0 {
            return true
        }
        return errno == EPERM
    }

    public static func parseEvents(from contents: String) -> [WorkerRunEvent] {
        let decoder = JSONDecoder()
        var events: [WorkerRunEvent] = []
        for rawLine in contents.split(whereSeparator: \.isNewline) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, let data = trimmed.data(using: .utf8) else { continue }
            if let event = try? decoder.decode(WorkerRunEvent.self, from: data) {
                events.append(event)
            }
        }
        return events
    }

    public static func readSummary(
        from logURL: URL = defaultLogURL,
        cutoffDate: Date? = nil,
        now: Date = Date(),
        isPidAlive: (Int32) -> Bool = defaultIsPidAlive
    ) -> WorkerRunSummary {
        let effectiveCutoff = cutoffDate ?? defaultStartOfToday(now: now)
        guard let contents = try? String(contentsOf: logURL, encoding: .utf8) else {
            return .empty
        }
        let events = parseEvents(from: contents)
        return summarize(events, cutoffDate: effectiveCutoff, now: now, isPidAlive: isPidAlive)
    }

    public static func summarize(
        _ events: [WorkerRunEvent],
        cutoffDate: Date,
        now: Date = Date(),
        isPidAlive: (Int32) -> Bool = defaultIsPidAlive
    ) -> WorkerRunSummary {
        var starts: [String: WorkerRunEvent] = [:]
        var ends: [String: WorkerRunEvent] = [:]
        var order: [String] = []

        for event in events {
            if starts[event.run_id] == nil && ends[event.run_id] == nil {
                order.append(event.run_id)
            }
            if event.event == "start" {
                starts[event.run_id] = event
            } else if event.event == "end" {
                ends[event.run_id] = event
            }
        }

        var records: [WorkerRunRecord] = []
        for runId in order {
            let start = starts[runId]
            let end = ends[runId]
            guard let anchor = start ?? end else { continue }

            let startTs: Double
            if let start {
                startTs = start.ts
            } else if let end {
                startTs = end.ts - (end.duration_s ?? 0)
            } else {
                continue
            }

            let startedAt = Date(timeIntervalSince1970: startTs)
            guard startedAt >= cutoffDate else { continue }

            let agent = (end?.agent ?? start?.agent) ?? anchor.agent
            let backend = (end?.backend ?? start?.backend) ?? anchor.backend
            let locality = (end?.locality ?? start?.locality) ?? anchor.locality
            let mode = (end?.mode ?? start?.mode) ?? "tools"

            if let end {
                let endedAt = Date(timeIntervalSince1970: end.ts)
                let duration = end.duration_s ?? max(0, endedAt.timeIntervalSince(startedAt))
                records.append(
                    WorkerRunRecord(
                        runId: runId,
                        pid: end.pid,
                        agent: agent,
                        backend: backend,
                        locality: locality,
                        mode: mode,
                        startedAt: startedAt,
                        endedAt: endedAt,
                        durationSeconds: duration,
                        exitCode: end.exit_code,
                        outcome: end.outcome ?? (end.exit_code == 0 ? "succeeded" : "failed"),
                        isRunning: false
                    )
                )
            } else {
                let age = now.timeIntervalSince(startedAt)
                let alive = age >= -5 && age < 7200 && isPidAlive(anchor.pid)
                records.append(
                    WorkerRunRecord(
                        runId: runId,
                        pid: anchor.pid,
                        agent: agent,
                        backend: backend,
                        locality: locality,
                        mode: mode,
                        startedAt: startedAt,
                        endedAt: nil,
                        durationSeconds: nil,
                        exitCode: nil,
                        outcome: alive ? "running" : "interrupted",
                        isRunning: alive
                    )
                )
            }
        }

        let sorted = records.sorted { lhs, rhs in
            if lhs.startedAt != rhs.startedAt {
                return lhs.startedAt > rhs.startedAt
            }
            return lhs.runId > rhs.runId
        }

        var localCount = 0
        var pcCount = 0
        var cloudCount = 0
        var unknownCount = 0
        for rec in sorted {
            switch rec.locality {
            case "local": localCount += 1
            case "pc": pcCount += 1
            case "cloud": cloudCount += 1
            default: unknownCount += 1
            }
        }

        return WorkerRunSummary(
            running: sorted.filter(\.isRunning),
            last: sorted.first,
            recent: Array(sorted.prefix(8)),
            counts: LocalityCounts(local: localCount, pc: pcCount, cloud: cloudCount, unknown: unknownCount)
        )
    }
}
