//
//  IZAppSignerTests.swift
//  IyanZignTests
//
//  The signing pass is exercised through its deterministic parts: the Mach-O
//  reader and writer, the code directory builder, the superblob assembler, the
//  archive container, and the provisioning profile parser. No test touches the
//  keychain, the network, or a real certificate.
//

import Foundation
import IyanZignCore
import XCTest

final class IZAppSignerTests: XCTestCase {
    func testSlicesAndSignatureSlotAreLocated() throws {
        let image = IZTestSupport.machO()
        let slices = try IZMachO.slices(in: image)
        XCTAssertEqual(slices.count, 1, "a thin image must report one slice")
        XCTAssertEqual(slices[0].cpuType, IZTestSupport.arm64, "the CPU type must be preserved")
        let slot = try unwrap(try IZMachO.signatureSlot(in: image), "the fixture must carry a signature command")
        XCTAssertEqual(slot.commandOffset, 256, "the signature command follows the two segments")
        XCTAssertEqual(slot.dataSize, 0, "the fixture declares no signature yet")
    }

    func testEmbeddingRewritesCommandAndGrowsLinkEdit() throws {
        let signature = Data(repeating: 0xAB, count: 96)
        let signed = try IZMachO.embedding(signature, in: IZTestSupport.machO())
        let slot = try unwrap(try IZMachO.signatureSlot(in: signed), "the rewritten image must keep its command")
        XCTAssertEqual(slot.dataSize, 96, "the command must describe the appended blob")
        XCTAssertEqual(slot.dataOffset % 16, 0, "the blob must start on a sixteen byte boundary")
        XCTAssertGreaterThan(signed.count, IZTestSupport.machO().count, "the image must grow")
    }

    func testSignatureCommandIsAddedAndFilledWhenAbsent() throws {
        let unsigned = IZTestSupport.machO(includingSignatureCommand: false)
        XCTAssertNil(
            try IZMachO.signatureSlot(in: unsigned),
            "the fixture must start without a signature command"
        )
        let prepared = try IZMachO.addingSignatureCommand(to: unsigned)
        let slot = try unwrap(
            try IZMachO.signatureSlot(in: prepared),
            "the command must be added into the header padding"
        )
        XCTAssertEqual(slot.dataSize, 0, "the new command must start empty")
        XCTAssertTrue(
            try IZMachO.hasPlaceholderSignature(in: prepared),
            "an empty command is a placeholder, not an existing signature"
        )
        let blob = Data(repeating: 0x5A, count: 48)
        let signed = try IZMachO.embedding(blob, in: prepared)
        let filled = try unwrap(try IZMachO.signatureSlot(in: signed), "the command must survive")
        XCTAssertEqual(filled.dataSize, blob.count, "the command must describe the blob")
        XCTAssertFalse(try IZMachO.hasPlaceholderSignature(in: signed), "a filled command is not a placeholder")
        XCTAssertEqual(
            try IZMachO.addingSignatureCommand(to: signed),
            signed,
            "adding a command twice must be harmless"
        )
    }

    func testLoadCommandInjectionKeepsSectionOffsets() throws {
        let library = "@executable_path/Frameworks/sample.dylib"
        let injected = try IZMachO.appending(loadDylib: library, to: IZTestSupport.machO())
        var reader = IZBinaryReader(data: injected)
        _ = try reader.readUInt32()
        _ = try reader.readUInt32()
        _ = try reader.readUInt32()
        _ = try reader.readUInt32()
        let commandCount = try reader.readUInt32()
        let commandBytes = try reader.readUInt32()
        XCTAssertEqual(commandCount, 4, "one load command must be added")
        let injectedBytes: Int = 24 + library.utf8.count + 1
        let alignedBytes: Int = (injectedBytes + 7) / 8 * 8
        XCTAssertEqual(
            commandBytes,
            240 + alignedBytes,
            "the command table must grow by the padded command size"
        )
        _ = try IZMachO.signatureSlot(in: injected)
    }

    func testWeakLibraryCommandCarriesTheRequiredDylibBit() throws {
        let image = IZTestSupport.machO()
        let strong = try IZMachO.appending(
            loadDylib: "@executable_path/Frameworks/sample.dylib",
            to: image
        )
        let weak = try IZMachO.appending(
            loadDylib: "@executable_path/Frameworks/sample.dylib",
            to: image,
            weak: true
        )
        XCTAssertEqual(try lastLoadCommand(in: strong), 0x0C, "a normal dependency is LC_LOAD_DYLIB")
        XCTAssertEqual(
            try lastLoadCommand(in: weak),
            0x8000_001F,
            "an optional dependency is LC_LOAD_WEAK_DYLIB with the LC_REQ_DYLD bit"
        )
    }

