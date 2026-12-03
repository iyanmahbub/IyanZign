//
//  IZAppModelTests.swift
//  IyanZignTests
//
//  Application-level state, release parsing, and local presentation rules.
//

import XCTest
@testable import IyanZign

@MainActor
final class IZAppModelTests: XCTestCase {
    func testTabPreferencesKeepAtLeastTwoVisibleDestinations() {
        let suite = "IyanZignTests.tabs.\(UUID().uuidString)"
        guard let defaults = UserDefaults(suiteName: suite) else {
            return XCTFail("test defaults must be available")
        }
        defer { defaults.removePersistentDomain(forName: suite) }

        let preferences = IZTabPreferences(defaults: defaults)
        XCTAssertEqual(preferences.visibleRoutes.count, IZRoute.tabs.count)

        for route in IZRoute.tabs {
            preferences.setVisible(false, for: route)
        }
        XCTAssertGreaterThanOrEqual(preferences.visibleRoutes.count, IZTabPreferences.minimumVisible)

        preferences.reset()
        XCTAssertTrue(preferences.showsEverything)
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
