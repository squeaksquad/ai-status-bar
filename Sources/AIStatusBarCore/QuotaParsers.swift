import Foundation

private func dictValue(_ value: Any?) -> [String: Any]? {
    value as? [String: Any]
}

private func doubleValue(_ value: Any?) -> Double? {
    guard let num = value as? NSNumber else { return nil }
    // Exclude JSON booleans bridged as NSNumber.
    if CFGetTypeID(num) == CFBooleanGetTypeID() { return nil }
    let d = num.doubleValue
    return d.isFinite ? d : nil
}

private func clampPercent(_ value: Double) -> Double {
    max(0, min(100, value))
}

private func parseISO8601Date(_ raw: String) -> Date? {
    let withFrac = ISO8601DateFormatter()
    withFrac.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    if let parsed = withFrac.date(from: raw), parsed.timeIntervalSince1970 > 0 {
        return parsed
    }
    let plain = ISO8601DateFormatter()
    plain.formatOptions = [.withInternetDateTime]
    if let parsed = plain.date(from: raw), parsed.timeIntervalSince1970 > 0 {
        return parsed
    }
    return nil
}

private func parseResetDate(_ value: Any?) -> Date? {
    if let str = value as? String {
        return parseISO8601Date(str)
    }
    if let seconds = doubleValue(value), seconds > 0 {
        return Date(timeIntervalSince1970: seconds)
    }
    return nil
}

// MARK: - Claude

private func makeClaudeWindow(
    id: String,
    label: String,
    shortLabel: String,
    utilization: Any?,
    resetsAt: Any?
) -> QuotaWindow? {
    guard let util = doubleValue(utilization) else { return nil }
    return QuotaWindow(
        id: id,
        label: label,
        shortLabel: shortLabel,
        group: nil,
        remainingPercent: clampPercent(100 - util),
        resetsAt: parseResetDate(resetsAt)
    )
}

/// Parses a single `stream-json` line from `claude`'s `get_usage` control_response.
/// Returns `nil` when the JSON object is not the matching `usage` `control_response`.
public func parseClaudeControlResponse(_ data: Data, now: Date = Date()) -> ProviderQuota? {
    guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
        return nil
    }
    guard (obj["type"] as? String) == "control_response",
          let response = dictValue(obj["response"]),
          (response["request_id"] as? String) == "usage" else {
        return nil
    }

    guard (response["subtype"] as? String) == "success" else {
        return ProviderQuota(status: .unavailable, windows: [], updatedAt: now, detail: "Claude usage request failed")
    }

    guard let usage = dictValue(response["response"]) else {
        return ProviderQuota(status: .unavailable, windows: [], updatedAt: now, detail: "Missing usage payload")
    }

    if let available = usage["rate_limits_available"] as? Bool, available == false {
        return ProviderQuota(status: .noPlan, windows: [], updatedAt: now, detail: "No Claude subscription plan")
    }

    guard let limits = dictValue(usage["rate_limits"]) else {
        return ProviderQuota(status: .unavailable, windows: [], updatedAt: now, detail: "Missing rate_limits")
    }

    var windows: [QuotaWindow] = []
    func add(_ item: QuotaWindow?) {
        guard let item, !windows.contains(where: { $0.id == item.id }) else { return }
        windows.append(item)
    }

    if let fiveHour = dictValue(limits["five_hour"]) {
        add(makeClaudeWindow(
            id: "five_hour",
            label: "5h",
            shortLabel: "5h",
            utilization: fiveHour["utilization"],
            resetsAt: fiveHour["resets_at"]
        ))
    }

    if let sevenDay = dictValue(limits["seven_day"]) {
        add(makeClaudeWindow(
            id: "seven_day",
            label: "Weekly",
            shortLabel: "W",
            utilization: sevenDay["utilization"],
            resetsAt: sevenDay["resets_at"]
        ))
    }

    let scopedRows: [[String: Any]]
    if let modelScoped = limits["model_scoped"] as? [[String: Any]] {
        scopedRows = modelScoped.map { row in
            var copy = row
            copy["name"] = row["display_name"]
            return copy
        }
    } else if let rawLimits = limits["limits"] as? [[String: Any]] {
        scopedRows = rawLimits
            .filter { ($0["kind"] as? String) == "weekly_scoped" }
            .map { row in
                let model = dictValue(dictValue(row["scope"])?["model"])
                return [
                    "name": model?["display_name"] as Any,
                    "utilization": row["percent"] as Any,
                    "resets_at": row["resets_at"] as Any,
                ]
            }
    } else {
        scopedRows = []
    }

    for row in scopedRows {
        guard let name = row["name"] as? String,
              name.range(of: "fable", options: .caseInsensitive) != nil else {
            continue
        }
        add(makeClaudeWindow(
            id: "fable",
            label: "Fable",
            shortLabel: "F",
            utilization: row["utilization"],
            resetsAt: row["resets_at"]
        ))
    }

    return ProviderQuota(status: .ok, windows: windows, updatedAt: now, detail: nil)
}

// MARK: - Codex

