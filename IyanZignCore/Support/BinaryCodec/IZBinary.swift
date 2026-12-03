//
//  IZBinary.swift
//  IyanZignCore
//
//  Bounds-checked big-endian reader and writer. Every binary format the engine
//  touches (Mach-O, code signing superblobs, DER, OCSP, usbmuxd) is big-endian,
//  so one shared implementation keeps the parsing rules identical everywhere.
//

import Foundation

/// Sequential, bounds-checked big-endian reader over a byte buffer.
public struct IZBinaryReader: Sendable {
    private let bytes: [UInt8]
    private var offset: Int

    public init(data: Data) {
        self.bytes = [UInt8](data)
        self.offset = 0
    }

    public init(bytes: [UInt8]) {
        self.bytes = bytes
        self.offset = 0
    }

    /// Number of bytes that have not been consumed yet.
    public var remaining: Int {
        max(0, bytes.count - offset)
    }

    /// Current absolute position.
    public var position: Int {
        offset
    }

    /// Total length of the underlying buffer.
    public var count: Int {
        bytes.count
    }

    /// Move the cursor to an absolute position.
    public mutating func seek(to position: Int) throws {
        guard position >= 0, position <= bytes.count else {
            throw IZError.protocolViolation("seek \(position) outside 0...\(bytes.count)")
        }
        offset = position
    }

    /// Advance the cursor by a relative amount.
    public mutating func skip(_ length: Int) throws {
        guard length >= 0 else {
            throw IZError.protocolViolation("negative skip \(length)")
        }
        try seek(to: offset + length)
    }

    /// Read one unsigned byte.
    public mutating func readUInt8() throws -> UInt8 {
        guard remaining >= 1 else {
            throw IZError.protocolViolation("unexpected end of buffer at \(offset)")
        }
        defer { offset += 1 }
        return bytes[offset]
    }

    /// Read a 16-bit big-endian integer.
    public mutating func readUInt16() throws -> UInt16 {
        let raw = try readBytes(2)
        return UInt16(raw[0]) << 8 | UInt16(raw[1])
    }

    /// Read a 32-bit big-endian integer.
    public mutating func readUInt32() throws -> UInt32 {
        let raw = try readBytes(4)
        return UInt32(raw[0]) << 24 | UInt32(raw[1]) << 16 | UInt32(raw[2]) << 8 | UInt32(raw[3])
    }

    /// Read a 16-bit little-endian integer.
    ///
    /// The ZIP container is the one format the engine reads in little-endian
    /// order, so the reader exposes both orders instead of byte-swapping at
    /// every call site.
    public mutating func readUInt16LittleEndian() throws -> UInt16 {
        let raw = try readBytes(2)
        return UInt16(raw[1]) << 8 | UInt16(raw[0])
    }

    /// Read a 32-bit little-endian integer.
    public mutating func readUInt32LittleEndian() throws -> UInt32 {
        let raw = try readBytes(4)
        return UInt32(raw[3]) << 24 | UInt32(raw[2]) << 16 | UInt32(raw[1]) << 8 | UInt32(raw[0])
    }

    /// Read a 64-bit little-endian integer.
    public mutating func readUInt64LittleEndian() throws -> UInt64 {
        let low = UInt64(try readUInt32LittleEndian())
        let high = UInt64(try readUInt32LittleEndian())
        return high << 32 | low
    }

    /// Read a 64-bit big-endian integer.
    public mutating func readUInt64() throws -> UInt64 {
        let high = try readUInt32()
        let low = try readUInt32()
        return UInt64(high) << 32 | UInt64(low)
    }

    /// Read a fixed number of bytes.
    public mutating func readBytes(_ length: Int) throws -> [UInt8] {
        guard length >= 0, remaining >= length else {
            throw IZError.protocolViolation("read \(length) bytes with \(remaining) available")
        }
        let slice = Array(bytes[offset..<(offset + length)])
        offset += length
        return slice
    }

    /// Read a fixed number of bytes as `Data`.
    public mutating func readData(_ length: Int) throws -> Data {
        Data(try readBytes(length))
    }

