//
//  IZX509Certificate.swift
//  IyanZignCore
//
//  Certificate facts the signer needs and the system does not expose directly:
//  the team identifier carried in the organizational unit attribute, the serial
//  number in its hexadecimal form, and the validity window.
//

import Foundation
import Security

/// Minimal X.509 facts read from the certificate DER.
public struct IZX509Certificate: Sendable, Equatable {
    /// Subject common name.
    public let commonName: String
    /// Organizational unit, which Apple uses as the team identifier.
    public let organizationalUnit: String?
    /// Serial number rendered as uppercase hexadecimal.
    public let serialNumber: String
    /// Issuer name, encoded exactly as it appears in the certificate.
    public let issuerEncoded: Data
    /// Subject name, encoded exactly as it appears in the certificate.
    public let subjectEncoded: Data
    /// Subject public key bits, without the unused-bits octet.
    public let publicKeyBits: Data
    /// Serial number content octets, without the integer header.
    public let serialContent: Data
    /// Start of the validity window.
    public let notBefore: Date?
    /// End of the validity window.
    public let notAfter: Date?

    /// Whether the certificate is currently valid.
    public func isValid(at date: Date) -> Bool {
        if let notBefore, date < notBefore { return false }
        if let notAfter, date > notAfter { return false }
        return true
    }

    /// Parse a DER certificate.
    public init(der: Data) throws {
        let root = try IZDER.parseSingle(der)
        let certificate = try root.children()
        guard certificate.count >= 1 else {
            throw IZError.signing("certificate has no body")
        }
        let body = try certificate[0].children()
        guard !body.isEmpty else {
            throw IZError.signing("certificate body is empty")
        }
        var cursor = 0
        if body[cursor].tag == 0xA0 {
            cursor += 1
        }
        guard body.count > cursor + 5 else {
            throw IZError.signing("certificate body is truncated")
        }
        let serialBytes = body[cursor].content
        serialContent = serialBytes
        serialNumber = serialBytes.map { String(format: "%02X", $0) }.joined()
        cursor += 1
        // signature algorithm
        cursor += 1
        guard cursor < body.count else {
            throw IZError.signing("certificate issuer is missing")
        }
        issuerEncoded = body[cursor].serialized
        cursor += 1
        guard cursor + 2 < body.count else {
            throw IZError.signing("certificate subject is missing")
        }
        let validity = try body[cursor].children()
        cursor += 1
        if validity.count >= 2 {
            notBefore = IZX509Certificate.decode(time: validity[0])
            notAfter = IZX509Certificate.decode(time: validity[1])
        } else {
            notBefore = nil
            notAfter = nil
        }
        guard cursor + 1 < body.count else {
            throw IZError.signing("certificate subject is missing")
        }
        subjectEncoded = body[cursor].serialized
        let attributes = try IZX509Certificate.attributes(in: body[cursor])
        cursor += 1
        publicKeyBits = try IZX509Certificate.publicKeyBits(in: body[cursor])
        commonName = attributes["2.5.4.3"] ?? ""
        organizationalUnit = attributes["2.5.4.11"]
    }

    /// Read the certificate facts from a `SecCertificate`.
    public init(certificate: SecCertificate) throws {
        try self.init(der: Data(SecCertificateCopyData(certificate) as Data))
    }

    // MARK: - Private

    private static func attributes(in name: IZDERNode) throws -> [String: String] {
        var values: [String: String] = [:]
        for rdn in try IZDER.parse(name.content) {
            for pair in try IZDER.parse(rdn.content) {
                let pieces = try IZDER.parse(pair.content)
                guard pieces.count >= 2 else { continue }
                let identifier = try decodeObjectIdentifier(pieces[0].content)
                guard let text = pieces[1].stringValue() else { continue }
                values[identifier] = text
            }
        }
        return values
    }

    private static func publicKeyBits(in node: IZDERNode) throws -> Data {
        let pieces = try IZDER.parse(node.content)
        guard let bitString = pieces.last, bitString.tag & 0x1F == 0x03 else {
            throw IZError.signing("subject public key is missing")
        }
        return Data(bitString.content.dropFirst())
    }

    private static func decodeObjectIdentifier(_ content: Data) throws -> String {
        guard let first = content.first else {
            throw IZError.signing("empty object identifier")
        }
        var components: [Int] = [Int(first) / 40, Int(first) % 40]
        var value = 0
        for byte in content.dropFirst() {
            value = value << 7 | Int(byte & 0x7F)
            if byte & 0x80 == 0 {
                components.append(value)
                value = 0
            }
        }
        return components.map(String.init).joined(separator: ".")
    }

    private static func decode(time node: IZDERNode) -> Date? {
        guard let text = node.stringValue() else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        switch text.count {
        case 13:
            formatter.dateFormat = "yyMMddHHmmss'Z'"
        case 15:
            formatter.dateFormat = "yyyyMMddHHmmss'Z'"
        default:
            return nil
        }
        return formatter.date(from: text)
    }
}

extension IZDERNode {
    /// Re-encode the element, used when a child needs to be parsed again.
    var serialized: Data {
        IZDER.encode(tag: tag, content: content)
    }
}
