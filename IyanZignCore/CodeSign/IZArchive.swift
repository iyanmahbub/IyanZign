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
    private static let endOfCentralDirectory: UInt32 = 0x0605_4B50
    private static let centralDirectoryEntry: UInt32 = 0x0201_4B50
    private static let localFileHeader: UInt32 = 0x0403_4B50
    private static let stored: UInt16 = 0
    private static let deflated: UInt16 = 8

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
        let payload = try reader.readData(entry.compressedSize)
        switch method {
        case stored:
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
        var trailer = IZBinaryWriter()
        trailer.appendLittleEndian(endOfCentralDirectory)
        trailer.appendLittleEndian(UInt16(0))
        trailer.appendLittleEndian(UInt16(0))
        trailer.appendLittleEndian(UInt16(entryCount))
        trailer.appendLittleEndian(UInt16(entryCount))
        trailer.appendLittleEndian(UInt32(directoryWriter.count))
        trailer.appendLittleEndian(UInt32(directoryOffset))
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
        writer.appendLittleEndian(localFileHeader)
        writer.appendLittleEndian(UInt16(20))
        writer.appendLittleEndian(UInt16(0x0800))
        writer.appendLittleEndian(descriptor.method)
        writer.appendLittleEndian(UInt16(0))
        writer.appendLittleEndian(UInt16(0x21))
        writer.appendLittleEndian(descriptor.checksum)
        writer.appendLittleEndian(UInt32(descriptor.body.count))
        writer.appendLittleEndian(UInt32(descriptor.payload.count))
        writer.appendLittleEndian(UInt16(descriptor.name.count))
        writer.appendLittleEndian(UInt16(0))
        writer.append(descriptor.name)
        writer.append(descriptor.body)
    }

    private static func writeCentral(_ descriptor: Descriptor, into writer: inout IZBinaryWriter, offset: Int) {
        writer.appendLittleEndian(centralDirectoryEntry)
        writer.appendLittleEndian(UInt16(0x031E))
        writer.appendLittleEndian(UInt16(20))
        writer.appendLittleEndian(UInt16(0x0800))
        writer.appendLittleEndian(descriptor.method)
        writer.appendLittleEndian(UInt16(0))
        writer.appendLittleEndian(UInt16(0x21))
        writer.appendLittleEndian(descriptor.checksum)
        writer.appendLittleEndian(UInt32(descriptor.body.count))
        writer.appendLittleEndian(UInt32(descriptor.payload.count))
        writer.appendLittleEndian(UInt16(descriptor.name.count))
        writer.appendLittleEndian(UInt16(0))
        writer.appendLittleEndian(UInt16(0))
        writer.appendLittleEndian(UInt16(0))
        writer.appendLittleEndian(UInt16(0))
        writer.appendLittleEndian(UInt32(descriptor.mode) << 16)
        writer.appendLittleEndian(UInt32(offset))
        writer.append(descriptor.name)
    }

    // MARK: - Helpers

    private static func centralDirectoryRange(in data: Data) throws -> (offset: Int, count: Int) {
        let minimumLength = 22
        guard data.count >= minimumLength else {
            throw IZError.signing("container is too small to be a ZIP archive")
        }
        let bytes = [UInt8](data)
        var search = bytes.count - minimumLength
        let earliest = max(0, bytes.count - minimumLength - 65_535)
        while search >= earliest {
            let candidate = UInt32(bytes[search]) | UInt32(bytes[search + 1]) << 8
                | UInt32(bytes[search + 2]) << 16 | UInt32(bytes[search + 3]) << 24
            if candidate == endOfCentralDirectory {
                var reader = IZBinaryReader(bytes: Array(bytes[search...]))
                _ = try reader.readUInt32LittleEndian()
                _ = try reader.readUInt16LittleEndian()
                _ = try reader.readUInt16LittleEndian()
                let count = Int(try reader.readUInt16LittleEndian())
                _ = try reader.readUInt16LittleEndian()
                let size = Int(try reader.readUInt32LittleEndian())
                let offset = Int(try reader.readUInt32LittleEndian())
                guard offset + size <= bytes.count else {
                    throw IZError.signing("central directory lies outside the container")
                }
                return (offset, count)
            }
            search -= 1
        }
        throw IZError.signing("container has no central directory record")
    }

    private static func readDirectoryEntry(_ reader: inout IZBinaryReader) throws -> IZArchiveEntry? {
        guard reader.remaining >= 46 else { return nil }
        let signature = try reader.readUInt32LittleEndian()
        guard signature == centralDirectoryEntry else { return nil }
        _ = try reader.readUInt16LittleEndian()
        _ = try reader.readUInt16LittleEndian()
        _ = try reader.readUInt16LittleEndian()
        let method = try reader.readUInt16LittleEndian()
        _ = try reader.readUInt16LittleEndian()
        _ = try reader.readUInt16LittleEndian()
        let checksum = try reader.readUInt32LittleEndian()
        let compressedSize = Int(try reader.readUInt32LittleEndian())
        let uncompressedSize = Int(try reader.readUInt32LittleEndian())
        let nameLength = Int(try reader.readUInt16LittleEndian())
        let extraLength = Int(try reader.readUInt16LittleEndian())
        let commentLength = Int(try reader.readUInt16LittleEndian())
        _ = try reader.readUInt16LittleEndian()
        _ = try reader.readUInt16LittleEndian()
        let attributes = try reader.readUInt32LittleEndian()
        let localOffset = Int(try reader.readUInt32LittleEndian())
        let name = try reader.readCString(limit: nameLength)
        try reader.skip(extraLength + commentLength)
        return IZArchiveEntry(
            path: name,
            method: method,
            uncompressedSize: uncompressedSize,
            compressedSize: compressedSize,
            checksum: checksum,
            mode: UInt16(truncatingIfNeeded: attributes >> 16),
            localHeaderOffset: localOffset
        )
    }

    private static func safeURL(for path: String, in directory: URL) throws -> URL {
        guard !path.hasPrefix("/"), !path.contains("..") else {
            throw IZError.signing("entry \(path) escapes the container root")
        }
        return directory.appendingPathComponent(path)
    }

    private static func compress(_ data: Data) -> Data {
        guard !data.isEmpty else { return Data() }
        let capacity = data.count + data.count / 2 + 64
        var output = Data(count: capacity)
        let written = output.withUnsafeMutableBytes { destination -> Int in
            guard let base = destination.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return data.withUnsafeBytes { source -> Int in
                guard let origin = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_encode_buffer(base, capacity, origin, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written > 0 else { return data }
        return output.prefix(written)
    }

    private static func inflate(_ data: Data, expected: Int) throws -> Data {
        guard !data.isEmpty else { return Data() }
        guard expected > 0 else { return Data() }
        var output = Data(count: expected)
        let written = output.withUnsafeMutableBytes { destination -> Int in
            guard let base = destination.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return data.withUnsafeBytes { source -> Int in
                guard let origin = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(base, expected, origin, data.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == expected else {
            throw IZError.signing("deflated entry expanded to \(written) bytes instead of \(expected)")
        }
        return output
    }

    /// CRC-32 as specified by the ZIP container.
    public static func crc32(_ data: Data) -> UInt32 {
        var table = [UInt32](repeating: 0, count: 256)
        for index in 0..<256 {
            var value = UInt32(index)
            for _ in 0..<8 {
                value = value & 1 == 1 ? 0xEDB8_8320 ^ (value >> 1) : value >> 1
            }
            table[index] = value
        }
        var crc: UInt32 = 0xFFFF_FFFF
        for byte in data {
            let index = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = table[index] ^ (crc >> 8)
        }
        return crc ^ 0xFFFF_FFFF
    }
}
