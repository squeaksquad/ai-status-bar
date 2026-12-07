import Foundation

public struct BarSegment: Sendable, Equatable {
    public let text: String
    public let tone: StatusTone

    public init(text: String, tone: StatusTone) {
        self.text = text
        self.tone = tone
    }
}

public enum Formatting {
    public static func toneForRemaining(_ pct: Double) -> StatusTone {
        if pct < 15 { return .danger }
        if pct < 30 { return .warning }
        return .normal
    }

    public static func worstTone(_ tones: [StatusTone]) -> StatusTone {
        if tones.contains(.danger) { return .danger }
        if tones.contains(.warning) { return .warning }
        if tones.contains(.normal) { return .normal }
        return tones.isEmpty ? .normal : .success
    }

    public static func primaryWindows(for provider: String, quota: ProviderQuota) -> [QuotaWindow] {
        if provider == "antigravity" {
            let gemini = quota.windows.filter { ($0.group ?? "").lowercased().contains("gemini") }
            return gemini.isEmpty ? quota.windows : gemini
        }
        return quota.windows
    }

    public static func formatRelativeReset(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let diff = date.timeIntervalSince(now)
        guard diff > 0 else { return nil }
        let totalMinutes = Int(diff / 60)
        if totalMinutes < 1 { return "<1m" }
        let days = totalMinutes / (24 * 60)
        let hours = (totalMinutes % (24 * 60)) / 60
        let mins = totalMinutes % 60
        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return mins > 0 ? "\(hours)h \(mins)m" : "\(hours)h"
        }
        return "\(mins)m"
    }

    public static func formatLocalityLabel(_ locality: String, labels: [String: String]? = nil) -> String {
        if let custom = labels?[locality], !custom.isEmpty {
            return custom
        }
        switch locality {
        case "pc": return "PC"
        case "local": return "local"
        case "cloud": return "cloud"
        default: return locality
        }
    }

    private static func compactQuotaString(prefix: String, provider: String, quota: ProviderQuota) -> String? {
        guard quota.status != .missing else { return nil }
        let windows = primaryWindows(for: provider, quota: quota)
        switch quota.status {
        case .ok where !windows.isEmpty:
            let nums = windows.map { String(Int($0.remainingPercent.rounded())) }.joined(separator: "·")
            return "\(prefix) \(nums)"
        case .needsUpdate:
            return "\(prefix) upd"
        default:
            return "\(prefix) —"
        }
    }

    private static func fullQuotaString(name: String, provider: String, quota: ProviderQuota) -> String? {
        guard quota.status != .missing else { return nil }
        let windows = primaryWindows(for: provider, quota: quota)
        switch quota.status {
        case .ok where !windows.isEmpty:
            let parts = windows.map { "\($0.shortLabel) \(Int($0.remainingPercent.rounded()))%" }.joined(separator: " ")
            return "\(name) \(parts)"
        case .noPlan:
            return "\(name) no plan"
        case .needsUpdate:
            return "\(name) update agy"
        default:
            return "\(name) —"
        }
    }

    private static func workerCountsBreakdown(_ counts: LocalityCounts, localityLabels: [String: String]? = nil) -> String {
        guard counts.total > 0 else { return "" }
        var parts: [String] = []
        if counts.local > 0 { parts.append("\(counts.local) \(formatLocalityLabel("local", labels: localityLabels))") }
        if counts.pc > 0 { parts.append("\(counts.pc) \(formatLocalityLabel("pc", labels: localityLabels))") }
        if counts.cloud > 0 { parts.append("\(counts.cloud) \(formatLocalityLabel("cloud", labels: localityLabels))") }
        if counts.unknown > 0 { parts.append("\(counts.unknown) other") }
        let breakdown = parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))"
        return " · \(counts.total)\(breakdown)"
    }

    public static func shouldShowWorkers(_ snapshot: AppSnapshot) -> Bool {
        !snapshot.backends.items.isEmpty || snapshot.workers.counts.total > 0 || !snapshot.workers.running.isEmpty
    }

    public static func formatWorkerStatusLine(
        _ workers: WorkerRunSummary,
        localityLabels: [String: String]? = nil
    ) -> (text: String, tone: StatusTone) {
        let totalSuffix = workerCountsBreakdown(workers.counts, localityLabels: localityLabels)
        if let first = workers.running.first {
            let place = formatLocalityLabel(first.locality, labels: localityLabels)
            let extra = workers.running.count > 1 ? " +\(workers.running.count - 1)" : ""
            let tone: StatusTone = first.locality == "cloud" ? .warning : .success
            return ("⇢ \(first.agent) · \(place) · running\(extra)\(totalSuffix)", tone)
        }
        if let last = workers.last {
            let place = formatLocalityLabel(last.locality, labels: localityLabels)
            let tone: StatusTone
            if last.outcome == "failed" || last.outcome == "empty" {
                tone = .danger
            } else if last.locality == "cloud" {
                tone = .warning
            } else if last.locality == "local" || last.locality == "pc" {
                tone = .success
            } else {
                tone = .normal
            }
            return ("Last ⇢ \(last.agent) · \(place)\(totalSuffix)", tone)
        }
        return ("Workers · idle", .normal)
    }

    public static func formatMenuBarTitle(
        _ snapshot: AppSnapshot,
        prefs: DisplayPreferences,
        localityLabels: [String: String]? = nil
    ) -> String {
        var parts: [String] = []
        if prefs.compactMenuBar {
            if prefs.showClaude, let s = compactQuotaString(prefix: "C", provider: "claude", quota: snapshot.claude) {
                parts.append(s)
            }
            if prefs.showCodex, let s = compactQuotaString(prefix: "X", provider: "codex", quota: snapshot.codex) {
                parts.append(s)
            }
            if prefs.showAntigravity, let s = compactQuotaString(prefix: "G", provider: "antigravity", quota: snapshot.antigravity) {
                parts.append(s)
            }
            if prefs.showWorkers && shouldShowWorkers(snapshot) {
                if let first = snapshot.workers.running.first {
                    let place = first.locality == "pc" ? "PC" : (first.locality == "local" ? "Mac" : first.locality)
                    let extra = snapshot.workers.running.count > 1 ? "+\(snapshot.workers.running.count - 1)" : ""
                    parts.append("⇢ \(place)\(extra)")
                } else if snapshot.workers.counts.total > 0 {
                    let c = snapshot.workers.counts
                    if c.local > 0 && c.pc > 0 {
                        parts.append("\(c.pc)P·\(c.local)L")
                    } else if c.pc > 0 {
                        parts.append("PC \(c.pc)")
                    } else if c.local > 0 {
                        parts.append("Mac \(c.local)")
                    } else {
                        parts.append("W \(c.total)")
                    }
                }
            }
            return parts.isEmpty ? "AI" : parts.joined(separator: "  ")
        }

        if prefs.showClaude, let s = fullQuotaString(name: "Claude", provider: "claude", quota: snapshot.claude) {
            parts.append(s)
        }
        if prefs.showCodex, let s = fullQuotaString(name: "Codex", provider: "codex", quota: snapshot.codex) {
            parts.append(s)
        }
        if prefs.showAntigravity, let s = fullQuotaString(name: "AG", provider: "antigravity", quota: snapshot.antigravity) {
            parts.append(s)
        }
        if prefs.showWorkers && shouldShowWorkers(snapshot) {
            parts.append(formatWorkerStatusLine(snapshot.workers, localityLabels: localityLabels).text)
        }
        return parts.isEmpty ? "AI Status" : parts.joined(separator: " | ")
    }

    public static func formatFloatingBarSegments(
        _ snapshot: AppSnapshot,
        localityLabels: [String: String]? = nil
    ) -> [BarSegment] {
        func providerSegment(name: String, provider: String, quota: ProviderQuota) -> BarSegment? {
            guard let text = fullQuotaString(name: name, provider: provider, quota: quota) else {
                return nil
            }
            let windows = primaryWindows(for: provider, quota: quota)
            let tone = quota.status == .ok && !windows.isEmpty
                ? worstTone(windows.map { toneForRemaining($0.remainingPercent) })
                : (quota.status == .needsUpdate ? .warning : .normal)
            return BarSegment(text: text, tone: tone)
        }

        var segments: [BarSegment] = []
        if let claudeSeg = providerSegment(name: "Claude", provider: "claude", quota: snapshot.claude) {
            segments.append(claudeSeg)
        }
        if let codexSeg = providerSegment(name: "Codex", provider: "codex", quota: snapshot.codex) {
            segments.append(codexSeg)
        }
        if let agSeg = providerSegment(name: "AG", provider: "antigravity", quota: snapshot.antigravity) {
            segments.append(agSeg)
        }

        if shouldShowWorkers(snapshot) {
            let workers = formatWorkerStatusLine(snapshot.workers, localityLabels: localityLabels)
            segments.append(BarSegment(text: workers.text, tone: workers.tone))
        }

        for item in snapshot.backends.items {
            let tone: StatusTone
            if !item.configured {
                tone = .normal
            } else if item.online == true {
                tone = .success
            } else if item.online == false {
                tone = .danger
            } else {
                tone = .normal
            }
            segments.append(BarSegment(text: "● \(item.shortName)", tone: tone))
        }

        if segments.isEmpty {
            return [BarSegment(text: "No supported CLIs found", tone: .normal)]
        }
        return segments
    }
}
