//
//  IZArchive.swift
//  IyanZignCore
//
//  ZIP reader and writer for application packages. Inflate and deflate come from
//  the system compression library in its raw RFC 1951 mode, which is exactly what
//  the ZIP container stores. Permissions and symbolic links are preserved because
//  a package whose main executable is not executable installs and then fails.
//

import Compression
import Foundation

/// One entry in a ZIP container.
public struct IZArchiveEntry: Sendable, Equatable {
    /// Path inside the archive, always using forward slashes.
    public let path: String
    /// Compression method: 0 stored, 8 deflated.
    public let method: UInt16
    /// Uncompressed length.
    public let uncompressedSize: Int
    /// Compressed length.
    public let compressedSize: Int
    /// CRC-32 of the uncompressed payload.
    public let checksum: UInt32
    /// Unix mode from the central directory.
    public let mode: UInt16
    /// Offset of the local header.
    public let localHeaderOffset: Int

    /// Whether the entry describes a directory.
    public var isDirectory: Bool {
        path.hasSuffix("/")
    }

    /// Whether the entry describes a symbolic link.
    public var isSymbolicLink: Bool {
        mode & 0xF000 == 0xA000
    }
}

/// ZIP container support for application packages.
public enum IZArchive {
    static let endOfCentralDirectory: UInt32 = 0x0605_4B50
    static let centralDirectoryEntry: UInt32 = 0x0201_4B50
    static let localFileHeader: UInt32 = 0x0403_4B50
    static let zip64EndOfCentralDirectory: UInt32 = 0x0606_4B50
    static let zip64Locator: UInt32 = 0x0706_4B50
    static let zip64ExtraField: UInt16 = 0x0001
    static let zip64Sentinel32 = UInt32(0xFFFF_FFFF)
    static let zip64Sentinel16 = UInt16(0xFFFF)
    static let stored: UInt16 = 0
    static let deflated: UInt16 = 8

    // MARK: - Reading

    /// Every entry recorded in the central directory.
    public static func entries(in data: Data) throws -> [IZArchiveEntry] {
        let directoryRange = try centralDirectoryRange(in: data)
        var reader = IZBinaryReader(data: data)
        try reader.seek(to: directoryRange.offset)
        var entries: [IZArchiveEntry] = []
        for _ in 0..<directoryRange.count {
            guard let entry = try readDirectoryEntry(&reader) else {
                throw IZError.signing("central directory is truncated")
            }
            entries.append(entry)
        }
        return entries
    }

    /// Extract one entry payload.
    public static func extract(_ entry: IZArchiveEntry, from data: Data) throws -> Data {
        var reader = IZBinaryReader(data: data)
        try reader.seek(to: entry.localHeaderOffset)
        let signature = try reader.readUInt32LittleEndian()
        guard signature == localFileHeader else {
            throw IZError.signing("entry \(entry.path) has no local header")
        }
        _ = try reader.readUInt16LittleEndian()
        _ = try reader.readUInt16LittleEndian()
        let method = try reader.readUInt16LittleEndian()
        _ = try reader.readUInt16LittleEndian()
        _ = try reader.readUInt16LittleEndian()
        _ = try reader.readUInt32LittleEndian()
        _ = try reader.readUInt32LittleEndian()
        _ = try reader.readUInt32LittleEndian()
        let nameLength = Int(try reader.readUInt16LittleEndian())
        let extraLength = Int(try reader.readUInt16LittleEndian())
        try reader.skip(nameLength + extraLength)
        // A directory carries no bytes of its own, and a data descriptor
        // leaves the local header sizes at zero. The central directory is the
        // only authoritative record of length, so the payload is always read
        // with the size `entries(in:)` resolved.
        guard !entry.isDirectory else {
            return Data()
        }
        let payload = try reader.readData(entry.compressedSize)
        switch method {
        case stored:
            guard payload.count == entry.uncompressedSize else {
                throw IZError.signing("entry \(entry.path) is truncated")
            }
            return payload
        case deflated:
            return try inflate(payload, expected: entry.uncompressedSize)
        default:
            throw IZError.signing("entry \(entry.path) uses unsupported compression \(method)")
        }
    }

