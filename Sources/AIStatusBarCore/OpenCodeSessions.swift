import Foundation
import SQLite3

/// A recent OpenCode session that runs on one of the configured backends.
public struct LocalModelSession: Sendable, Equatable, Codable {
    public let sessionId: String
    public let backendId: String
    public let title: String
    public let modelID: String
    public let busy: Bool
    /// Tokens in the context window after the latest completed reply
    /// (input + output + reasoning + cache read/write), the same total OpenCode's TUI shows.
    public let contextTokens: Int?
    public let contextLimit: Int?
    /// Decode speed (output + reasoning tokens per streaming second) over the latest replies.
    public let outputTokensPerSecond: Double?
    public let updatedAt: Date

    public init(
        sessionId: String,
        backendId: String,
        title: String,
        modelID: String,
        busy: Bool,
        contextTokens: Int? = nil,
        contextLimit: Int? = nil,
        outputTokensPerSecond: Double? = nil,
        updatedAt: Date
    ) {
        self.sessionId = sessionId
        self.backendId = backendId
        self.title = title
        self.modelID = modelID
        self.busy = busy
        self.contextTokens = contextTokens
        self.contextLimit = contextLimit
        self.outputTokensPerSecond = outputTokensPerSecond
        self.updatedAt = updatedAt
    }

    public var contextPercent: Double? {
        guard let contextTokens, let contextLimit, contextLimit > 0 else { return nil }
        return Double(contextTokens) / Double(contextLimit) * 100
    }
}