    /// Command value of the last load command, which is the one the injector wrote.
    private func lastLoadCommand(in image: Data) throws -> UInt32 {
        var reader = IZBinaryReader(data: image)
        _ = try reader.readUInt32()
        _ = try reader.readUInt32()
        _ = try reader.readUInt32()
        _ = try reader.readUInt32()
        let count = Int(try reader.readUInt32())
        _ = try reader.readUInt32()
        var offset = 32
        var last: UInt32 = 0
        for _ in 0..<count {
            try reader.seek(to: offset)
            let command = try reader.readUInt32()
            let size = Int(try reader.readUInt32())
            last = command
            offset += size
        }
        return last
    }

    func testCodeDirectoryIsDeterministicAndCoversEveryPage() throws {
        let slice = IZTestSupport.machO()
        let request = IZCodeDirectoryRequest(
            identifier: "com.iyanzign.sample",
            teamIdentifier: "ABCDE12345",
            algorithm: .sha256,
            pageSize: 4096,
            executableSegmentLength: slice.count,
            isMainExecutable: true
        )
        let first = try IZCodeDirectory.build(request, slice: slice, codeLimit: slice.count)
        let second = try IZCodeDirectory.build(request, slice: slice, codeLimit: slice.count)
        XCTAssertEqual(first, second, "identical input must produce an identical directory")
        let reader = IZBinaryReader(data: first)
        var header = reader
        XCTAssertEqual(try header.readUInt32(), IZCodeDirectory.directoryMagic, "the blob must start with the magic")
        XCTAssertEqual(Int(try header.readUInt32()), first.count, "the recorded length must match the blob")
        _ = try header.readUInt32()
        _ = try header.readUInt32()
        let hashOffset = Int(try header.readUInt32())
        _ = try header.readUInt32()
        let specialSlots = Int(try header.readUInt32())
        let codeSlots = Int(try header.readUInt32())
        let pages = (slice.count + 4095) / 4096
        XCTAssertEqual(codeSlots, pages, "one digest must be written per page")
        XCTAssertEqual(specialSlots, IZCodeDirectory.specialSlotCount, "the reserved slots must be present")
        XCTAssertEqual(hashOffset, first.count - pages * 32, "the hash area must sit at the end of the blob")
    }

    func testSuperBlobOffsetsPointAtTheirMembers() throws {
        let directory = Data(repeating: 0x01, count: 64)
        let entitlements = IZCodeDirectory.entitlements(Data("<plist/>".utf8))
        let superBlob = try IZCodeDirectory.superBlob([
            .codeDirectory: directory,
            .entitlements: entitlements
        ])
        var reader = IZBinaryReader(data: superBlob)
        XCTAssertEqual(
            try reader.readUInt32(),
            IZCodeDirectory.superBlobMagic,
            "the superblob must start with its magic"
        )
        XCTAssertEqual(Int(try reader.readUInt32()), superBlob.count, "the recorded length must match the blob")
        XCTAssertEqual(try reader.readUInt32(), 2, "two members must be indexed")
        let firstType = try reader.readUInt32()
        let firstOffset = Int(try reader.readUInt32())
        XCTAssertEqual(firstType, IZCodeDirectory.Slot.codeDirectory.rawValue, "the directory comes first")
        XCTAssertEqual(
            superBlob[firstOffset..<(firstOffset + 4)],
            directory.prefix(4),
            "the index must point at the directory"
        )
    }

