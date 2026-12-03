//
//  IZDER.swift
//  IyanZignCore
//
//  Minimal distinguished encoding rules (DER) support. The signer builds CMS
//  SignedData and OCSP requests by hand, so it needs an encoder that emits
//  canonical lengths; the certificate and OCSP readers need a decoder that
//  rejects indefinite lengths and truncated content.
//

import Foundation

/// One decoded DER element.
public struct IZDERNode: Sendable, Equatable {
    /// Identifier octet, including the class and constructed bits.
    public let tag: UInt8
    /// Content octets, exactly as they appeared on the wire.
    public let content: Data

    public init(tag: UInt8, content: Data) {
        self.tag = tag
        self.content = content
    }

    /// Whether the element contains nested elements.
    public var isConstructed: Bool {
        tag & 0x20 != 0
    }

    /// Numeric tag within the tag class.
    public var tagNumber: UInt8 {
        tag & 0x1F
    }

    /// Whether the element belongs to the universal class.
    public var isUniversal: Bool {
        tag & 0xC0 == 0
    }

    /// Decode the content as a list of nested elements.
    public func children() throws -> [IZDERNode] {
        try IZDER.parse(content)
    }

    /// Decode the content as a two's-complement integer.
    public func integerValue() throws -> Int {
        guard !content.isEmpty else {
            throw IZError.protocolViolation("empty integer")
        }
        var value = 0
        for byte in content {
            value = value << 8 | Int(byte)
        }
        return value
    }

    /// Decode the content as UTF-8 text when possible.
    public func stringValue() -> String? {
        String(data: content, encoding: .utf8)
    }
}

/// Distinguished encoding rules encoder and decoder.
public enum IZDER {
    /// Universal class identifiers used by the engine.
    public enum Universal {
        public static let integer: UInt8 = 0x02
        public static let bitString: UInt8 = 0x03
        public static let octetString: UInt8 = 0x04
        public static let null: UInt8 = 0x05
        public static let objectIdentifier: UInt8 = 0x06
        public static let enumerated: UInt8 = 0x0A
        public static let utf8String: UInt8 = 0x0C
        public static let printableString: UInt8 = 0x13
        public static let generalizedTime: UInt8 = 0x18
        public static let sequence: UInt8 = 0x30
        public static let set: UInt8 = 0x31
    }

    // MARK: - Encoding

    /// Encode one element with the given identifier octet.
    public static func encode(tag: UInt8, content: Data) -> Data {
        var output = Data([tag])
        output.append(lengthBytes(content.count))
        output.append(content)
        return output
    }

    /// Encode a definite length.
    public static func lengthBytes(_ length: Int) -> Data {
        if length < 0x80 {
            return Data([UInt8(length & 0x7F)])
        }
        var value = length
        var octets: [UInt8] = []
        while value > 0 {
            octets.insert(UInt8(value & 0xFF), at: 0)
            value >>= 8
        }
        var output = Data([0x80 | UInt8(octets.count & 0x7F)])
        output.append(contentsOf: octets)
        return output
    }

    /// Concatenate encoded elements.
    public static func concatenate(_ elements: [Data]) -> Data {
        elements.reduce(into: Data()) { buffer, element in
            buffer.append(element)
        }
    }

    /// Encode a SEQUENCE of already-encoded elements.
    public static func sequence(_ elements: [Data]) -> Data {
        encode(tag: Universal.sequence, content: concatenate(elements))
    }

    /// Encode a SET OF already-encoded elements.
    public static func set(_ elements: [Data]) -> Data {
        encode(tag: Universal.set, content: concatenate(elements))
    }

    /// Encode a non-negative integer.
    public static func integer(_ value: Int) -> Data {
        guard value > 0 else {
            return encode(tag: Universal.integer, content: Data([0]))
        }
        var octets: [UInt8] = []
        var remaining = value
        while remaining > 0 {
            octets.insert(UInt8(remaining & 0xFF), at: 0)
            remaining >>= 8
        }
        if let first = octets.first, first & 0x80 != 0 {
            octets.insert(0, at: 0)
        }
        return encode(tag: Universal.integer, content: Data(octets))
    }

    /// Encode an enumerated value.
    public static func enumeratedValue(_ value: Int) -> Data {
        encode(tag: Universal.enumerated, content: integer(value).dropFirst(2))
    }