/// Reads OpenCode's local session database (read-only) to show which sessions on a
/// configured backend are generating right now and how full their context is.
/// Works for any harness that drives `opencode serve` (T3 Code, OpenCode Desktop, the TUI).
public enum OpenCodeSessions {
    public static var defaultDatabaseURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".local/share/opencode/opencode.db")
    }

    /// A session stuck "busy" without updates this long is treated as abandoned (crashed server).
    public static let staleBusyInterval: TimeInterval = 15 * 60
    /// Idle sessions are shown only if touched within this window.
    public static let recentInterval: TimeInterval = 12 * 60 * 60

    /// `providers.strata.settings` → `strata`.
    public static func providerID(fromDotPath path: String?) -> String? {
        guard let path else { return nil }
        let segments = path.split(separator: ".").map(String.init)
        guard let idx = segments.firstIndex(where: { $0 == "providers" || $0 == "provider" }),
              idx + 1 < segments.count else { return nil }
        return segments[idx + 1]
    }

    public static func isBusy(timeBusy: Int64?, timeIdle: Int64?, updatedAt: Date, now: Date) -> Bool {
        guard let timeBusy else { return false }
        if let timeIdle, timeIdle >= timeBusy { return false }
        return now.timeIntervalSince(updatedAt) < staleBusyInterval
    }

    /// Sums the token fields of an assistant message's `tokens` object.
    public static func contextTokens(fromMessageData data: Data) -> Int? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = obj["tokens"] as? [String: Any] else { return nil }
        func int(_ v: Any?) -> Int { (v as? NSNumber)?.intValue ?? 0 }
        let cache = tokens["cache"] as? [String: Any]
        let total = int(tokens["input"]) + int(tokens["output"]) + int(tokens["reasoning"])
            + int(cache?["read"]) + int(cache?["write"])
        return total > 0 ? total : nil
    }

    /// Generated tokens and streaming seconds (first token → stream end) of one reply.
    public static func decodeSample(fromMessageData data: Data) -> (tokens: Int, seconds: Double)? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tokens = obj["tokens"] as? [String: Any],
              let time = obj["time"] as? [String: Any],
              let first = (time["firstToken"] as? NSNumber)?.doubleValue,
              let end = ((time["streamed"] ?? time["completed"]) as? NSNumber)?.doubleValue else { return nil }
        let generated = ((tokens["output"] as? NSNumber)?.intValue ?? 0) + ((tokens["reasoning"] as? NSNumber)?.intValue ?? 0)
        let seconds = (end - first) / 1000
        // Very short streams give noisy rates.
        guard generated >= 32, seconds >= 0.25 else { return nil }
        return (generated, seconds)
    }

    /// Token-weighted decode speed across samples.
    public static func tokensPerSecond(_ samples: [(tokens: Int, seconds: Double)]) -> Double? {
        let seconds = samples.reduce(0) { $0 + $1.seconds }
        guard seconds > 0 else { return nil }
        return Double(samples.reduce(0) { $0 + $1.tokens }) / seconds
    }

    /// Context limit for `providerID/modelID` from the OpenCode config, if declared.
    public static func contextLimit(providerID: String, modelID: String, openCodeConfig root: [String: Any]?) -> Int? {
        guard let root else { return nil }
        for key in ["providers", "provider"] {
            if let models = Config.extractDotPath("\(key).\(providerID).models", from: root),
               let model = models[modelID] as? [String: Any],
               let limit = model["limit"] as? [String: Any],
               let ctx = (limit["context"] as? NSNumber)?.intValue, ctx > 0 {
                return ctx
            }
        }
        return nil
    }

    public static func read(
        backends: [BackendConfig],
        databaseURL: URL = defaultDatabaseURL,
        now: Date = Date()
    ) -> [LocalModelSession] {
        // providerID → (backend id, parsed OpenCode config)
        var providers: [String: (backendId: String, config: [String: Any]?)] = [:]
        for backend in backends {
            guard let pid = backend.opencodeProviderID ?? providerID(fromDotPath: backend.opencodeProviderPath),
                  providers[pid] == nil else { continue }
            let cfgURL = backend.opencodeConfig.map { URL(fileURLWithPath: AppConfig.expandTilde($0)) }
                ?? AppConfig.defaultOpenCodeConfigURL
            let root = (try? Data(contentsOf: cfgURL)).flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
            providers[pid] = (backend.id, root)
        }
        guard !providers.isEmpty,
              FileManager.default.fileExists(atPath: databaseURL.path) else { return [] }

        var db: OpaquePointer?
        guard sqlite3_open_v2(databaseURL.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK, let db else {
            sqlite3_close(db)
            return []
        }
        defer { sqlite3_close(db) }
        sqlite3_busy_timeout(db, 250)

        let cutoffMs = Int64((now.timeIntervalSince1970 - recentInterval) * 1000)
        let sessionSQL = """
            SELECT id, coalesce(title, ''), coalesce(model, ''), time_busy, time_idle, time_updated
            FROM session_v2
            WHERE time_archived IS NULL AND parent_id IS NULL AND time_updated > ?
            ORDER BY time_updated DESC LIMIT 25
            """
        let messageSQL = """
            SELECT data FROM session_message
            WHERE session_id = ? AND type = 'assistant' AND data LIKE '%"tokens"%'
            ORDER BY seq DESC LIMIT 5
            """
        var sessionStmt: OpaquePointer?
        var messageStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sessionSQL, -1, &sessionStmt, nil) == SQLITE_OK,
              sqlite3_prepare_v2(db, messageSQL, -1, &messageStmt, nil) == SQLITE_OK else {
            sqlite3_finalize(sessionStmt)
            sqlite3_finalize(messageStmt)
            return []
        }
        defer {
            sqlite3_finalize(sessionStmt)
            sqlite3_finalize(messageStmt)
        }
        let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

        func text(_ stmt: OpaquePointer?, _ col: Int32) -> String {
            sqlite3_column_text(stmt, col).map { String(cString: $0) } ?? ""
        }
        func optInt(_ stmt: OpaquePointer?, _ col: Int32) -> Int64? {
            sqlite3_column_type(stmt, col) == SQLITE_NULL ? nil : sqlite3_column_int64(stmt, col)
        }

        sqlite3_bind_int64(sessionStmt, 1, cutoffMs)
        var results: [LocalModelSession] = []
        while sqlite3_step(sessionStmt) == SQLITE_ROW {
            let id = text(sessionStmt, 0)
            guard let modelData = text(sessionStmt, 2).data(using: .utf8),
                  let model = try? JSONSerialization.jsonObject(with: modelData) as? [String: Any],
                  let pid = model["providerID"] as? String,
                  let provider = providers[pid] else { continue }
            let modelID = model["id"] as? String ?? ""
            let updatedAt = Date(timeIntervalSince1970: Double(sqlite3_column_int64(sessionStmt, 5)) / 1000)

            var ctx: Int?
            var samples: [(tokens: Int, seconds: Double)] = []
            sqlite3_reset(messageStmt)
            sqlite3_bind_text(messageStmt, 1, id, -1, transient)
            while sqlite3_step(messageStmt) == SQLITE_ROW {
                guard let blob = sqlite3_column_blob(messageStmt, 0) else { continue }
                let data = Data(bytes: blob, count: Int(sqlite3_column_bytes(messageStmt, 0)))
                if ctx == nil { ctx = contextTokens(fromMessageData: data) }
                if let sample = decodeSample(fromMessageData: data) { samples.append(sample) }
            }

            results.append(LocalModelSession(
                sessionId: id,
                backendId: provider.backendId,
                title: text(sessionStmt, 1),
                modelID: modelID,
                busy: isBusy(timeBusy: optInt(sessionStmt, 3), timeIdle: optInt(sessionStmt, 4), updatedAt: updatedAt, now: now),
                contextTokens: ctx,
                contextLimit: contextLimit(providerID: pid, modelID: modelID, openCodeConfig: provider.config),
                outputTokensPerSecond: tokensPerSecond(samples),
                updatedAt: updatedAt
            ))
        }
        // Busy first, then most recent.
        return results.sorted { ($0.busy ? 1 : 0, $0.updatedAt) > ($1.busy ? 1 : 0, $1.updatedAt) }
    }
}