/// Parses `result` from Codex `app-server`'s `account/rateLimits/read` JSON-RPC response.
public func parseCodexRateLimits(_ resultObj: [String: Any], now: Date = Date()) -> ProviderQuota {
    let byId = dictValue(resultObj["rateLimitsByLimitId"])
    let legacy = dictValue(resultObj["rateLimits"])
    let legacyLimitId = legacy?["limitId"] as? String

    let bucket: [String: Any]?
    if let codexBucket = dictValue(byId?["codex"]) {
        bucket = codexBucket
    } else if let legacy, legacyLimitId == nil || legacyLimitId == "codex" {
        bucket = legacy
    } else {
        bucket = nil
    }

    guard let bucket else {
        return ProviderQuota(status: .unavailable, windows: [], updatedAt: now, detail: "No Codex rate limit bucket")
    }

    var parsed: [(minutes: Int, window: QuotaWindow)] = []
    for raw in [bucket["primary"], bucket["secondary"]] {
        guard let entry = dictValue(raw),
              let minutesDouble = doubleValue(entry["windowDurationMins"]),
              let usedPercent = doubleValue(entry["usedPercent"]) else {
            continue
        }
        let minutes = Int(minutesDouble.rounded())
        guard minutes == 300 || minutes == 10080 else { continue }
        guard !parsed.contains(where: { $0.minutes == minutes }) else { continue }

        let label = minutes == 300 ? "5h" : "Weekly"
        let shortLabel = minutes == 300 ? "5h" : "W"
        let resetsAt = parseResetDate(entry["resetsAt"])

        parsed.append((
            minutes: minutes,
            window: QuotaWindow(
                id: String(minutes),
                label: label,
                shortLabel: shortLabel,
                group: nil,
                remainingPercent: clampPercent(100 - usedPercent),
                resetsAt: resetsAt
            )
        ))
    }

    parsed.sort { $0.minutes < $1.minutes }
    return ProviderQuota(status: .ok, windows: parsed.map(\.window), updatedAt: now, detail: nil)
}

// MARK: - Antigravity

/// Parses `agy usage --json` output (even if prefixed with log lines before the first `{`).
public func parseAntigravityUsageJSON(_ data: Data, now: Date = Date()) -> ProviderQuota {
    let jsonSlice: Data
    if let firstBrace = data.firstIndex(of: UInt8(ascii: "{")) {
        jsonSlice = data.subdata(in: firstBrace..<data.endIndex)
    } else {
        return ProviderQuota(status: .unavailable, windows: [], updatedAt: now, detail: "No JSON in agy output")
    }

    guard let root = try? JSONSerialization.jsonObject(with: jsonSlice) as? [String: Any],
          let command = dictValue(root["command"]),
          let commandData = dictValue(command["data"]),
          let rawGroups = commandData["groups"] as? [[String: Any]] else {
        return ProviderQuota(status: .unavailable, windows: [], updatedAt: now, detail: "Invalid agy usage JSON")
    }

    if let status = root["status"] as? String, status.uppercased() != "SUCCESS" {
        return ProviderQuota(status: .unavailable, windows: [], updatedAt: now, detail: "agy status: \(status)")
    }

    let orderedGroups = rawGroups.enumerated().sorted { lhs, rhs in
        let lGemini = ((lhs.element["name"] as? String) ?? "").lowercased().contains("gemini")
        let rGemini = ((rhs.element["name"] as? String) ?? "").lowercased().contains("gemini")
        if lGemini != rGemini { return lGemini }
        return lhs.offset < rhs.offset
    }.map(\.element)

    var allWindows: [QuotaWindow] = []
    for group in orderedGroups {
        let groupName = (group["name"] as? String) ?? "Models"
        guard let buckets = group["buckets"] as? [[String: Any]] else { continue }

        var groupWindows: [(sortRank: Int, window: QuotaWindow)] = []
        for bucket in buckets {
            guard let fraction = doubleValue(bucket["remaining_fraction"]) else { continue }
            let rawWindow = ((bucket["window"] as? String) ?? "").lowercased()
            let bucketId = (bucket["id"] as? String) ?? "\(groupName)-\(rawWindow)"
            let label: String
            let shortLabel: String
            let rank: Int
            if rawWindow == "5h" {
                label = "5h"
                shortLabel = "5h"
                rank = 0
            } else if rawWindow == "weekly" {
                label = "Weekly"
                shortLabel = "W"
                rank = 1
            } else {
                label = (bucket["name"] as? String) ?? (rawWindow.isEmpty ? bucketId : rawWindow)
                shortLabel = rawWindow.isEmpty ? label : rawWindow
                rank = 2
            }

            let resetsAt: Date?
            if let resetStr = bucket["reset_time"] as? String {
                resetsAt = parseISO8601Date(resetStr)
            } else {
                resetsAt = nil
            }

            groupWindows.append((
                sortRank: rank,
                window: QuotaWindow(
                    id: bucketId,
                    label: label,
                    shortLabel: shortLabel,
                    group: groupName,
                    remainingPercent: clampPercent(fraction * 100),
                    resetsAt: resetsAt
                )
            ))
        }

        groupWindows.sort { $0.sortRank < $1.sortRank }
        allWindows.append(contentsOf: groupWindows.map(\.window))
    }

    guard !allWindows.isEmpty else {
        return ProviderQuota(status: .unavailable, windows: [], updatedAt: now, detail: "No quota buckets returned")
    }

    return ProviderQuota(status: .ok, windows: allWindows, updatedAt: now, detail: nil)
}
