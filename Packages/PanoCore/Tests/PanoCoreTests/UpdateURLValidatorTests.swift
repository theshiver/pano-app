import Foundation
import Testing

@testable import PanoCore

@Test func acceptsValidReleasePageURLs() {
    let tagURL = "https://github.com/theshiver/pano-app/releases/tag/v1.1.2"
    #expect(UpdateURLValidator.validatedPageURL(tagURL).absoluteString == tagURL)

    let latestURL = "https://github.com/theshiver/pano-app/releases/latest"
    #expect(UpdateURLValidator.validatedPageURL(latestURL).absoluteString == latestURL)

    let mixedCaseHost = "https://GitHub.com/theshiver/pano-app/releases/tag/v1.2.0"
    #expect(UpdateURLValidator.validatedPageURL(mixedCaseHost).absoluteString == mixedCaseHost)
}

@Test func rejectsUntrustedReleasePageURLsAndFallsBack() {
    let fallback = UpdateURLValidator.releasesPageURL
    let invalidURLs = [
        "http://github.com/theshiver/pano-app/releases/tag/v1.1.2",
        "https://github.com/other-owner/pano-app/releases/tag/v1.1.2",
        "https://github.com/theshiver/other-repo/releases/tag/v1.1.2",
        "https://github.com/theshiver/pano-app/issues/1",
        "https://github.com/theshiver/pano-app/releases-evil/tag/v1.1.2",
        "https://github.com/theshiver/pano-app/releases/../../other-owner/repo/releases/tag/v1",
        "https://github.com/theshiver/pano-app/releases/%2e%2e/%2e%2e/other-owner/repo",
        "https://github.com/theshiver/pano-app/releases/./tag/v1.1.2",
        "https://user:pass@github.com/theshiver/pano-app/releases/tag/v1.1.2",
        "https://@github.com/theshiver/pano-app/releases/tag/v1.1.2",
        "https://github.com@evil.com/theshiver/pano-app/releases/tag/v1.1.2",
        "https://github.com:8443/theshiver/pano-app/releases/tag/v1.1.2",
        "https://evil.com/theshiver/pano-app/releases/tag/v1.1.2",
        "file:///theshiver/pano-app/releases/tag/v1.1.2",
    ]

    for raw in invalidURLs {
        #expect(UpdateURLValidator.validatedPageURL(raw) == fallback)
    }
}

@Test func acceptsValidAssetDownloadURLs() {
    let dmgURL = "https://github.com/theshiver/pano-app/releases/download/v1.1.2/Pano-1.1.2.dmg"
    #expect(UpdateURLValidator.validatedAssetURL(dmgURL)?.absoluteString == dmgURL)
}

@Test func rejectsUntrustedAssetDownloadURLs() {
    let invalidURLs = [
        "http://github.com/theshiver/pano-app/releases/download/v1.1.2/Pano-1.1.2.dmg",
        "https://github.com/theshiver/pano-app/releases/download/",
        "https://github.com/theshiver/pano-app/releases/tag/v1.1.2",
        "https://github.com/other-owner/pano-app/releases/download/v1.1.2/Pano-1.1.2.dmg",
        "https://github.com/theshiver/pano-app/releases/download/v1.1.2/../../../evil/repo/Pano.dmg",
        "https://github.com/theshiver/pano-app/releases/download/%2e%2e/%2e%2e/evil/Pano.dmg",
        "https://github.com/theshiver/pano-app/releases/download/v1.1.2/..%2f..%2fevil.dmg",
        "https://user@github.com/theshiver/pano-app/releases/download/v1.1.2/Pano-1.1.2.dmg",
        "https://github.com:444/theshiver/pano-app/releases/download/v1.1.2/Pano-1.1.2.dmg",
        "https://objects.githubusercontent.com/github-production-release-asset/12345/Pano.dmg",
        "https://release-assets.githubusercontent.com/github-production-release-asset/12345/Pano.dmg",
        "https://evil.com/theshiver/pano-app/releases/download/v1.1.2/Pano-1.1.2.dmg",
    ]

    for raw in invalidURLs {
        #expect(UpdateURLValidator.validatedAssetURL(raw) == nil)
    }
}

@Test func validatesDownloadRedirectURLs() throws {
    let allowed = [
        "https://github.com/theshiver/pano-app/releases/download/v1.1.2/Pano-1.1.2.dmg",
        "https://objects.githubusercontent.com/github-production-release-asset-2e65be/123/abc?X-Amz-Signature=xyz",
        "https://release-assets.githubusercontent.com/github-production-release-asset-2e65be/123/abc?sig=xyz",
    ]
    for raw in allowed {
        let url = try #require(URL(string: raw))
        #expect(UpdateURLValidator.isAllowedDownloadRedirectURL(url))
    }

    let rejected = [
        "http://objects.githubusercontent.com/github-production-release-asset/123/abc",
        "https://evil.com/Pano-1.1.2.dmg",
        "https://objects.githubusercontent.com.evil.com/123/abc",
        "https://raw.githubusercontent.com/theshiver/pano-app/main/Pano.dmg",
        "https://github.com/other-owner/pano-app/releases/download/v1.1.2/Pano.dmg",
        "https://github.com/theshiver/pano-app/releases/download/../../evil/Pano.dmg",
        "https://user@objects.githubusercontent.com/github-production-release-asset/123/abc",
        "https://objects.githubusercontent.com:8443/github-production-release-asset/123/abc",
        "https://objects.githubusercontent.com/a/../b",
    ]
    for raw in rejected {
        let url = try #require(URL(string: raw))
        #expect(!UpdateURLValidator.isAllowedDownloadRedirectURL(url))
    }
}

@Test func validatesAPIRedirectURLs() throws {
    let allowed = [
        "https://api.github.com/repos/theshiver/pano-app/releases/latest",
        "https://api.github.com/repos/theshiver/pano-app/releases/12345",
    ]
    for raw in allowed {
        let url = try #require(URL(string: raw))
        #expect(UpdateURLValidator.isAllowedAPIRedirectURL(url))
    }

    let rejected = [
        "http://api.github.com/repos/theshiver/pano-app/releases/latest",
        "https://api.github.com/repos/other-owner/pano-app/releases/latest",
        "https://api.github.com/repositories/123456/releases/latest",
        "https://api.github.com/repos/theshiver/pano-app/../other-repo/releases/latest",
        "https://api.github.com/repos/theshiver/pano-app/%2e%2e/other-repo/releases/latest",
        "https://github.com/repos/theshiver/pano-app/releases/latest",
        "https://evil.com/repos/theshiver/pano-app/releases/latest",
        "https://user@api.github.com/repos/theshiver/pano-app/releases/latest",
        "https://api.github.com:8443/repos/theshiver/pano-app/releases/latest",
    ]
    for raw in rejected {
        let url = try #require(URL(string: raw))
        #expect(!UpdateURLValidator.isAllowedAPIRedirectURL(url))
    }
}
