//
//  IZSRPClient.swift
//  IyanZignCore
//
//  Secure Remote Password exchange for Apple account sign-in. The password is
//  never sent: the client proves it knows the verifier, then checks the server
//  proof before the session is trusted.
//

import CryptoKit
import Foundation
import Security

/// Client half of the 2048-bit SHA-256 password exchange.
struct IZSRPClient: Sendable {
    /// RFC 5054 2048-bit group.
    static let group = IZSRPInteger(
        hex: "AC6BDB41324A9A9BF166DE5E1389582FAF72B665"
            + "1987EE07FC3192943DB56050A37329CBB4A099ED8193E0757767"
            + "A13DD52312AB4B03310DCD7F48A9DA04FD50E8083969EDB767B0"
            + "CF6095179A163AB3661A05FBD5FAAAE82918A9962F0B93B855F9"
            + "7993EC975EEAA80D740ADBF4FF747359D041D5C33EA71D281E44"
            + "6B14773BCA97B43A23FB801676BD207A436C6481F1D2B9078717"
            + "461A5B9D32E688F87748544523B524B0D57D5EA77A2775D2ECFA"
            + "032CFBDBF52FB3786160279004E57AE6AF874E7303CE53299CCC"
            + "041C7BC308D82A5698F3A8D0C38271AE35F8E9DBFBB694B5C803"
            + "D89F7AE435DE236D525F54759B65E372FCD68EF20FA7111F9E4A"
            + "FF73"
    )
    static let generator = IZSRPInteger(2)
    static let width = 256

    private let secret: IZSRPInteger
    private let publicKey: IZSRPInteger

    init(secret: Data? = nil) {
        let bytes: Data
        if let secret, !secret.isEmpty {
            bytes = secret
        } else {
            var random = Data(count: 32)
            let status = random.withUnsafeMutableBytes { buffer -> Int32 in
                guard let base = buffer.baseAddress else {
                    return errSecParam
                }
                return SecRandomCopyBytes(kSecRandomDefault, buffer.count, base)
            }
            bytes = status == errSecSuccess ? random : Data(SHA256.hash(data: Data(UUID().uuidString.utf8)))
        }
        let a = IZSRPInteger(data: bytes)
        self.secret = a
        self.publicKey = IZSRPInteger.powerMod(base: Self.generator, exponent: a, modulus: Self.group)
    }

    /// Client public value as the base64 body of the first request.
    var publicKeyPadded: Data {
        publicKey.padded(to: Self.width)
    }

    /// Values produced by processing the server challenge.
    struct Proof: Sendable, Equatable {
        let clientProof: Data
        let serverProof: Data
        let sessionKey: Data
    }

    /// Compute the client proof, expected server proof, and session key.
    func process(
        account: String,
        password: String,
        protocolName: String,
        salt: Data,
        serverPublic: Data,
        iterations: Int
    ) throws -> Proof {
        guard protocolName == "s2k" || protocolName == "s2k_fo" else {
            throw IZError.unsupported("the account uses an unknown password protocol")
        }
        guard iterations > 0, iterations < 10_000_000 else {
            throw IZError.protocolViolation("the account requested an unreasonable key derivation")
        }
        let server = IZSRPInteger(data: serverPublic)
        guard !server.isZero, server < Self.group else {
            throw IZError.protocolViolation("the server public value is outside the group")
        }
        let aPadded = publicKey.padded(to: Self.width)
        let bPadded = server.padded(to: Self.width)
        let derived = try Self.derivedPassword(
            password: password,
            protocolName: protocolName,
            salt: salt,
            iterations: iterations
        )
        let inner = Data(SHA256.hash(data: Data(":".utf8) + derived))
        let x = IZSRPInteger(data: Data(SHA256.hash(data: salt + inner)))
        let k = IZSRPInteger(data: Data(SHA256.hash(data: Self.group.data + Self.generator.padded(to: Self.width))))
        let u = IZSRPInteger(data: Data(SHA256.hash(data: aPadded + bPadded)))
        guard !u.isZero else {
            throw IZError.protocolViolation("the server public value produced a zero scramble")
        }
        let gx = IZSRPInteger.powerMod(base: Self.generator, exponent: x, modulus: Self.group)
        let kgx = IZSRPInteger.multiplyMod(k, gx, modulus: Self.group)
        let base = IZSRPInteger.subtractMod(server, kgx, modulus: Self.group)
        let exponent = secret + u * x
        let shared = IZSRPInteger.powerMod(base: base, exponent: exponent, modulus: Self.group)
        let key = Data(SHA256.hash(data: shared.padded(to: Self.width)))
        let groupHash = Data(SHA256.hash(data: Self.group.data))
        let generatorHash = Data(SHA256.hash(data: Self.generator.padded(to: Self.width)))
        var xor = Data(count: groupHash.count)
        for index in xor.indices {
            xor[index] = groupHash[index] ^ generatorHash[index]
        }
        let accountHash = Data(SHA256.hash(data: Data(account.lowercased().utf8)))
        let m1 = Data(
            SHA256.hash(
                data: xor + accountHash + salt + aPadded + serverPublic + key
            )
        )
        let m2 = Data(SHA256.hash(data: aPadded + m1 + key))
        return Proof(clientProof: m1, serverProof: m2, sessionKey: key)
    }

    /// Verify the server proof in constant time.
    static func verifyServerProof(_ received: Data, expected: Data) -> Bool {
        IZDigest.equals(received, expected)
    }

    /// PBKDF2-HMAC-SHA256 with a 32-byte derived key.
    static func derivedPassword(
        password: String,
        protocolName: String,
        salt: Data,
        iterations: Int
    ) throws -> Data {
        let passwordHash = Data(SHA256.hash(data: Data(password.utf8)))
        let material = protocolName == "s2k_fo"
            ? Data(passwordHash.map { String(format: "%02x", $0) }.joined().utf8)
            : passwordHash
        guard let derived = pbkdf2SHA256(
            password: material,
            salt: salt,
            iterations: iterations,
            keyLength: 32
        ) else {
            throw IZError.signing("password derivation failed")
        }
        return derived
    }

    private static func pbkdf2SHA256(
        password: Data,
        salt: Data,
        iterations: Int,
        keyLength: Int
    ) -> Data? {
        guard iterations > 0, keyLength > 0 else {
            return nil
        }
        let blocks = (keyLength + 31) / 32
        var output = Data()
        for block in 1...blocks {
            var counter = Data(count: 4)
            counter[0] = UInt8((block >> 24) & 0xFF)
            counter[1] = UInt8((block >> 16) & 0xFF)
            counter[2] = UInt8((block >> 8) & 0xFF)
            counter[3] = UInt8(block & 0xFF)
            let key = SymmetricKey(data: password)
            var u = Data(HMAC<SHA256>.authenticationCode(
                for: salt + counter,
                using: key
            ))
            var value = u
            if iterations > 1 {
                for _ in 1..<iterations {
                    u = Data(HMAC<SHA256>.authenticationCode(for: u, using: key))
                    for index in value.indices {
                        value[index] ^= u[index]
                    }
                }
            }
            output.append(value)
        }
        return output.prefix(keyLength)
    }
}
