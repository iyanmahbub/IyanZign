//
//  SelfHealPlanTests.swift
//  IyanZignTests
//
//  The healing pass must plan a repair exactly when one is justified, and it
//  must choose the cached package over a network download whenever possible.
//

@testable import IyanZign
import XCTest

@MainActor
final class SelfHealPlanTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func certificate(serial: String = "A1", expired: Bool = false) -> IZSigningCertificate {
        IZSigningCertificate(
            id: serial,
            commonName: "Team",
            teamIdentifier: "TEAM",
            serialNumber: serial,
            notBefore: now.addingTimeInterval(-86_400 * 10),
            notAfter: expired ? now.addingTimeInterval(-86_400) : now.addingTimeInterval(86_400 * 300),
            isExpired: expired,
            daysRemaining: expired ? -1 : 300
        )
    }

    private func record(
        bundle: String = "com.example.app",
        expiresAt: Date? = nil,
        path: String = "/tmp/does-not-exist.ipa"
    ) -> IZSignedApplicationRecord {
        IZSignedApplicationRecord(
            id: UUID(),
            displayName: "Example",
            bundleIdentifier: bundle,
            packagePath: path,
            signedAt: now.addingTimeInterval(-86_400),
            expiresAt: expiresAt
        )
    }

    private func coordinator() -> SelfHealingCoordinator {
        let suite = "IyanZignTests.heal.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        return SelfHealingCoordinator(defaults: defaults)
    }

    func testHealthyIdentityPlansNothing() {
        let plans = coordinator().plans(
            certificate: certificate(),
            profile: nil,
            revocation: .good,
            records: [record(expiresAt: now.addingTimeInterval(86_400 * 60))],
            catalog: .empty,
            now: now
        )
        XCTAssertTrue(plans.isEmpty)
    }

    func testRevokedCertificatePlansRepairForEveryRecord() {
        let plans = coordinator().plans(
            certificate: certificate(),
            profile: nil,
            revocation: .revoked,
            records: [record(bundle: "com.example.one"), record(bundle: "com.example.two")],
            catalog: .empty,
            now: now
        )
        XCTAssertEqual(plans.count, 2)
        XCTAssertTrue(plans.allSatisfy { $0.reasons.contains(.certificateRevoked) })
    }

    func testExpiredRecordPlansRepairEvenWhenTheCertificateParses() {
        let plans = coordinator().plans(
            certificate: certificate(),
            profile: nil,
            revocation: .good,
            records: [record(expiresAt: now.addingTimeInterval(-60))],
            catalog: .empty,
            now: now
        )
        XCTAssertEqual(plans.count, 1)
        XCTAssertTrue(plans[0].reasons.contains(.certificateExpired))
    }

    func testMissingCachedPackageFallsBackToTheCatalogRelease() {
        let catalog = IZCatalog(
            entries: [SelfHealFixtures.entry(bundle: "com.example.app")],
            sources: [],
            news: []
        )
        let plans = coordinator().plans(
            certificate: certificate(),
            profile: nil,
            revocation: .revoked,
            records: [record(bundle: "com.example.app")],
            catalog: catalog,
            now: now
        )
        XCTAssertEqual(plans.count, 1)
        XCTAssertNil(plans[0].cachedPackage, "the record's package does not exist on disk")
        XCTAssertNotNil(plans[0].fallbackOffer, "the catalog supplies the same release")
    }

    func testDisabledCoordinatorPlansNothing() {
        let healing = coordinator()
        healing.isEnabled = false
        let plans = healing.plans(
            certificate: certificate(),
            profile: nil,
            revocation: .revoked,
            records: [record()],
            catalog: .empty,
            now: now
        )
        XCTAssertTrue(plans.isEmpty)
    }

    func testCachedPackageIsPreferredOverTheCatalog() throws {
        let directory = FileManager.default.temporaryDirectory
        let package = directory.appendingPathComponent("\(UUID().uuidString).ipa")
        try Data([0x50, 0x4B]).write(to: package)
        defer { try? FileManager.default.removeItem(at: package) }

        let plans = coordinator().plans(
            certificate: certificate(),
            profile: nil,
            revocation: .revoked,
            records: [record(path: package.path)],
            catalog: .empty,
            now: now
        )
        XCTAssertEqual(plans.count, 1)
        XCTAssertEqual(plans[0].cachedPackage, package)
    }
}

/// Minimal catalog entry used by the healing tests.
enum SelfHealFixtures {
    static func source() -> IZCatalogSource {
        IZCatalogSource(
            name: "Example",
            feedURL: URL(string: "https://example.invalid/feed.json")!
        )
    }

    static func entry(bundle: String) -> IZCatalogEntry {
        let version = IZSourceVersion(
            version: "2.0.0",
            downloadURL: URL(string: "https://example.invalid/app.ipa")!,
            sizeInBytes: 1_024,
            minimumOSVersion: "17.0"
        )
        let app = IZSourceApp(
            id: bundle,
            bundleIdentifier: bundle,
            name: "Example",
            versions: [version],
            source: source()
        )
        return IZCatalogEntry(app: app, sources: [source()], screenshots: [])
    }
}
