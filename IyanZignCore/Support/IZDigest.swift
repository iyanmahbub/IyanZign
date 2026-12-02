//
//  IZDigest.swift
//  IyanZignCore
//
//  Digest primitives for code signing. Apple code directories support SHA-256
//  and SHA-384; both are exposed through one enum so the signer can build a
//  matching code directory without branching at every call site.
//

import CryptoKit
import Foundation

/// Hashing algorithms permitted inside an Apple code signature.
public enum IZDigest {
    /// Algorithms accepted by the code directory and by CMS signature fields.
    public enum Algorithm: String, Sendable, CaseIterable {
        case sha256
        case sha384

        /// Digest length in bytes.
        public var length: Int {
            switch self {
            case .sha256: return 32
            case .sha384: return 48
            }
        }

        /// Value written into the code directory `hashType` field.
        public var codeDirectoryHashType: UInt8 {
            switch self {
            case .sha256: return 2
            case .sha384: return 3
            }
        }

        /// Object identifier of the digest, used inside CMS attributes.
        public var objectIdentifier: String {
            switch self {
            case .sha256: return "2.16.840.1.101.3.4.2.1"
            case .sha384: return "2.16.840.1.101.3.4.2.2"
            }
        }

        /// Human-readable name used in reports and logs.
        public var displayName: String {
            switch self {
            case .sha256: return "SHA-256"
            case .sha384: return "SHA-384"
            }
        }
    }

    /// Hash a buffer with the requested algorithm.
    public static func hash(_ data: Data, algorithm: Algorithm) -> Data {
        switch algorithm {
        case .sha256:
            return Data(SHA256.hash(data: data))
        case .sha384:
            return Data(SHA384.hash(data: data))
        }
    }

    /// Lowercase hexadecimal representation of a buffer.
    public static func hexadecimal(_ data: Data) -> String {
        data.izzHex
    }

    /// Constant-time comparison, used for every digest check.
    public static func equals(_ lhs: Data, _ rhs: Data) -> Bool {
        guard lhs.count == rhs.count else { return false }
        var difference: UInt8 = 0
        for index in lhs.indices {
            difference |= lhs[index] ^ rhs[index]
        }
        return difference == 0
    }

    /// A digest of an empty buffer, used for the reserved code directory slots.
    public static func zeroDigest(algorithm: Algorithm) -> Data {
        Data(repeating: 0, count: algorithm.length)
    }
}
