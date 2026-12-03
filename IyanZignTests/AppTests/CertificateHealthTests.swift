//
//  CertificateHealthTests.swift
//  IyanZignTests
//
//  The health verdict is what decides whether a repair is queued, so it is
//  covered for every state the vault can produce.
//

@testable import IyanZign
import XCTest

final class CertificateHealthTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func certificate(
        notAfter: Date?,
        daysRemaining: Int?,
        expired: Bool = false
    ) -> IZSigningCertificate {
        IZSigningCertificate(
            id: "serial",
            commonName: "Example Team",
            teamIdentifier: "TEAM123456",
            serialNumber: "serial",
            notBefore: now.addingTimeInterval(-86_400 * 300),
            notAfter: notAfter,
            isExpired: expired,
            daysRemaining: daysRemaining
        )
    }

    private func profile(daysRemaining: Int?, expired: Bool = false) -> IZProvisioningSummary {
        IZProvisioningSummary(
            id: "profile",
            name: "iOSTeam Profile",
            teamIdentifier: "TEAM123456",
            applicationIdentifier: "TEAM123456.*",
            bundleIdentifier: "*",
            expirationDate: now.addingTimeInterval(TimeInterval(86_400 * (daysRemaining ?? 0))),
            deviceCount: 0,
            allowsDebugging: true,
            isExpired: expired,
            daysRemaining: daysRemaining
        )
    }

    func testMissingCertificateIsReportedAsMissing() {
        let snapshot = CertificateHealthSnapshot.make(
            certificate: nil,
            profile: nil,
            revocation: .unchecked,
            now: now
        )
        XCTAssertEqual(snapshot.state, .missing)
        XCTAssertTrue(snapshot.rings.isEmpty)
    }

    func testHealthyCertificateAndProfileIsHealthy() {
        let snapshot = CertificateHealthSnapshot.make(
            certificate: certificate(notAfter: now.addingTimeInterval(86_400 * 300), daysRemaining: 300),
            profile: profile(daysRemaining: 90),
            revocation: .good,
            now: now
        )
        XCTAssertEqual(snapshot.state, .healthy)
        XCTAssertEqual(snapshot.rings.count, 2)
        XCTAssertEqual(snapshot.rings.first?.id, "certificate")
    }

    func testExpiringSoonCertificateIsAWarning() {
        let snapshot = CertificateHealthSnapshot.make(
            certificate: certificate(notAfter: now.addingTimeInterval(86_400 * 3), daysRemaining: 3),
            profile: nil,
            revocation: .good,
            now: now
        )
        XCTAssertEqual(snapshot.state, .warning)
    }

    func testExpiredProfileIsCritical() {
        let snapshot = CertificateHealthSnapshot.make(
            certificate: certificate(notAfter: now.addingTimeInterval(86_400 * 300), daysRemaining: 300),
            profile: profile(daysRemaining: -2, expired: true),
            revocation: .good,
            now: now
        )
        XCTAssertEqual(snapshot.state, .critical)
    }

    func testRevokedOverridesEverythingElse() {
        let snapshot = CertificateHealthSnapshot.make(
            certificate: certificate(notAfter: now.addingTimeInterval(86_400 * 300), daysRemaining: 300),
            profile: profile(daysRemaining: 90),
            revocation: .revoked,
            now: now
        )
        XCTAssertEqual(snapshot.state, .critical)
        XCTAssertEqual(snapshot.headline, "Revoked")
    }

    func testUncheckedRevocationIsNotHealthy() {
        let snapshot = CertificateHealthSnapshot.make(
            certificate: certificate(notAfter: now.addingTimeInterval(86_400 * 300), daysRemaining: 300),
            profile: nil,
            revocation: .unchecked,
            now: now
        )
        XCTAssertNotEqual(snapshot.state, .healthy)
    }

    func testFractionClampsToTheValidityWindow() {
        XCTAssertEqual(
            CertificateHealthSnapshot.fraction(
                from: now.addingTimeInterval(-50),
                to: now.addingTimeInterval(50),
                now: now
            ),
            0.5,
            accuracy: 0.0001
        )
        XCTAssertEqual(
            CertificateHealthSnapshot.fraction(
                from: now.addingTimeInterval(-100),
                to: now.addingTimeInterval(-50),
                now: now
            ),
            0
        )
        XCTAssertEqual(
            CertificateHealthSnapshot.fraction(from: nil, to: now.addingTimeInterval(10), now: now),
            1
        )
    }
}
