//
//  IZArchiveHelpers.swift
//  IyanZignCore
//
//  Low-level helpers for the package archive reader and writer: central
//  directory location, ZIP64 extra fields, and the CRC-32 table.
//

import Foundation

extension IZArchive {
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
                let zip64 = count == Int(zip64Sentinel16)
                    || size == Int(zip64Sentinel32)
                    || offset == Int(zip64Sentinel32)
                if zip64 {
                    return try zip64CentralDirectory(
                        bytes: bytes,
                        endRecordStart: search
                    )
                }
                return (offset, count)
            }
            search -= 1
        }
        throw IZError.signing("container has no central directory record")
    }

    private static func zip64CentralDirectory(
        bytes: [UInt8],
        endRecordStart: Int
    ) throws -> (offset: Int, count: Int) {
        let locatorLength = 20
        guard endRecordStart >= locatorLength else {
            throw IZError.signing("ZIP64 locator is missing")
        }
        var cursor = endRecordStart - locatorLength
        let earliest = max(0, endRecordStart - locatorLength - 65_535)
        while cursor >= earliest {
            let candidate = UInt32(bytes[cursor]) | UInt32(bytes[cursor + 1]) << 8
                | UInt32(bytes[cursor + 2]) << 16 | UInt32(bytes[cursor + 3]) << 24
            if candidate == zip64Locator {
                var locator = IZBinaryReader(bytes: Array(bytes[(cursor + 4)..<(cursor + locatorLength)]))
                _ = try locator.readUInt32LittleEndian()
                let recordOffset = Int(try locator.readUInt64LittleEndian())
                _ = try locator.readUInt32LittleEndian()
                return try readZip64EndRecord(bytes: bytes, at: recordOffset)
            }
            cursor -= 1
        }
        throw IZError.signing("ZIP64 locator is missing before the central directory")
    }

    private static func readZip64EndRecord(
        bytes: [UInt8],
        at offset: Int
    ) throws -> (offset: Int, count: Int) {
        guard offset >= 0, offset + 56 <= bytes.count else {
            throw IZError.signing("ZIP64 central directory record lies outside the container")
        }
        var reader = IZBinaryReader(bytes: bytes)
        try reader.seek(to: offset)
        guard try reader.readUInt32LittleEndian() == zip64EndOfCentralDirectory else {
            throw IZError.signing("ZIP64 central directory record is invalid")
        }
        let recordSize = Int(try reader.readUInt64LittleEndian())
        guard recordSize >= 44, offset + 12 + recordSize <= bytes.count else {
            throw IZError.signing("ZIP64 central directory record is truncated")
        }
        _ = try reader.readUInt16LittleEndian()
        _ = try reader.readUInt16LittleEndian()
        _ = try reader.readUInt32LittleEndian()
        _ = try reader.readUInt32LittleEndian()
        _ = try reader.readUInt64LittleEndian()
        let count64 = try reader.readUInt64LittleEndian()
        let size64 = try reader.readUInt64LittleEndian()
        let offset64 = try reader.readUInt64LittleEndian()
        guard count64 <= UInt64(Int.max), size64 <= UInt64(Int.max), offset64 <= UInt64(Int.max) else {
            throw IZError.signing("ZIP64 central directory is too large to address")
        }
        let count = Int(count64)
        let size = Int(size64)
        let offset = Int(offset64)
        guard offset + size <= bytes.count else {
            throw IZError.signing("central directory lies outside the container")
        }
        return (offset, count)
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
        let extra = try reader.readData(extraLength)
        try reader.skip(commentLength)
        var resolvedSizes = (compressed: compressedSize, uncompressed: uncompressedSize)
        var resolvedOffset = localOffset
        if compressedSize == Int(zip64Sentinel32)
            || uncompressedSize == Int(zip64Sentinel32)
            || localOffset == Int(zip64Sentinel32) {
            let values = try zip64ExtendedValues(
                extra,
                uncompressed: uncompressedSize == Int(zip64Sentinel32),
                compressed: compressedSize == Int(zip64Sentinel32),
                localOffset: localOffset == Int(zip64Sentinel32)
            )
            if let value = values.uncompressed {
                resolvedSizes.uncompressed = value
            }
            if let value = values.compressed {
                resolvedSizes.compressed = value
            }
            if let value = values.localOffset {
                resolvedOffset = value
            }
        }
        return IZArchiveEntry(
            path: name,
            method: method,
            uncompressedSize: resolvedSizes.uncompressed,
            compressedSize: resolvedSizes.compressed,
            checksum: checksum,
            mode: UInt16(truncatingIfNeeded: attributes >> 16),
            localHeaderOffset: resolvedOffset
        )
    }

    private struct Zip64Values {
        var uncompressed: Int?
        var compressed: Int?
        var localOffset: Int?
    }

    private static func zip64ExtendedValues(
        _ extra: Data,
        uncompressed: Bool,
        compressed: Bool,
        localOffset: Bool
    ) throws -> Zip64Values {
        var reader = IZBinaryReader(data: extra)
        var result = Zip64Values()
        while reader.remaining >= 4 {
            let header = try reader.readUInt16LittleEndian()
            let length = Int(try reader.readUInt16LittleEndian())
            guard reader.remaining >= length else {
                throw IZError.signing("ZIP64 extra field is truncated")
            }
            let body = try reader.readData(length)
            guard header == zip64ExtraField else {
                continue
            }
            var values = IZBinaryReader(data: body)
            if uncompressed, values.remaining >= 8 {
                let value = try values.readUInt64LittleEndian()
                guard value <= UInt64(Int.max) else {
                    throw IZError.signing("ZIP64 entry is too large to address")
                }
                result.uncompressed = Int(value)
            }
            if compressed, values.remaining >= 8 {
                let value = try values.readUInt64LittleEndian()
                guard value <= UInt64(Int.max) else {
                    throw IZError.signing("ZIP64 entry is too large to address")
                }
                result.compressed = Int(value)
            }
            if localOffset, values.remaining >= 8 {
                let value = try values.readUInt64LittleEndian()
                guard value <= UInt64(Int.max) else {
                    throw IZError.signing("ZIP64 entry offset is too large to address")
                }
                result.localOffset = Int(value)
            }
            return result
        }
        return result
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
