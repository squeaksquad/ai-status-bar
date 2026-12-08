import Foundation

/// Dotted numeric version (`0.1.2`, `v1.4`). Pre-release suffixes (`-beta.1`) are ignored for ordering.
public struct AppVersion: Sendable, Equatable, Comparable, CustomStringConvertible {
    public let components: [Int]

    public init?(_ raw: String) {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.hasPrefix("v") || text.hasPrefix("V") { text.removeFirst() }
        if let cut = text.firstIndex(where: { $0 == "-" || $0 == "+" }) {
            text = String(text[..<cut])
        }
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard !parts.isEmpty else { return nil }
        var nums: [Int] = []
        for part in parts {
            guard let n = Int(part), n >= 0 else { return nil }
            nums.append(n)
        }
        components = nums
    }

    public var description: String { components.map(String.init).joined(separator: ".") }

    public static func < (lhs: AppVersion, rhs: AppVersion) -> Bool {
        let count = max(lhs.components.count, rhs.components.count)
        for i in 0..<count {
            let l = i < lhs.components.count ? lhs.components[i] : 0
            let r = i < rhs.components.count ? rhs.components[i] : 0
            if l != r { return l < r }
        }
        return false
    }

    public static func == (lhs: AppVersion, rhs: AppVersion) -> Bool {
        !(lhs < rhs) && !(rhs < lhs)
    }
}

public struct ReleaseInfo: Sendable, Equatable {
    public let version: AppVersion
    public let tag: String
    public let pageURL: URL
    public let dmgURL: URL?
    public let notes: String?
}

public enum Updates {
    public static let repository = "squeaksquad/ai-status-bar"
    public static let repositoryURL = URL(string: "https://github.com/\(repository)")!

    public static var latestReleaseAPI: URL {
        URL(string: "https://api.github.com/repos/\(repository)/releases/latest")!
    }

    /// Parses GitHub's `GET /repos/{owner}/{repo}/releases/latest` response. Drafts and pre-releases are rejected.
    public static func parseLatestRelease(_ data: Data) -> ReleaseInfo? {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = obj["tag_name"] as? String,
              let version = AppVersion(tag),
              let page = (obj["html_url"] as? String).flatMap(URL.init(string:)) else {
            return nil
        }
        if obj["draft"] as? Bool == true || obj["prerelease"] as? Bool == true { return nil }

        let assets = obj["assets"] as? [[String: Any]] ?? []
        let dmg = assets.first { ($0["name"] as? String)?.lowercased().hasSuffix(".dmg") == true }
        let dmgURL = (dmg?["browser_download_url"] as? String).flatMap(URL.init(string:))
            .flatMap { $0.scheme == "https" ? $0 : nil }

        return ReleaseInfo(
            version: version,
            tag: tag,
            pageURL: page,
            dmgURL: dmgURL,
            notes: obj["body"] as? String
        )
    }

    /// Returns the release only if it is strictly newer than `current`.
    public static func newerRelease(_ release: ReleaseInfo?, than current: AppVersion?) -> ReleaseInfo? {
        guard let release, let current, current < release.version else { return nil }
        return release
    }

    /// Extracts `TeamIdentifier=` from `codesign -dv` output; nil for ad-hoc / unsigned.
    public static func parseTeamIdentifier(codesignOutput: String) -> String? {
        for line in codesignOutput.split(whereSeparator: \.isNewline) {
            guard line.hasPrefix("TeamIdentifier=") else { continue }
            let value = line.dropFirst("TeamIdentifier=".count).trimmingCharacters(in: .whitespaces)
            return value.isEmpty || value == "not set" ? nil : value
        }
        return nil
    }
}
