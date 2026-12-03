//
//  IZAppModelTests.swift
//  IyanZignTests
//
//  Application-level state, release parsing, and local presentation rules.
//

@testable import IyanZign
import XCTest

@MainActor
final class IZAppModelTests: XCTestCase {
    func testTabBarKeepsTheFiveFixedDestinationsInOrder() {
        let suite = "IyanZignTests.tabs.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("test defaults must be available")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = IZTabPreferences(defaults: defaults)
        XCTAssertEqual(
            preferences.visibleRoutes,
            [.discover, .home, .library, .certificates, .settings],
            "the bar must present the fixed order"
        )
        XCTAssertEqual(IZRoute.tabs, preferences.visibleRoutes, "the static order is the bar order")
        for route in IZRoute.tabs {
            XCTAssertTrue(preferences.isVisible(route), "\(route.title) must always be visible")
        }
        XCTAssertEqual(preferences.launchRoute, .home, "Home is the default launch destination")

        preferences.launchRoute = .library
        let reloaded = IZTabPreferences(defaults: defaults)
        XCTAssertEqual(reloaded.launchRoute, .library, "the launch destination must persist")
        XCTAssertEqual(reloaded.visibleRoutes, IZRoute.tabs, "a selection must not change the bar")
    }

    func testDowngradeComparesTheOfferWithTheInstalledRelease() throws {
        let bundle = URL(string: "https://example.invalid/feed.json") ?? URL(fileURLWithPath: "/")
        let package = URL(string: "https://example.invalid/app.ipa") ?? URL(fileURLWithPath: "/")
        let source = IZCatalogSource(name: "Sample Source", feedURL: bundle)
        let older = IZSourceVersion(version: "1.4.9", downloadURL: package)
        let app = IZSourceApp(
            id: "com.iyanzign.sample",
            bundleIdentifier: "com.iyanzign.sample",
            name: "Sample",
            versions: [older],
            source: source
        )
        let entry = IZCatalogEntry(app: app, sources: [source], screenshots: [])
        let offer = try XCTUnwrap(entry.versionOffers.first)
        XCTAssertTrue(
            entry.isDowngrade(offer: offer, installedVersion: "1.5.0"),
            "an older release must be reported as a downgrade"
        )
        XCTAssertFalse(
            entry.isDowngrade(offer: offer, installedVersion: "1.4.0"),
            "a newer release is an update, not a downgrade"
        )
        XCTAssertFalse(
            entry.isDowngrade(offer: offer, installedVersion: ""),
            "an unknown installed version cannot be compared"
        )
    }

    func testIntegrityReportRequiresMatchingDigest() {
        let matching = IZIntegrityReport(
            fileName: "IyanZign-1.0.0-beta.1.ipa",
            byteCount: 42,
            sha256: "abcdef",
            expectedSHA256: "ABCDEF",
            verifiedAt: Date(timeIntervalSince1970: 0)
        )
        XCTAssertTrue(matching.matches)

        let missing = IZIntegrityReport(
            fileName: "IyanZign-1.0.0-beta.1.ipa",
            byteCount: 42,
            sha256: "abcdef",
            expectedSHA256: nil,
            verifiedAt: Date(timeIntervalSince1970: 0)
        )
        XCTAssertFalse(missing.matches)
        XCTAssertTrue(missing.summary.contains("Compare"))
    }

    func testReleaseEntryPrefersIPhonePackage() throws {
        let data = Data("""
        {
          "version": "1.0.0-beta.1",
          "channel": "beta",
          "url": "https://example.invalid/releases/v1.0.0-beta.1",
          "assets": [
            {"name": "IyanZign-1.0.0-beta.1-macOS.dmg", "url": "https://example.invalid/app.dmg"},
            {"name": "IyanZign-1.0.0-beta.1.ipa", "url": "https://example.invalid/app.ipa"}
          ]
        }
        """.utf8)
        let entry = try JSONDecoder().decode(IZReleaseEntry.self, from: data)
        XCTAssertEqual(entry.preferredPackage?.name, "IyanZign-1.0.0-beta.1.ipa")
    }

}
