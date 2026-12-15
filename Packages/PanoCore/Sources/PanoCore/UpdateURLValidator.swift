import Foundation

public enum UpdateURLValidator {
    public static let latestReleaseAPIURL: URL =
        URL(string: "https://api.github.com/repos/theshiver/pano-app/releases/latest")
        ?? URL(fileURLWithPath: "/")

    public static let releasesPageURL: URL =
        URL(string: "https://github.com/theshiver/pano-app/releases/latest")
        ?? URL(fileURLWithPath: "/")

    private static let allowedDownloadRedirectHosts: Set<String> = [
        "objects.githubusercontent.com",
        "release-assets.githubusercontent.com",
    ]

    private static let releasesPathPrefix = "/theshiver/pano-app/releases/"
    private static let assetDownloadPathPrefix = "/theshiver/pano-app/releases/download/"
    private static let apiRepoPathPrefix = "/repos/theshiver/pano-app/"

    public static func validatedPageURL(_ raw: String) -> URL {
        guard let url = URL(string: raw),
            let normalized = normalizedHTTPSURL(url),
            normalized.host == "github.com",
            normalized.hasPathPrefix(releasesPathPrefix, allowExactPrefix: true)
        else {
            return releasesPageURL
        }
        return url
    }

    public static func validatedAssetURL(_ raw: String) -> URL? {
        guard let url = URL(string: raw),
            let normalized = normalizedHTTPSURL(url),
            normalized.host == "github.com",
            normalized.hasPathPrefix(assetDownloadPathPrefix, allowExactPrefix: false)
        else {
            return nil
        }
        return url
    }

    public static func isAllowedDownloadRedirectURL(_ url: URL) -> Bool {
        guard let normalized = normalizedHTTPSURL(url) else {
            return false
        }
        if normalized.host == "github.com" {
            return normalized.hasPathPrefix(assetDownloadPathPrefix, allowExactPrefix: false)
        }
        return allowedDownloadRedirectHosts.contains(normalized.host)
    }

    public static func isAllowedAPIRedirectURL(_ url: URL) -> Bool {
        guard let normalized = normalizedHTTPSURL(url) else {
            return false
        }
        return normalized.host == "api.github.com"
            && normalized.hasPathPrefix(apiRepoPathPrefix, allowExactPrefix: true)
    }

    private struct NormalizedURL {
        let host: String
        let decodedPath: String
        let standardizedPath: String

        func hasPathPrefix(_ prefix: String, allowExactPrefix: Bool) -> Bool {
            guard decodedPath.hasPrefix(prefix), standardizedPath.hasPrefix(prefix) else {
                return false
            }
            return allowExactPrefix || standardizedPath.count > prefix.count
        }
    }

    private static func normalizedHTTPSURL(_ url: URL) -> NormalizedURL? {
        guard url.scheme?.lowercased() == "https",
            url.user == nil,
            url.password == nil,
            let components = URLComponents(url: url, resolvingAgainstBaseURL: true),
            components.scheme?.lowercased() == "https",
            components.user == nil,
            components.password == nil,
            components.port == nil,
            let host = components.host?.lowercased(),
            !host.isEmpty
        else {
            return nil
        }

        let decodedPath = components.path
        guard !decodedPath.contains("\\"), !hasTraversalSegment(in: decodedPath) else {
            return nil
        }

        guard let standardizedComponents = URLComponents(url: url.standardized, resolvingAgainstBaseURL: true) else {
            return nil
        }
        let standardizedPath = standardizedComponents.path
        guard !standardizedPath.contains("\\"), !hasTraversalSegment(in: standardizedPath) else {
            return nil
        }

        return NormalizedURL(host: host, decodedPath: decodedPath, standardizedPath: standardizedPath)
    }

    private static func hasTraversalSegment(in path: String) -> Bool {
        let segments = path.split(separator: "/", omittingEmptySubsequences: false)
        return segments.contains(".") || segments.contains("..")
    }
}
