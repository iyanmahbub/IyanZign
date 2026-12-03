//
//  IZReleaseChannelTests.swift
//  IyanZignTests
//
//  Release-channel membership and semantic version ordering.
//

import XCTest
@testable import IyanZignCore

final class IZReleaseChannelTests: XCTestCase {
    func testStableAcceptsOnlyStableEntries() {
        XCTAssertTrue(IZReleaseChannel.stable.accepts("stable", version: "1.0.0"))
        XCTAssertFalse(IZReleaseChannel.stable.accepts("beta", version: "1.0.0-beta.1"))
        XCTAssertFalse(IZReleaseChannel.stable.accepts("rc", version: "1.0.0-rc.1"))
    }

    func testBetaIncludesReleaseCandidatesAndStable() {
        XCTAssertTrue(IZReleaseChannel.beta.accepts("beta", version: "1.0.0-beta.2"))
        XCTAssertTrue(IZReleaseChannel.beta.accepts("rc", version: "1.0.0-rc.1"))
        XCTAssertTrue(IZReleaseChannel.beta.accepts("stable", version: "1.0.0"))
        XCTAssertFalse(IZReleaseChannel.beta.accepts("nightly", version: "1.0.0-nightly.4"))
    }

    func testSemanticOrderingAcrossTheReleaseTrain() {
        let versions = [
            "1.0.0-beta.1",
            "1.0.0-beta.2",
            "1.0.0-rc.1",
            "1.0.0",
            "1.0.1",
            "1.1.0",
        ].compactMap(IZSemanticVersion.init)
        XCTAssertEqual(versions, versions.sorted())
        XCTAssertEqual(versions.first, IZSemanticVersion("1.0.0-beta.1"))
        guard let beta = IZSemanticVersion("1.0.0-beta.9"),
              let stable = IZSemanticVersion("1.0.0") else {
            return XCTFail("semantic versions must parse")
        }
        XCTAssertLessThan(beta, stable)
    }

    func testBuildMetadataDoesNotChangeOrdering() {
        XCTAssertEqual(IZSemanticVersion("1.2.3+build.7"), IZSemanticVersion("1.2.3+build.8"))
    }
}
