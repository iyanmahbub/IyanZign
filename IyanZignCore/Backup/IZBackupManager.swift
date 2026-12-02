//
//  IZBackupManager.swift
//  IyanZignCore
//
//  Encrypted backup archive. One `.izbackup` file carries the signing
//  certificates, the account credentials, the curated feeds, and the application
//  containers. The payload is sealed with AES-GCM under a key derived from the
//  operator's password; the header is authenticated as additional data, so a
//  tampered parameter fails before anything is decrypted.
//

import CryptoKit
import Foundation
import Security

/// One entry inside a backup archive.
public struct IZBackupItem: Codable, Sendable, Equatable {
    /// Category of the entry.
    public enum Kind: String, Codable, Sendable, CaseIterable {
        case certificate
        case credential
        case feed
        case container
    }

    /// Category of the entry.
    public var kind: Kind
    /// Human-readable name, unique within its category.
    public var name: String
    /// Entry payload.
    public var payload: Data
    /// Moment the entry was captured.
    public var createdAt: Date

    public init(kind: Kind, name: String, payload: Data, createdAt: Date = Date()) {
        self.kind = kind
        self.name = name
        self.payload = payload
        self.createdAt = createdAt
    }
}

/// Summary of a sealed archive, readable only after decryption.
public struct IZBackupManifest: Codable, Sendable, Equatable {
    /// Format version of the payload.
    public var formatVersion: Int
    /// Moment the archive was created.
    public var createdAt: Date
    /// Device identifier the archive was captured on.
    public var deviceIdentifier: String
    /// Entries in the archive.
    public var items: [IZBackupItem]

    public init(
        formatVersion: Int = 1,
        createdAt: Date,
        deviceIdentifier: String,
        items: [IZBackupItem]
    ) {
        self.formatVersion = formatVersion
        self.createdAt = createdAt
        self.deviceIdentifier = deviceIdentifier
        self.items = items
    }

    /// Every entry of one category.
    public func items(of kind: IZBackupItem.Kind) -> [IZBackupItem] {
        items.filter { $0.kind == kind }
    }
}

