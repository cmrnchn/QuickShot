import Foundation

/// QuickShot must not follow macshot's Sparkle feed. That feed publishes
/// macshot builds, and installing one would replace this app.
enum UpdateFeedPolicy {
    static let upstreamMacshotFeed = "https://raw.githubusercontent.com/sw33tLie/macshot/main/appcast.xml"
    static let quickShotFeed = "https://github.com/CMRNCHN/QuickShot/releases/latest/download/appcast.xml"

    /// A feed this app may check. The macshot appcast is refused. A missing
    /// URL means automatic updates stay off until a dedicated feed exists.
    static func dedicatedFeed(from info: [String: Any]) -> URL? {
        guard let raw = info["SUFeedURL"] as? String else { return nil }
        return dedicatedFeed(urlString: raw)
    }

    /// True for QuickShot's own GitHub Releases feed.
    static func isQuickShotReleasesFeed(_ url: URL) -> Bool {
        guard url.scheme == "https", url.host?.lowercased() == "github.com" else { return false }
        return url.path.lowercased().hasPrefix("/cmrnchn/quickshot/releases/")
    }

    static func dedicatedFeed(urlString: String) -> URL? {
        let trimmed = urlString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let url = URL(string: trimmed), let host = url.host?.lowercased(), url.scheme == "https" else {
            return nil
        }
        if trimmed == upstreamMacshotFeed { return nil }
        if host == "raw.githubusercontent.com" || host == "github.com" {
            if url.path.lowercased().contains("/sw33tlie/macshot/") { return nil }
        }
        return url
    }
}