    func testArchiveRoundTripPreservesContentAndMode() throws {
        let root = try IZTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("source")
        try FileManager.default.createDirectory(
            at: source.appendingPathComponent("Inner"),
            withIntermediateDirectories: true
        )
        let executable = source.appendingPathComponent("Inner/tool")
        try Data("#!/bin/sh\nexit 0\n".utf8).write(to: executable)
        try FileManager.default.setAttributes(
            [.posixPermissions: NSNumber(value: 0o755)],
            ofItemAtPath: executable.path
        )
        try FileManager.default.createSymbolicLink(
            atPath: source.appendingPathComponent("Inner/link").path,
            withDestinationPath: "tool"
        )
        let archive = try IZArchive.archive(directoryAt: source)
        let entries = try IZArchive.entries(in: archive)
        XCTAssertEqual(
            entries.filter { !$0.isDirectory }.count,
            2,
            "the executable and the symbolic link must be recorded"
        )
        let restored = root.appendingPathComponent("restored")
        try IZArchive.extractAll(archive, to: restored)
        let toolPath = restored.appendingPathComponent("Inner/tool").path
        let attributes = try FileManager.default.attributesOfItem(atPath: toolPath)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o755, "the mode must survive")
        let target = try FileManager.default.destinationOfSymbolicLink(
            atPath: restored.appendingPathComponent("Inner/link").path
        )
        XCTAssertEqual(target, "tool", "the symbolic link must survive")
    }

    func testProvisioningProfileParsesWrappedPropertyList() throws {
        let entitlements: [String: Any] = [
            "application-identifier": "ABCDE12345.com.iyanzign.sample",
            "get-task-allow": true
        ]
        let profile: [String: Any] = [
            "Name": "IyanZign Free",
            "UUID": "11111111-2222-3333-4444-555555555555",
            "TeamIdentifier": ["ABCDE12345"],
            "ExpirationDate": Date().addingTimeInterval(86_400),
            "Entitlements": entitlements,
            "DeveloperCertificates": [Data([0x01, 0x02])]
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: profile, format: .xml, options: 0)
        let encapsulated = IZDER.sequence([
            try IZDER.objectIdentifier("1.2.840.113549.1.7.1"),
            IZDER.explicitContext(number: 0, element: IZDER.octetString(plist))
        ])
        let signedData = IZDER.sequence([
            IZDER.integer(1),
            IZDER.set([]),
            encapsulated,
            IZDER.set([])
        ])
        let contentInfo = IZDER.sequence([
            try IZDER.objectIdentifier("1.2.840.113549.1.7.2"),
            IZDER.explicitContext(number: 0, element: signedData)
        ])
        let parsed = try IZProvisioningProfile(data: contentInfo)
        XCTAssertEqual(parsed.bundleIdentifier, "com.iyanzign.sample", "the team prefix must be stripped")
        XCTAssertEqual(parsed.teamIdentifier, "ABCDE12345", "the team must be read")
        XCTAssertTrue(parsed.covers(bundleIdentifier: "com.iyanzign.sample"), "the profile must cover its bundle")
        XCTAssertFalse(
            parsed.covers(bundleIdentifier: "com.iyanzign.other"),
            "the profile must not cover another bundle"
        )
        XCTAssertTrue(parsed.isValid(), "a profile that expires tomorrow is valid")
        XCTAssertTrue(parsed.allowsDebugging, "the debugging entitlement must be read")
        XCTAssertTrue(parsed.includes(certificate: Data([0x01, 0x02])), "the embedded certificate must match")
    }

    func testArchiveRoundTripRestoresNestedDirectories() throws {
        // Regression: the reader used to take a directory's payload from the
        // local header, where a directory stores zero bytes. Extraction then
        // created the folder but dropped the files below it, so a re-signed
        // package lost every nested resource. The central directory length is
        // authoritative and must be used instead.
        let root = try IZTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appendingPathComponent("Payload/Sample.app")
        try FileManager.default.createDirectory(
            at: source.appendingPathComponent("Base.lproj"),
            withIntermediateDirectories: true
        )
        let text = String(repeating: "nested resource \n", count: 40)
        try Data(text.utf8).write(to: source.appendingPathComponent("Base.lproj/Localizable.strings"))
        try Data("executable".utf8).write(to: source.appendingPathComponent("Sample"))
        let archive = try IZArchive.archive(directoryAt: root.appendingPathComponent("Payload"))
        let restored = root.appendingPathComponent("Restored")
        try IZArchive.extractAll(archive, to: restored)
        let restoredFile = restored.appendingPathComponent("Sample.app/Base.lproj/Localizable.strings")
        XCTAssertEqual(
            try String(contentsOf: restoredFile, encoding: .utf8),
            text,
            "a file below two directories must survive the round trip"
        )
    }

    func testCoreTrustExportProducesLoadablePackage() async throws {
        let root = try IZTestSupport.temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let package = try IZTestSupport.makePackage(in: root)
        let output = root.appendingPathComponent("signed.ipa")
        let engine = IZAppSigner()
        let report = try await engine.exportCoreTrust(package: package, output: output)
        XCTAssertEqual(report.bundleIdentifier, "com.iyanzign.sample", "the report must name the signed bundle")
        XCTAssertEqual(report.signedSlices, 1, "one architecture slice must be signed")
        XCTAssertEqual(report.teamIdentifier, "ad-hoc", "an ad-hoc export carries no team")
        XCTAssertEqual(report.revocation, .unchecked, "an ad-hoc export performs no responder check")
        let entries = try IZArchive.entries(in: try Data(contentsOf: output))
        XCTAssertTrue(
            entries.contains { $0.path.hasSuffix("Sample.app/Sample") },
            "the signed executable must be present"
        )
        let executable = try unwrap(
            entries.first { $0.path.hasSuffix("Sample.app/Sample") },
            "the signed executable must be listed"
        )
        let signed = try IZArchive.extract(executable, from: try Data(contentsOf: output))
        XCTAssertGreaterThan(signed.count, IZTestSupport.machO().count, "the signature must be embedded")
        let slot = try unwrap(try IZMachO.signatureSlot(in: signed), "the signed slice must keep its command")
        XCTAssertGreaterThan(slot.dataSize, 0, "the command must point at an embedded signature")
    }
}