/// Exports and restores encrypted `.izbackup` archives.
public actor IZBackupManager {
    /// File extension of a sealed archive.
    public static let fileExtension = "izbackup"
    /// Magic bytes at the head of every archive.
    public static let magic = Data("IZBK".utf8)
    /// Format version written by this build.
    public static let formatVersion = 1
    /// Iteration count of the key derivation function.
    public static let iterations = 120_000

    private let clock: @Sendable () -> Date

    public init(clock: @escaping @Sendable () -> Date = { Date() }) {
        self.clock = clock
    }

    /// Seal `items` into an archive at `url`.
    @discardableResult
    public func export(
        _ items: [IZBackupItem],
        deviceIdentifier: String,
        password: String,
        to url: URL
    ) throws -> Int {
        guard !items.isEmpty else {
            throw IZError.invalidInput("a backup needs at least one item")
        }
        let manifest = IZBackupManifest(
            formatVersion: Self.formatVersion,
            createdAt: clock(),
            deviceIdentifier: deviceIdentifier,
            items: items
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let plaintext: Data
        do {
            plaintext = try encoder.encode(manifest)
        } catch {
            throw IZError.io("backup payload could not be encoded")
        }
        let sealed = try IZBackupSealer.seal(plaintext, password: password, iterations: Self.iterations)
        do {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            try sealed.write(to: url, options: .atomic)
        } catch {
            throw IZError.io("backup archive could not be written")
        }
        return sealed.count
    }

    /// Open the archive at `url` and return its manifest.
    public func restore(from url: URL, password: String) throws -> IZBackupManifest {
        let sealed: Data
        do {
            sealed = try Data(contentsOf: url)
        } catch {
            throw IZError.io("backup archive \(url.lastPathComponent) could not be read")
        }
        let plaintext = try IZBackupSealer.open(sealed, password: password)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let manifest = try? decoder.decode(IZBackupManifest.self, from: plaintext) else {
            throw IZError.io("backup payload is not a readable manifest")
        }
        guard manifest.formatVersion <= Self.formatVersion else {
            throw IZError.unsupported("backup format \(manifest.formatVersion) is newer than this build")
        }
        return manifest
    }

    /// Capture a directory as a container entry.
    public func containerItem(for directory: URL, name: String) throws -> IZBackupItem {
        let archive = try IZArchive.archive(directoryAt: directory)
        return IZBackupItem(kind: .container, name: name, payload: archive, createdAt: clock())
    }

    /// Restore a container entry into `directory`.
    public func restoreContainer(_ item: IZBackupItem, to directory: URL) throws {
        guard item.kind == .container else {
            throw IZError.invalidInput("\(item.name) is not a container entry")
        }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try IZArchive.extractAll(item.payload, to: directory)
    }

    /// Capture a signing certificate and its password as one entry.
    public func certificateItem(name: String, p12: Data, password: String) throws -> IZBackupItem {
        let payload = try IZBackupSealer.seal(p12, password: password, iterations: Self.iterations)
        return IZBackupItem(kind: .certificate, name: name, payload: payload, createdAt: clock())
    }
}

/// AES-GCM sealing of backup payloads.
public enum IZBackupSealer {
    /// Salt length in bytes.
    public static let saltLength = 16
    /// Identifier length in bytes.
    public static let nonceLength = 12
    /// Length of the authentication tag in bytes.
    public static let tagLength = 16

    /// Seal `plaintext` under a key derived from `password`.
    public static func seal(_ plaintext: Data, password: String, iterations: Int) throws -> Data {
        let salt = try randomBytes(count: saltLength)
        let rounds = max(1, iterations)
        let key = try deriveKey(password: password, salt: salt, iterations: rounds)
        let nonce = AES.GCM.Nonce()
        let header = header(salt: salt, iterations: rounds)
        let sealed = try AES.GCM.seal(plaintext, using: key, nonce: nonce, authenticating: header)
        var writer = IZBinaryWriter()
        writer.append(header)
        writer.append(Data(nonce))
        writer.append(sealed.ciphertext)
        writer.append(sealed.tag)
        return writer.data
    }

    /// Open an archive sealed by `seal`.
    public static func open(_ sealed: Data, password: String) throws -> Data {
        var reader = IZBinaryReader(data: sealed)
        guard (try? reader.readBytes(IZBackupManager.magic.count)) == Array(IZBackupManager.magic) else {
            throw IZError.invalidInput("file is not an IyanZign backup archive")
        }
        _ = try reader.readUInt16()
        let rounds = Int(try reader.readUInt32())
        let saltLength = Int(try reader.readUInt16())
        guard saltLength > 0, saltLength <= 64, rounds > 0 else {
            throw IZError.io("backup archive carries an invalid header")
        }
        let salt = try reader.readData(saltLength)
        let nonceBytes = try reader.readData(IZBackupSealer.nonceLength)
        let remainder = reader.readRemaining()
        guard remainder.count > IZBackupSealer.tagLength else {
            throw IZError.io("backup archive is truncated")
        }
        let ciphertext = remainder.prefix(remainder.count - IZBackupSealer.tagLength)
        let tag = remainder.suffix(IZBackupSealer.tagLength)
        let key = try deriveKey(password: password, salt: salt, iterations: rounds)
        let nonce: AES.GCM.Nonce
        do {
            nonce = try AES.GCM.Nonce(data: nonceBytes)
        } catch {
            throw IZError.io("backup archive carries an invalid nonce")
        }
        guard let box = try? AES.GCM.SealedBox(nonce: nonce, ciphertext: ciphertext, tag: tag) else {
            throw IZError.io("backup archive carries an invalid payload")
        }
        do {
            return try AES.GCM.open(
                box,
                using: key,
                authenticating: header(salt: salt, iterations: rounds)
            )
        } catch {
            throw IZError.authentication("the password is wrong or the archive was modified")
        }
    }

    /// Derive the sealing key with PBKDF2-HMAC-SHA256.
    public static func deriveKey(password: String, salt: Data, iterations: Int) throws -> SymmetricKey {
        let material = try pbkdf2(
            password: Data(password.utf8),
            salt: salt,
            iterations: max(1, iterations),
            length: 32
        )
        return SymmetricKey(data: material)
    }

    // MARK: - Private

    private static func header(salt: Data, iterations: Int) -> Data {
        var writer = IZBinaryWriter()
        writer.append(IZBackupManager.magic)
        writer.append(UInt16(1))
        writer.append(UInt32(iterations))
        writer.append(UInt16(salt.count))
        writer.append(salt)
        return writer.data
    }

    private static func randomBytes(count: Int) throws -> Data {
        var bytes = [UInt8](repeating: 0, count: count)
        let status = SecRandomCopyBytes(kSecRandomDefault, count, &bytes)
        guard status == errSecSuccess else {
            throw IZError.runtime("the system random source is unavailable")
        }
        return Data(bytes)
    }

    private static func pbkdf2(password: Data, salt: Data, iterations: Int, length: Int) throws -> Data {
        let key = SymmetricKey(data: password)
        let hashLength = 32
        let blocks = Int(ceil(Double(length) / Double(hashLength)))
        var output = Data()
        for index in 1...max(1, blocks) {
            var blockSalt = salt
            blockSalt.append(UInt8((index >> 24) & 0xFF))
            blockSalt.append(UInt8((index >> 16) & 0xFF))
            blockSalt.append(UInt8((index >> 8) & 0xFF))
            blockSalt.append(UInt8(index & 0xFF))
            var previous = Data(HMAC<SHA256>.authenticationCode(for: blockSalt, using: key))
            var block = previous
            for _ in 1..<iterations {
                previous = Data(HMAC<SHA256>.authenticationCode(for: previous, using: key))
                for position in 0..<block.count {
                    block[position] ^= previous[position]
                }
            }
            output.append(block)
        }
        return output.prefix(length)
    }
}