    /// Encode an object identifier from its dotted decimal form.
    public static func objectIdentifier(_ dotted: String) throws -> Data {
        let components = dotted.split(separator: ".").map(String.init)
        guard components.count >= 2,
              let first = UInt32(components[0]),
              let second = UInt32(components[1]),
              first <= 2,
              second < 40 || first == 2 else {
            throw IZError.invalidInput("malformed object identifier \(dotted)")
        }
        var octets: [UInt8] = []
        var head = first * 40 + second
        repeat {
            octets.insert(UInt8(head & 0x7F), at: 0)
            head >>= 7
        } while head > 0
        for index in 1..<octets.count {
            octets[index] |= 0x80
        }
        var output = Data(octets)
        for component in components.dropFirst(2) {
            guard let value = UInt64(component) else {
                throw IZError.invalidInput("malformed object identifier \(dotted)")
            }
            var arc = value
            var encoded: [UInt8] = []
            repeat {
                encoded.insert(UInt8(arc & 0x7F), at: 0)
                arc >>= 7
            } while arc > 0
            for index in 0..<(encoded.count - 1) {
                encoded[index] |= 0x80
            }
            output.append(contentsOf: encoded)
        }
        return encode(tag: Universal.objectIdentifier, content: output)
    }

    /// Encode an octet string.
    public static func octetString(_ data: Data) -> Data {
        encode(tag: Universal.octetString, content: data)
    }

    /// Encode a bit string with the requested number of unused trailing bits.
    public static func bitString(_ data: Data, unusedBits: UInt8 = 0) -> Data {
        var content = Data([unusedBits])
        content.append(data)
        return encode(tag: Universal.bitString, content: content)
    }

    /// Encode the NULL value.
    public static func null() -> Data {
        encode(tag: Universal.null, content: Data())
    }

    /// Encode a UTF-8 string.
    public static func utf8String(_ value: String) -> Data {
        encode(tag: Universal.utf8String, content: Data(value.utf8))
    }

    /// Encode a printable string.
    public static func printableString(_ value: String) -> Data {
        encode(tag: Universal.printableString, content: Data(value.utf8))
    }

    /// Encode a UTC timestamp in the generalized time form.
    public static func generalizedTime(_ date: Date) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyyMMddHHmmss'Z'"
        return encode(tag: Universal.generalizedTime, content: Data(formatter.string(from: date).utf8))
    }

    /// Decode a generalized time value, accepting fractional seconds.
    public static func generalizedTime(from content: Data) -> Date? {
        guard let text = String(data: content, encoding: .utf8) else {
            return nil
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        for format in ["yyyyMMddHHmmss'Z'", "yyyyMMddHHmmss.SSS'Z'", "yyyyMMddHHmmssZ"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: text) {
                return date
            }
        }
        return nil
    }

    /// Encode an explicit context-specific wrapper such as `[0] EXPLICIT`.
    public static func explicitContext(number: UInt8, element: Data) -> Data {
        encode(tag: 0xA0 | (number & 0x1F), content: element)
    }

    /// Encode an implicit context-specific element.
    public static func context(number: UInt8, constructed: Bool, content: Data) -> Data {
        var tag: UInt8 = 0x80 | (number & 0x1F)
        if constructed {
            tag |= 0x20
        }
        return encode(tag: tag, content: content)
    }

    // MARK: - Decoding

    /// Decode every element contained in a buffer.
    public static func parse(_ data: Data) throws -> [IZDERNode] {
        var nodes: [IZDERNode] = []
        var reader = IZBinaryReader(data: data)
        while reader.remaining > 0 {
            nodes.append(try parseElement(from: &reader))
        }
        return nodes
    }

    /// Decode exactly one element and reject trailing bytes.
    public static func parseSingle(_ data: Data) throws -> IZDERNode {
        var reader = IZBinaryReader(data: data)
        let node = try parseElement(from: &reader)
        guard reader.remaining == 0 else {
            throw IZError.protocolViolation("trailing bytes after DER element")
        }
        return node
    }

    private static func parseElement(from reader: inout IZBinaryReader) throws -> IZDERNode {
        let tag = try reader.readUInt8()
        guard tag & 0x1F != 0x1F else {
            throw IZError.protocolViolation("multi-byte DER tags are not supported")
        }
        let first = try reader.readUInt8()
        var length = Int(first)
        if first & 0x80 != 0 {
            let count = Int(first & 0x7F)
            guard count > 0, count <= 4 else {
                throw IZError.protocolViolation("indefinite or oversized DER length")
            }
            length = 0
            for _ in 0..<count {
                length = length << 8 | Int(try reader.readUInt8())
            }
        }
        let content = try reader.readData(length)
        return IZDERNode(tag: tag, content: content)
    }
}
