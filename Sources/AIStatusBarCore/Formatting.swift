import Foundation

/// A run of bar text with its own tone, so each usage number can be colored by what is left.
public struct BarSpan: Sendable, Equatable {
    public let text: String
    public let tone: StatusTone

    public init(_ text: String, tone: StatusTone = .normal) {
        self.text = text
        self.tone = tone
    }
}

public struct BarSegment: Sendable, Equatable {
    public let text: String
    public let tone: StatusTone
    /// Provider id ("claude", "codex", "antigravity") when the segment is a quota readout.
    public let provider: String?
    /// The readout without its provider name prefix, split into toned spans.
    public let spans: [BarSpan]

    /// The readout without its provider name prefix, for UIs that show a logo instead.
    public var detail: String { spans.map(\.text).joined() }

    public init(text: String, tone: StatusTone, provider: String? = nil, spans: [BarSpan]? = nil) {
        self.text = text
        self.tone = tone
        self.provider = provider
        self.spans = spans ?? [BarSpan(text)]
    }

    static func quota(name: String, provider: String, spans: [BarSpan], tone: StatusTone = .normal) -> BarSegment {
        let detail = spans.map(\.text).joined()
        return BarSegment(text: "\(name) \(detail)", tone: tone, provider: provider, spans: spans)
    }
}

public enum Formatting {
    public static func toneForRemaining(_ pct: Double) -> StatusTone {
        if pct < 15 { return .danger }
        if pct < 30 { return .warning }
        if pct < 50 { return .caution }
        return .success
    }