    /// Unpack a container into `directory`.
    public static func extractAll(_ data: Data, to directory: URL) throws {
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true)
        for entry in try entries(in: data) {
            let destination = try safeURL(for: entry.path, in: directory)
            if entry.isDirectory {
                try manager.createDirectory(at: destination, withIntermediateDirectories: true)
                continue
            }
            try manager.createDirectory(
                at: destination.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let payload = try extract(entry, from: data)
            if entry.isSymbolicLink {
                guard let target = String(data: payload, encoding: .utf8) else {
                    throw IZError.signing("symbolic link \(entry.path) has no target")
                }
                try? manager.removeItem(at: destination)
                try manager.createSymbolicLink(atPath: destination.path, withDestinationPath: target)
            } else {
                try payload.write(to: destination, options: .atomic)
                if entry.mode & 0o777 != 0 {
                    try manager.setAttributes(
                        [.posixPermissions: NSNumber(value: entry.mode & 0o777)],
                        ofItemAtPath: destination.path
                    )
                }
            }
        }
    }

    // MARK: - Writing

    /// Archive a directory, preserving permissions and symbolic links.
    public static func archive(directoryAt root: URL) throws -> Data {
        let manager = FileManager.default
        var files = try contents(of: root, manager: manager)
        files.sort { $0.path < $1.path }
        var writer = IZBinaryWriter()
        var directoryWriter = IZBinaryWriter()
        var entryCount = 0
        let rootPrefix = root.standardizedFileURL.path
        for file in files {
            let descriptor = try describe(file, rootPrefix: rootPrefix, manager: manager)
            let offset = writer.count
            writeLocal(descriptor, into: &writer)
            writeCentral(descriptor, into: &directoryWriter, offset: offset)
            entryCount += 1
        }
        var output = writer.data
        let directoryOffset = output.count
        output.append(directoryWriter.data)
        let needsZip64 = entryCount > Int(UInt16.max)
            || directoryWriter.count > Int(UInt32.max)
            || directoryOffset > Int(UInt32.max)
        var trailer = IZBinaryWriter()
        if needsZip64 {
            let zip64Offset = output.count
            trailer.appendLittleEndian(zip64EndOfCentralDirectory)
            trailer.appendLittleEndian(UInt64(44))
            trailer.appendLittleEndian(UInt16(45))
            trailer.appendLittleEndian(UInt16(45))
            trailer.appendLittleEndian(UInt32(0))
            trailer.appendLittleEndian(UInt32(0))
            trailer.appendLittleEndian(UInt64(entryCount))
            trailer.appendLittleEndian(UInt64(entryCount))
            trailer.appendLittleEndian(UInt64(directoryWriter.count))
            trailer.appendLittleEndian(UInt64(directoryOffset))
            trailer.appendLittleEndian(zip64Locator)
            trailer.appendLittleEndian(UInt32(0))
            trailer.appendLittleEndian(UInt64(zip64Offset))
            trailer.appendLittleEndian(UInt32(1))
        }
        trailer.appendLittleEndian(endOfCentralDirectory)
        trailer.appendLittleEndian(UInt16(0))
        trailer.appendLittleEndian(UInt16(0))
        trailer.appendLittleEndian(needsZip64 ? zip64Sentinel16 : UInt16(entryCount))
        trailer.appendLittleEndian(needsZip64 ? zip64Sentinel16 : UInt16(entryCount))
        trailer.appendLittleEndian(needsZip64 ? zip64Sentinel32 : UInt32(directoryWriter.count))
        trailer.appendLittleEndian(needsZip64 ? zip64Sentinel32 : UInt32(directoryOffset))
        trailer.appendLittleEndian(UInt16(0))
        output.append(trailer.data)
        return output
    }

    private struct Descriptor {
        let name: Data
        let payload: Data
        let body: Data
        let method: UInt16
        let checksum: UInt32
        let mode: UInt16
    }

    private static func contents(of root: URL, manager: FileManager) throws -> [URL] {
        guard let enumerator = manager.enumerator(
            at: root,
            includingPropertiesForKeys: [.isDirectoryKey, .isSymbolicLinkKey],
            options: [],
            errorHandler: nil
        ) else {
            throw IZError.io("directory \(root.lastPathComponent) could not be enumerated")
        }
        var files: [URL] = []
        while let child = enumerator.nextObject() as? URL {
            files.append(child)
        }
        return files
    }

    private static func describe(_ file: URL, rootPrefix: String, manager: FileManager) throws -> Descriptor {
        let values = try file.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let isDirectory = values.isDirectory ?? false
        let isLink = values.isSymbolicLink ?? false
        let relative = file.standardizedFileURL.path.replacingOccurrences(of: rootPrefix, with: "")
        let path = relative.hasPrefix("/") ? String(relative.dropFirst()) : relative
        let payload: Data
        if isDirectory {
            payload = Data()
        } else if isLink {
            payload = Data(try manager.destinationOfSymbolicLink(atPath: file.path).utf8)
        } else {
            payload = try Data(contentsOf: file)
        }
        let compressed = isDirectory ? payload : compress(payload)
        let useDeflate = !isDirectory && compressed.count < payload.count
        return Descriptor(
            name: Data((isDirectory ? "\(path)/" : path).utf8),
            payload: payload,
            body: useDeflate ? compressed : payload,
            method: useDeflate ? deflated : stored,
            checksum: isDirectory ? 0 : crc32(payload),
            mode: try mode(of: file, isDirectory: isDirectory, isLink: isLink, manager: manager)
        )
    }

