//
//  IZBackupManagerTests.swift
//  IyanZignTests
//
//  Encrypted archive behaviour: round trip, wrong password, tampering, and
//  container capture.
//

import Foundation
import IyanZignCore
import XCTest

final class IZBackupManagerTests: XCTestCase {
    func testExportAndImportRoundTrip() async throws {
        let root = try IZTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent("vault.izbackup")
        let manager = IZBackupManager()
        let item = IZBackupItem(kind: .credential, name: "account", payload: Data("secret".utf8))
        try await manager.export([item], deviceIdentifier: "device", password: "correct horse", to: archive)
        let restored = try await manager.restore(from: archive, password: "correct horse")
        XCTAssertEqual(restored.items.count, 1, "the archive must carry the item")
        XCTAssertEqual(restored.items[0].name, "account", "the name must survive")
        XCTAssertEqual(restored.items[0].payload, Data("secret".utf8), "the payload must survive")
        XCTAssertEqual(restored.deviceIdentifier, "device", "the device must survive")
        let data = try Data(contentsOf: archive)
        XCTAssertTrue(data.starts(with: IZBackupManager.magic), "the archive must carry the magic bytes")
        XCTAssertFalse(
            data.range(of: Data("secret".utf8)) != nil,
            "the payload must not appear in clear text"
        )
    }

    func testWrongPasswordIsRejected() async throws {
        let root = try IZTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent("vault.izbackup")
        let manager = IZBackupManager()
        try await manager.export(
            [IZBackupItem(kind: .feed, name: "feeds", payload: Data("[]".utf8))],
            deviceIdentifier: "device",
            password: "correct horse",
            to: archive
        )
        do {
            _ = try await manager.restore(from: archive, password: "wrong horse")
            XCTFail("a wrong password must fail")
        } catch let error as IZError {
            XCTAssertEqual(error.code, "IZ-2003", "the failure must be reported as authentication")
        }
    }

    func testTamperedHeaderIsRejected() async throws {
        let root = try IZTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let archive = root.appendingPathComponent("vault.izbackup")
        let manager = IZBackupManager()
        try await manager.export(
            [IZBackupItem(kind: .certificate, name: "identity", payload: Data([0x01, 0x02, 0x03]))],
            deviceIdentifier: "device",
            password: "correct horse",
            to: archive
        )
        var data = try Data(contentsOf: archive)
        let saltIndex = IZBackupManager.magic.count + 2 + 4 + 2
        data[saltIndex] ^= 0xFF
        try data.write(to: archive)
        do {
            _ = try await manager.restore(from: archive, password: "correct horse")
            XCTFail("a modified header must fail")
        } catch let error as IZError {
            XCTAssertEqual(error.code, "IZ-2003", "a header change must break authentication")
        }
    }

    func testContainerEntryRoundTrip() async throws {
        let root = try IZTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let container = root.appendingPathComponent("container")
        try FileManager.default.createDirectory(at: container, withIntermediateDirectories: true)
        try Data("state".utf8).write(to: container.appendingPathComponent("state.json"))
        let manager = IZBackupManager()
        let item = try await manager.containerItem(for: container, name: "Sample")
        XCTAssertEqual(item.kind, .container, "the entry must be a container")
        let restored = root.appendingPathComponent("restored")
        try await manager.restoreContainer(item, to: restored)
        let data = try Data(contentsOf: restored.appendingPathComponent("state.json"))
        XCTAssertEqual(data, Data("state".utf8), "the container must be restored")
    }

    func testSealerRejectsForeignFile() {
        XCTAssertThrowsError(try IZBackupSealer.open(Data("not an archive".utf8), password: "x")) { error in
            XCTAssertEqual((error as? IZError)?.code, "IZ-1001", "a foreign file must be rejected as input")
        }
    }
}
