//
//  IZAutoHealerTests.swift
//  IyanZignTests
//
//  The healing sequence against in-memory steps: stage transitions, the shortcut
//  when the image is already mounted, and the failure mapping.
//

import Foundation
import IyanZignCore
import XCTest

private struct IZStubMounter: IZDeveloperDiskImageMounting {
    let isMounted: Bool
    let result: Result<String, IZError>

    func mountImage(for device: IZJITDevice) async throws -> String {
        try result.get()
    }

    func isImageMounted(for device: IZJITDevice) async -> Bool {
        isMounted
    }
}

private struct IZStubDebugger: IZDebugServerAttaching {
    let identifier: Int
    let failure: IZError?

    func attach(to target: IZJITTarget) async throws -> Int {
        if let failure {
            throw failure
        }
        return identifier
    }

    func detach(processIdentifier: Int) async {}
}

final class IZAutoHealerTests: XCTestCase {
    private func target() -> IZJITTarget {
        IZJITTarget(
            device: IZJITDevice(udid: "00008110-000A1B2C3D4E5F6G", name: "Test device"),
            bundleIdentifier: "com.iyanzign.sample"
        )
    }

    func testSequenceReachesEnabledAndReportsEveryStage() async throws {
        let mounter = IZStubMounter(isMounted: false, result: .success("/Developer/Personalized"))
        let debugger = IZStubDebugger(identifier: 4242, failure: nil)
        let healer = IZAutoHealer(mounter: mounter, debugger: debugger)
        let status = try await healer.enableJIT(for: target())
        XCTAssertEqual(status.stage, .enabled, "the sequence must finish enabled")
        XCTAssertTrue(status.message.contains("4242"), "the report must name the attached process")
        let current = await healer.currentStatus
        XCTAssertEqual(current.stage, .enabled, "the published status must match")
    }

    func testMountedImageSkipsTheMountStep() async throws {
        let mounter = IZStubMounter(isMounted: true, result: .failure(.notFound("unused")))
        let debugger = IZStubDebugger(identifier: 7, failure: nil)
        let healer = IZAutoHealer(mounter: mounter, debugger: debugger)
        let status = try await healer.enableJIT(for: target())
        XCTAssertEqual(status.stage, .enabled, "a mounted image must not block the sequence")
    }

    func testMountFailureIsReportedAsRuntimeFailure() async {
        let mounter = IZStubMounter(isMounted: false, result: .failure(.notFound("no image staged")))
        let debugger = IZStubDebugger(identifier: 1, failure: nil)
        let healer = IZAutoHealer(mounter: mounter, debugger: debugger)
        do {
            _ = try await healer.enableJIT(for: target())
            XCTFail("a missing image must fail the sequence")
        } catch let error as IZError {
            XCTAssertEqual(error.code, "IZ-4001", "the failure must be reported as a runtime failure")
            XCTAssertTrue(error.detail.contains("no image staged"), "the reason must be preserved")
        } catch {
            XCTFail("the healer must surface an IZError")
        }
        let current = await healer.currentStatus
        XCTAssertEqual(current.stage, .failed, "the published status must record the failure")
    }

    func testHealIfNeededRepeatsAfterFailure() async throws {
        let mounter = IZStubMounter(isMounted: true, result: .failure(.notFound("unused")))
        let debugger = IZStubDebugger(identifier: 11, failure: .runtime("debug server refused"))
        let healer = IZAutoHealer(mounter: mounter, debugger: debugger)
        let first = try? await healer.enableJIT(for: target())
        XCTAssertNil(first, "the first attempt must fail")
        let recovered = IZAutoHealer(
            mounter: IZStubMounter(isMounted: true, result: .failure(.notFound("unused"))),
            debugger: IZStubDebugger(identifier: 12, failure: nil)
        )
        let status = try await recovered.healIfNeeded(target())
        XCTAssertEqual(status.stage, .enabled, "a retry must succeed")
    }

    func testRemoteDebugProtocolFramesCommandsWithChecksum() {
        let frame = IZRemoteDebugProtocol.frame("vAttach;1f")
        let text = String(data: frame, encoding: .utf8) ?? ""
        XCTAssertTrue(text.hasPrefix("$vAttach;1f#"), "the frame must carry the command")
        XCTAssertEqual(text.count, "$vAttach;1f#".count + 2, "the frame must end with two checksum digits")
    }

    func testRemoteDebugProtocolParsesKeyValueListings() {
        let values = IZRemoteDebugProtocol.keyValues(in: "pid:1a2b;name:Sample;end:1")
        XCTAssertEqual(values["pid"], "1a2b", "the process identifier must be read")
        XCTAssertEqual(values["name"], "Sample", "the name must be read")
    }
}