    private static func mode(of file: URL, isDirectory: Bool, isLink: Bool, manager: FileManager) throws -> UInt16 {
        if isLink {
            return 0o120777
        }
        if isDirectory {
            return 0o040755
        }
        let attributes = try manager.attributesOfItem(atPath: file.path)
        let permissions = (attributes[.posixPermissions] as? NSNumber)?.uint16Value ?? 0o644
        return 0o100000 | (permissions & 0o777)
    }

    private static func writeLocal(_ descriptor: Descriptor, into writer: inout IZBinaryWriter) {
        let needsZip64 = descriptor.body.count > Int(UInt32.max)
            || descriptor.payload.count > Int(UInt32.max)
        // The local header always carries the real sizes. An entry above four
        // gigabytes marks the field with the ZIP64 sentinel, and the extraction
        // level stays at 20 because no extra field is written beside it.
        let extra = IZBinaryWriter()
        writer.appendLittleEndian(localFileHeader)
        writer.appendLittleEndian(UInt16(20))
        writer.appendLittleEndian(UInt16(0x0800))
        writer.appendLittleEndian(descriptor.method)
        writer.appendLittleEndian(UInt16(0))
        writer.appendLittleEndian(UInt16(0x21))
        writer.appendLittleEndian(descriptor.checksum)
        writer.appendLittleEndian(needsZip64 ? zip64Sentinel32 : UInt32(descriptor.body.count))
        writer.appendLittleEndian(needsZip64 ? zip64Sentinel32 : UInt32(descriptor.payload.count))
        writer.appendLittleEndian(UInt16(descriptor.name.count))
        writer.appendLittleEndian(UInt16(extra.count))
        writer.append(descriptor.name)
        writer.append(extra.data)
        writer.append(descriptor.body)
    }

    private static func writeCentral(_ descriptor: Descriptor, into writer: inout IZBinaryWriter, offset: Int) {
        let needsUncompressed = descriptor.payload.count > Int(UInt32.max)
        let needsCompressed = descriptor.body.count > Int(UInt32.max)
        let needsOffset = offset > Int(UInt32.max)
        let versionNeeded: UInt16 = needsUncompressed || needsCompressed || needsOffset ? 45 : 20
        // The extra field lists only the values the sentinels replaced, in the
        // order the format defines: length, compressed length, then offset.
        var extra = IZBinaryWriter()
        if versionNeeded == 45 {
            var body = IZBinaryWriter()
            if needsUncompressed {
                body.appendLittleEndian(UInt64(descriptor.payload.count))
            }
            if needsCompressed {
                body.appendLittleEndian(UInt64(descriptor.body.count))
            }
            if needsOffset {
                body.appendLittleEndian(UInt64(offset))
            }
            extra.appendLittleEndian(zip64ExtraField)
            extra.appendLittleEndian(UInt16(body.count))
            extra.append(body.data)
        }
        writer.appendLittleEndian(centralDirectoryEntry)
        writer.appendLittleEndian(UInt16(0x031E))
        writer.appendLittleEndian(versionNeeded)
        writer.appendLittleEndian(UInt16(0x0800))
        writer.appendLittleEndian(descriptor.method)
        writer.appendLittleEndian(UInt16(0))
        writer.appendLittleEndian(UInt16(0x21))
        writer.appendLittleEndian(descriptor.checksum)
        writer.appendLittleEndian(needsCompressed ? zip64Sentinel32 : UInt32(descriptor.body.count))
        writer.appendLittleEndian(needsUncompressed ? zip64Sentinel32 : UInt32(descriptor.payload.count))
        writer.appendLittleEndian(UInt16(descriptor.name.count))
        writer.appendLittleEndian(UInt16(extra.count))
        writer.appendLittleEndian(UInt16(0))
        writer.appendLittleEndian(UInt16(0))
        writer.appendLittleEndian(UInt16(0))
        writer.appendLittleEndian(UInt32(descriptor.mode) << 16)
        writer.appendLittleEndian(needsOffset ? zip64Sentinel32 : UInt32(offset))
        writer.append(descriptor.name)
        writer.append(extra.data)
    }

}