    public static func worstTone(_ tones: [StatusTone]) -> StatusTone {
        if tones.contains(.danger) { return .danger }
        if tones.contains(.warning) { return .warning }
        if tones.contains(.caution) { return .caution }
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

    /// " · 322 tok/s · 2m ago" from a server's own status, when its last request is recent enough to matter.
    public static func formatServerActivity(_ server: ServerActivity?, now: Date = Date(), maxAge: TimeInterval = 3600) -> String? {
        guard let server else { return nil }
        if server.busy {
            let speed = formatTokensPerSecond(server.outputTokensPerSecond).map { " · last \($0)" } ?? ""
            return " · busy" + speed
        }
        guard let tps = formatTokensPerSecond(server.outputTokensPerSecond) else { return nil }
        guard let at = server.lastRequestAt else { return " · last \(tps)" }
        let age = now.timeIntervalSince(at)
        guard age <= maxAge else { return nil }
        let ago = age < 60 ? "just now" : (formatRelativeReset(now.addingTimeInterval(age), now: now).map { "\($0) ago" } ?? "")
        return " · last \(tps) · \(ago)"
    }

    /// Logo id for a backend drawn with a logo in the menu bar (these stay in the bar while offline).
    /// Matched on id or name, since ids made in Settings are slugs such as `basalt-pc`.
    public static func backendBarLogo(_ item: BackendStatus) -> String? {
        let keys = [item.id, item.shortName, item.name].map { $0.lowercased() }
        return keys.contains { $0.contains("basalt") } ? "basalt" : nil
    }

    /// Menu bar readouts for backends that report server speed (or have a logo). The text is tinted
    /// by state: green generating, pending while queued, info while loading, normal after recent use,
    /// muted when idle or asleep, danger when offline. Older-than-an-hour speeds show as idle.
    /// A working backend gets the `basalt` logo; otherwise `basalt-idle` (gray center).
    public static func backendBarSegments(
        _ backends: BackendHealth,
        compact: Bool,
        now: Date = Date(),
        maxAge: TimeInterval = 3600
    ) -> [BarSegment] {
        backends.items.compactMap { item in
            let logo = backendBarLogo(item)
            guard item.configured, item.server != nil || logo != nil else { return nil }
            let name = compact ? String(item.shortName.prefix(1)) : item.shortName
            func segment(_ detail: String, _ tone: StatusTone, working: Bool) -> BarSegment {
                BarSegment(text: "\(name) \(detail)", tone: .normal,
                           provider: logo.map { working ? $0 : "\($0)-idle" }, spans: [BarSpan(detail, tone: tone)])
            }
            guard item.online == true else {
                guard item.online == false else { return nil }
                return segment(compact ? "off" : "offline", .danger, working: false)
            }
            let server = item.server
            var speed: String?
            if let tps = server?.outputTokensPerSecond, tps > 0 {
                let fresh = server?.busy == true || server?.lastRequestAt.map { now.timeIntervalSince($0) <= maxAge } ?? true
                if fresh { speed = compact ? "\(Int(tps.rounded()))" : "\(Int(tps.rounded())) tok/s" }
            }
            if server?.loading == true {
                return segment(compact ? "load" : "loading", .info, working: true)
            }
            if (server?.queued ?? 0) > 0 {
                return segment(compact ? (speed ?? "wait") : "queued" + (speed.map { " · \($0)" } ?? ""), .pending, working: true)
            }
            if server?.busy == true {
                return segment(compact ? (speed ?? "busy") : "busy" + (speed.map { " · \($0)" } ?? ""), .success, working: true)
            }
            if let speed { return segment(speed, .normal, working: false) }
            return segment(server?.asleep == true && !compact ? "asleep" : "idle", .muted, working: false)
        }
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

    private static func compactQuotaDetail(provider: String, quota: ProviderQuota) -> [BarSpan]? {
        guard quota.status != .missing else { return nil }
        let windows = primaryWindows(for: provider, quota: quota)
        switch quota.status {
        case .ok where !windows.isEmpty:
            var spans: [BarSpan] = []
            for (i, w) in windows.enumerated() {
                if i > 0 { spans.append(BarSpan("·")) }
                spans.append(BarSpan(String(Int(w.remainingPercent.rounded())), tone: toneForRemaining(w.remainingPercent)))
            }
            return spans
        case .needsUpdate:
            return [BarSpan("upd", tone: .warning)]
        default:
            return [BarSpan("—")]
        }
    }

    private static func fullQuotaDetail(provider: String, quota: ProviderQuota) -> [BarSpan]? {
        guard quota.status != .missing else { return nil }
        let windows = primaryWindows(for: provider, quota: quota)
        switch quota.status {
        case .ok where !windows.isEmpty:
            var spans: [BarSpan] = []
            for (i, w) in windows.enumerated() {
                spans.append(BarSpan((i > 0 ? " " : "") + w.shortLabel + " "))
                spans.append(BarSpan("\(Int(w.remainingPercent.rounded()))%", tone: toneForRemaining(w.remainingPercent)))
            }
            return spans
        case .noPlan:
            return [BarSpan("no plan")]
        case .needsUpdate:
            return [BarSpan("update agy", tone: .warning)]
        default:
            return [BarSpan("—")]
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
        let segments = formatMenuBarSegments(
            snapshot,
            prefs: prefs,
            localityLabels: localityLabels,
            compactLocalityLabels: compactLocalityLabels
        )
        return segments.map(\.text).joined(separator: menuBarSeparator(prefs))
    }

    public static func menuBarSeparator(_ prefs: DisplayPreferences) -> String {
        prefs.compactMenuBar ? "  " : " | "
    }

    public static func formatMenuBarSegments(
        _ snapshot: AppSnapshot,
        prefs: DisplayPreferences,
        localityLabels: [String: String]? = nil,
        compactLocalityLabels: [String: String]? = nil
    ) -> [BarSegment] {
        var segs: [BarSegment] = []
        var parts: [String] = []
        if prefs.compactMenuBar {
            if prefs.showClaude, let d = compactQuotaDetail(provider: "claude", quota: snapshot.claude) {
                segs.append(.quota(name: "C", provider: "claude", spans: d))
            }
            if prefs.showCodex, let d = compactQuotaDetail(provider: "codex", quota: snapshot.codex) {
                segs.append(.quota(name: "X", provider: "codex", spans: d))
            }
            if prefs.showAntigravity, let d = compactQuotaDetail(provider: "antigravity", quota: snapshot.antigravity) {
                segs.append(.quota(name: "G", provider: "antigravity", spans: d))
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
            segs += parts.map { BarSegment(text: $0, tone: .normal) }
            if prefs.showBackends { segs += backendBarSegments(snapshot.backends, compact: true) }
            return segs.isEmpty ? [BarSegment(text: "AI", tone: .normal)] : segs
        }

        if prefs.showClaude, let d = fullQuotaDetail(provider: "claude", quota: snapshot.claude) {
            segs.append(.quota(name: "Claude", provider: "claude", spans: d))
        }
        if prefs.showCodex, let d = fullQuotaDetail(provider: "codex", quota: snapshot.codex) {
            segs.append(.quota(name: "Codex", provider: "codex", spans: d))
        }
        if prefs.showAntigravity, let d = fullQuotaDetail(provider: "antigravity", quota: snapshot.antigravity) {
            segs.append(.quota(name: "AG", provider: "antigravity", spans: d))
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
        segs += parts.map { BarSegment(text: $0, tone: .normal) }
        if prefs.showBackends { segs += backendBarSegments(snapshot.backends, compact: false) }
        return segs.isEmpty ? [BarSegment(text: "AI Status", tone: .normal)] : segs
    }

    public static func formatFloatingBarSegments(
        _ snapshot: AppSnapshot,
        localityLabels: [String: String]? = nil
    ) -> [BarSegment] {
        func providerSegment(name: String, provider: String, quota: ProviderQuota) -> BarSegment? {
            guard let spans = fullQuotaDetail(provider: provider, quota: quota) else {
                return nil
            }
            let windows = primaryWindows(for: provider, quota: quota)
            let tone = quota.status == .ok && !windows.isEmpty
                ? worstTone(windows.map { toneForRemaining($0.remainingPercent) })
                : (quota.status == .needsUpdate ? .warning : .normal)
            return .quota(name: name, provider: provider, spans: spans, tone: tone)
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
            } else if item.online == true, item.server?.busy == true {
                // Busy with requests from any machine, as the server itself reports.
                segments.append(BarSegment(text: "● \(item.shortName) busy", tone: tone))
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