    /// Read every byte that is still unread.
    public mutating func readRemaining() -> Data {
        let slice = Data(bytes[offset...])
        offset = bytes.count
        return slice
    }

    /// Read a NUL-terminated ASCII string of at most `limit` bytes.
    public mutating func readCString(limit: Int) throws -> String {
        let raw = try readBytes(limit)
        let text = raw.prefix { $0 != 0 }
        guard let string = String(bytes: text, encoding: .utf8) else {
            throw IZError.protocolViolation("string field is not valid UTF-8")
        }
        return string
    }
}

/// Appends big-endian values to a growing byte buffer.
public struct IZBinaryWriter: Sendable {
    private var storage: [UInt8] = []

    public init() {}

    /// Bytes written so far.
    public var data: Data {
        Data(storage)
    }

    /// Number of bytes written so far.
    public var count: Int {
        storage.count
    }

    /// Append raw bytes.
    public mutating func append(_ bytes: [UInt8]) {
        storage.append(contentsOf: bytes)
    }

    /// Append another buffer.
    public mutating func append(_ data: Data) {
        storage.append(contentsOf: data)
    }

    /// Append one byte.
    public mutating func append(_ value: UInt8) {
        storage.append(value)
    }

    /// Append a 16-bit big-endian integer.
    public mutating func append(_ value: UInt16) {
        storage.append(UInt8((value >> 8) & 0xFF))
        storage.append(UInt8(value & 0xFF))
    }

    /// Append a 32-bit big-endian integer.
    public mutating func append(_ value: UInt32) {
        storage.append(UInt8((value >> 24) & 0xFF))
        storage.append(UInt8((value >> 16) & 0xFF))
        storage.append(UInt8((value >> 8) & 0xFF))
        storage.append(UInt8(value & 0xFF))
    }

    /// Append a 16-bit little-endian integer.
    public mutating func appendLittleEndian(_ value: UInt16) {
        storage.append(UInt8(value & 0xFF))
        storage.append(UInt8((value >> 8) & 0xFF))
    }

    /// Append a 32-bit little-endian integer.
    public mutating func appendLittleEndian(_ value: UInt32) {
        storage.append(UInt8(value & 0xFF))
        storage.append(UInt8((value >> 8) & 0xFF))
        storage.append(UInt8((value >> 16) & 0xFF))
        storage.append(UInt8((value >> 24) & 0xFF))
    }

    /// Append a 64-bit big-endian integer.
    public mutating func append(_ value: UInt64) {
        append(UInt32((value >> 32) & 0xFFFF_FFFF))
        append(UInt32(value & 0xFFFF_FFFF))
    }

    /// Append a 64-bit little-endian integer.
    public mutating func appendLittleEndian(_ value: UInt64) {
        appendLittleEndian(UInt32(value & 0xFFFF_FFFF))
        appendLittleEndian(UInt32((value >> 32) & 0xFFFF_FFFF))
    }

    /// Overwrite four bytes at an absolute position.
    public mutating func replaceUInt32(_ value: UInt32, at position: Int) throws {
        guard position >= 0, position + 4 <= storage.count else {
            throw IZError.invalidInput("patch position \(position) is outside the buffer")
        }
        storage[position] = UInt8((value >> 24) & 0xFF)
        storage[position + 1] = UInt8((value >> 16) & 0xFF)
        storage[position + 2] = UInt8((value >> 8) & 0xFF)
        storage[position + 3] = UInt8(value & 0xFF)
    }

    /// Pad the buffer with zero bytes until it reaches `alignment`.
    public mutating func align(to alignment: Int) {
        guard alignment > 1 else { return }
        let remainder = storage.count % alignment
        if remainder != 0 {
            storage.append(contentsOf: repeatElement(0, count: alignment - remainder))
        }
    }
}

extension Data {
    /// Hex representation without separators, used for identifiers and digests.
    public var izzHex: String {
        map { String(format: "%02x", $0) }.joined()
    }

    /// A stable identifier derived from the bytes themselves.
    public var izzSlug: String {
        self.prefix(12).izzHex
    }
}
