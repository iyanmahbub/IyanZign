//
//  IZTestSupport.swift
//  IyanZignTests
//
//  Fixtures shared by the test suite: a synthetic 64-bit Mach-O image with a code
//  signature command, a bundle on disk, and a package assembled from both. Every
//  fixture is built in a temporary directory and removed by the test that made it.
//

import Foundation
import IyanZignCore
import XCTest

enum IZTestSupport {
    /// CPU type of the synthetic image.
    static let arm64: UInt32 = 0x0100_000C
    /// Offset inside the synthetic image where the first section starts.
    static let textSectionOffset = 0x1000
    /// Offset inside the synthetic image where the link edit segment starts.
    static let linkEditOffset = 0x2000

    /// Build a thin 64-bit Mach-O image with `__TEXT`, `__LINKEDIT`, and a
    /// zero-length `LC_CODE_SIGNATURE` command.
    static func machO() -> Data {
        machO(includingSignatureCommand: true)
    }

    /// Build a thin 64-bit Mach-O image with `__TEXT` and `__LINKEDIT`. With
    /// `includingSignatureCommand` false the image carries no signature
    /// command at all, which is the shape an unsigned packer emits.
    static func machO(includingSignatureCommand: Bool) -> Data {
        var writer = IZBinaryWriter()
        writer.append(UInt32(0xFEED_FACF))
        writer.append(arm64)
        writer.append(UInt32(0))
        writer.append(UInt32(2))
        writer.append(UInt32(includingSignatureCommand ? 3 : 2))
        writer.append(UInt32(includingSignatureCommand ? 240 : 224))
        writer.append(UInt32(0))
        writer.append(UInt32(0))
        writer.append(
            segment(
                name: "__TEXT",
                vmAddress: 0x1_0000_0000,
                vmSize: 0x2000,
                fileOffset: 0,
                fileSize: 0x2000,
                sections: [Section(name: "__text", offset: UInt32(textSectionOffset), size: 0x100)]
            )
        )
        writer.append(
            segment(
                name: "__LINKEDIT",
                vmAddress: 0x1_0000_2000,
                vmSize: 0x1000,
                fileOffset: UInt64(linkEditOffset),
                fileSize: 0x100,
                sections: []
            )
        )
        if includingSignatureCommand {
            writer.append(UInt32(0x1D))
            writer.append(UInt32(16))
            writer.append(UInt32(0))
            writer.append(UInt32(0))
        }
        var image = writer.data
        image.append(Data(repeating: 0x90, count: textSectionOffset - image.count))
        image.append(Data(repeating: 0x11, count: 0x100))
        image.append(Data(repeating: 0, count: linkEditOffset + 0x100 - image.count))
        return image
    }

    /// Description of one section inside a synthetic segment.
    struct Section {
        let name: String
        let offset: UInt32
        let size: Int
    }

    /// Build a universal image from two slices.
    static func universal(_ slices: [(UInt32, Data)]) throws -> Data {
        var entries: [(slice: IZMachOSlice, data: Data)] = []
        for (index, slice) in slices.enumerated() {
            entries.append(
                (
                    IZMachOSlice(
                        offset: 0,
                        length: slice.1.count,
                        cpuType: slice.0,
                        cpuSubtype: UInt32(index)
                    ),
                    slice.1
                )
            )
        }
        return try IZMachO.universal(slices: entries)
    }

    /// Write a bundle with the given identifier and executable to `root`.
    @discardableResult
    static func makeBundle(
        in root: URL,
        name: String = "Sample",
        bundleIdentifier: String = "com.iyanzign.sample",
        executable: Data? = nil
    ) throws -> URL {
        let bundle = root.appendingPathComponent("\(name).app")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleIdentifier,
            "CFBundleExecutable": name,
            "CFBundleDisplayName": name,
            "CFBundleName": name,
            "CFBundleShortVersionString": "1.0",
            "CFBundleVersion": "1",
            "MinimumOSVersion": "17.0",
            "CFBundleURLTypes": [["CFBundleURLSchemes": ["sample"]]]
        ]
        let encoded = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try encoded.write(to: bundle.appendingPathComponent("Info.plist"))
        try (executable ?? machO()).write(to: bundle.appendingPathComponent(name))
        return bundle
    }

    /// Assemble a package from a freshly written bundle.
    static func makePackage(
        in root: URL,
        name: String = "Sample",
        bundleIdentifier: String = "com.iyanzign.sample"
    ) throws -> URL {
        let staging = root.appendingPathComponent("staging-\(UUID().uuidString)")
        let payload = staging.appendingPathComponent("Payload")
        try FileManager.default.createDirectory(at: payload, withIntermediateDirectories: true)
        _ = try makeBundle(in: payload, name: name, bundleIdentifier: bundleIdentifier)
        let archive = try IZArchive.archive(directoryAt: staging)
        let package = root.appendingPathComponent("\(name).ipa")
        try archive.write(to: package)
        return package
    }

    /// Create a unique temporary directory for one test.
    static func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("iyanzign-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: - Private

    private static func segment(
        name: String,
        vmAddress: UInt64,
        vmSize: UInt64,
        fileOffset: UInt64,
        fileSize: UInt64,
        sections: [Section]
    ) -> Data {
        var writer = IZBinaryWriter()
        writer.append(UInt32(0x19))
        writer.append(UInt32(72 + sections.count * 80))
        writer.append(fixedName(name))
        writer.append(vmAddress)
        writer.append(vmSize)
        writer.append(fileOffset)
        writer.append(fileSize)
        writer.append(UInt32(7))
        writer.append(UInt32(5))
        writer.append(UInt32(sections.count))
        writer.append(UInt32(0))
        for section in sections {
            writer.append(fixedName(section.name))
            writer.append(fixedName(name))
            writer.append(vmAddress + UInt64(section.offset))
            writer.append(UInt64(section.size))
            writer.append(section.offset)
            writer.append(UInt32(0))
            writer.append(UInt32(0))
            writer.append(UInt32(0))
            writer.append(UInt32(0x8000_0400))
            writer.append(UInt32(0))
            writer.append(UInt32(0))
            writer.append(UInt32(0))
        }
        return writer.data
    }

    private static func fixedName(_ value: String) -> Data {
        var bytes = Array(value.utf8.prefix(15))
        bytes.append(contentsOf: [UInt8](repeating: 0, count: 16 - bytes.count))
        return Data(bytes)
    }
}

/// Fetch a required value or fail the test with a readable message.
func unwrap<T>(_ value: T?, _ message: String, file: StaticString = #filePath, line: UInt = #line) throws -> T {
    guard let value else {
        XCTFail(message, file: file, line: line)
        throw IZError.notFound(message)
    }
    return value
}
