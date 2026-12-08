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

    /// Absolute reset time: `3:19 AM`, `tomorrow 3:19 AM`, or `Fri Dec 11, 2:00 PM`.
    public static func formatResetMoment(
        _ date: Date?,
        now: Date = Date(),
        calendar: Calendar = .current,
        locale: Locale = .current
    ) -> String? {
        guard let date, date > now else { return nil }
        let fmt = DateFormatter()
        fmt.calendar = calendar
        fmt.timeZone = calendar.timeZone
        fmt.locale = locale
        if calendar.isDate(date, inSameDayAs: now) {
            fmt.setLocalizedDateFormatFromTemplate("jmm")
            return fmt.string(from: date)
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            fmt.setLocalizedDateFormatFromTemplate("jmm")
            return "tomorrow \(fmt.string(from: date))"
        }
        fmt.setLocalizedDateFormatFromTemplate("EEEMMMdjmm")
        return fmt.string(from: date)
    }

    /// `resets in 4h 23m (3:19 AM)`, or an empty string when there is no future reset.
    public static func formatResetSuffix(_ date: Date?, now: Date = Date()) -> String {
        guard let relative = formatRelativeReset(date, now: now) else { return "" }
        let moment = formatResetMoment(date, now: now).map { " (\($0))" } ?? ""
        return " · resets in \(relative)\(moment)"
    }

    public static func formatTokensPerSecond(_ tps: Double?) -> String? {
        guard let tps, tps > 0 else { return nil }
        return "\(Int(tps.rounded())) tok/s"
    }

    public static func formatLocalityLabel(_ locality: String, labels: [String: String]? = nil) -> String {
        if let custom = labels?[locality], !custom.isEmpty {
            return custom
        }
        switch locality {
        case "pc": return "PC"
        case "local": return "local"
        case "cloud": return "cloud"
        case "": return "other"
        default: return locality
        }
    }

    /// Label for the compact menu bar; built-in defaults are `Mac` for local and `PC` for pc.
    public static func formatCompactLocalityLabel(_ locality: String, labels: [String: String]? = nil) -> String {
        if let custom = labels?[locality], !custom.isEmpty {
            return custom
        }
        switch locality {
        case "local": return "Mac"
        case "": return "W"
        default: return formatLocalityLabel(locality)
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
        let parts = counts.orderedLocalities.map {
            "\(counts.byLocality[$0] ?? 0) \(formatLocalityLabel($0, labels: localityLabels))"
        }
        let breakdown = parts.isEmpty ? "" : " (\(parts.joined(separator: ", ")))"
        return " · \(counts.total)\(breakdown)"
    }

    public static func formatTokenCount(_ n: Int) -> String {
        if n >= 1000 {
            let k = Double(n) / 1000
            return k >= 100 ? "\(Int(k.rounded()))k" : String(format: "%.1fk", k)
        }
        return "\(n)"
    }

    public static func toneForContext(_ percent: Double?) -> StatusTone {
        guard let percent else { return .normal }
        if percent >= 90 { return .danger }
        if percent >= 75 { return .warning }
        return .normal
    }

    /// `ctx 20.4k/131k (16%)`, or nil when no completed reply has reported tokens yet.
    public static func formatContext(_ session: LocalModelSession) -> String? {
        guard let used = session.contextTokens else { return nil }
        guard let limit = session.contextLimit, let pct = session.contextPercent else {
            return "ctx \(formatTokenCount(used))"
        }
        return "ctx \(formatTokenCount(used))/\(formatTokenCount(limit)) (\(Int(pct.rounded()))%)"
    }

    public static func formatSessionLine(_ session: LocalModelSession, now: Date = Date()) -> String {
        let state: String
        if session.busy {
            state = "● generating"
        } else {
            let ago = formatRelativeReset(now.addingTimeInterval(now.timeIntervalSince(session.updatedAt)), now: now)
            state = "○ idle" + (ago.map { " \($0) ago" } ?? "")
        }
        var title = session.title.isEmpty ? "Untitled session" : session.title
        if title.count > 40 { title = String(title.prefix(39)) + "…" }
        let ctx = formatContext(session).map { " · \($0)" } ?? ""
        let speed = formatTokensPerSecond(session.outputTokensPerSecond).map { " · \($0)" } ?? ""
        return "\(state) · \(title)\(ctx)\(speed)"
    }

    public static func backendShortName(_ backendId: String, in snapshot: AppSnapshot) -> String {
        snapshot.backends.items.first(where: { $0.id == backendId })?.shortName ?? backendId
    }

    /// Summary of the busiest local-model session, for the menu bar and floating pill.
    public static func activeLocalSession(_ snapshot: AppSnapshot) -> (compact: String, full: String, tone: StatusTone)? {
        let busy = snapshot.localSessions.filter(\.busy)
        guard let first = busy.first else { return nil }
        let name = backendShortName(first.backendId, in: snapshot)
        let extra = busy.count > 1 ? " +\(busy.count - 1)" : ""
        let pct = first.contextPercent.map { " \(Int($0.rounded()))%" } ?? ""
        let ctx = formatContext(first).map { " · \($0)" } ?? ""
        let speed = formatTokensPerSecond(first.outputTokensPerSecond)
        let compactSpeed = first.outputTokensPerSecond.map { " \(Int($0.rounded()))t/s" } ?? ""
        let ctxTone = toneForContext(first.contextPercent)
        return (
            "⇢ \(name)\(extra)\(pct)\(compactSpeed)",
            "\(name) generating\(extra)\(ctx)\(speed.map { " · \($0)" } ?? "")",
            ctxTone == .normal ? .success : ctxTone
        )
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
            } else if !last.locality.isEmpty {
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
        localityLabels: [String: String]? = nil,
        compactLocalityLabels: [String: String]? = nil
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
                let active = activeLocalSession(snapshot)
                if let first = snapshot.workers.running.first {
                    let place = formatCompactLocalityLabel(first.locality, labels: compactLocalityLabels)
                    let extra = snapshot.workers.running.count > 1 ? "+\(snapshot.workers.running.count - 1)" : ""
                    parts.append("⇢ \(place)\(extra)")
                } else if let active {
                    parts.append(active.compact)
                } else if snapshot.workers.counts.total > 0 {
                    let c = snapshot.workers.counts
                    let localities = c.orderedLocalities
                    if localities.count == 1, let only = localities.first {
                        parts.append("\(formatCompactLocalityLabel(only, labels: compactLocalityLabels)) \(c.total)")
                    } else {
                        // `9P·9M`: count plus the label's first letter per locality.
                        parts.append(localities.map { loc in
                            let initial = formatCompactLocalityLabel(loc, labels: compactLocalityLabels).prefix(1).uppercased()
                            return "\(c.byLocality[loc] ?? 0)\(initial)"
                        }.joined(separator: "·"))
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
            let workers = snapshot.workers
            let workerLineIsIdle = workers.running.isEmpty && workers.last == nil
            if let active = activeLocalSession(snapshot) {
                if !workerLineIsIdle {
                    parts.append(formatWorkerStatusLine(workers, localityLabels: localityLabels).text)
                }
                parts.append(active.full)
            } else {
                parts.append(formatWorkerStatusLine(workers, localityLabels: localityLabels).text)
            }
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

        let workerLineIsIdle = snapshot.workers.running.isEmpty && snapshot.workers.last == nil
        if shouldShowWorkers(snapshot) && !(workerLineIsIdle && activeLocalSession(snapshot) != nil) {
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
            let busy = snapshot.localSessions.filter { $0.busy && $0.backendId == item.id }
            if let first = busy.first, item.online != false {
                let pct = first.contextPercent.map { " \(Int($0.rounded()))%" } ?? ""
                let ctxTone = toneForContext(first.contextPercent)
                segments.append(BarSegment(text: "● \(item.shortName) busy\(pct)", tone: ctxTone == .normal ? tone : ctxTone))
            } else {
                segments.append(BarSegment(text: "● \(item.shortName)", tone: tone))
            }
        }

        if segments.isEmpty {
            return [BarSegment(text: "No supported CLIs found", tone: .normal)]
        }
        return segments
    }
}
