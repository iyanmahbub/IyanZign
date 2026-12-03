//
//  IZCodeDirectory.swift
//  IyanZignCore
//
//  Code directory construction. The directory lists one digest per four-kilobyte
//  page of the signed range, plus reserved slots for the entitlements and the
//  requirements blobs. Directories, requirements, entitlements, and the CMS
//  signature are then combined into one embedded superblob.
//

import Foundation

/// Inputs required to build a code directory for one slice.
public struct IZCodeDirectoryRequest: Sendable {
    /// Signing identifier, normally the bundle identifier of the signed code.
    public var identifier: String
    /// Team identifier written into the directory when one is known.
    public var teamIdentifier: String?
    /// Digest algorithm used for every page hash.
    public var algorithm: IZDigest.Algorithm
    /// Page size in bytes; the kernel accepts 4096 and 16384.
    public var pageSize: Int
    /// File offset of the executable segment inside the slice.
    public var executableSegmentOffset: Int
    /// Length of the executable segment inside the slice.
    public var executableSegmentLength: Int
    /// Whether the slice is the main executable of its bundle.
    public var isMainExecutable: Bool

    public init(
        identifier: String,
        teamIdentifier: String? = nil,
        algorithm: IZDigest.Algorithm = .sha256,
        pageSize: Int = 4096,
        executableSegmentOffset: Int = 0,
        executableSegmentLength: Int = 0,
        isMainExecutable: Bool = false
    ) {
        self.identifier = identifier
        self.teamIdentifier = teamIdentifier
        self.algorithm = algorithm
        self.pageSize = pageSize
        self.executableSegmentOffset = executableSegmentOffset
        self.executableSegmentLength = executableSegmentLength
        self.isMainExecutable = isMainExecutable
    }
}

/// Code directory and superblob assembly.
public enum IZCodeDirectory {
    /// Magic of a code directory blob.
    public static let directoryMagic: UInt32 = 0xFADE_0C02
    /// Magic of the embedded superblob.
    public static let superBlobMagic: UInt32 = 0xFADE_0CC0
    /// Magic of the wrapper that carries the CMS signature.
    public static let signatureMagic: UInt32 = 0xFADE_0B01
    /// Directory format version written for all slices.
    public static let directoryVersion: UInt32 = 0x20400
    /// Reserved slots: entitlements, requirements, resource directory, application, top level.
    public static let specialSlotCount = 5
    /// Signature flags: the code is a dynamic library loaded into another process.
    public static let flagAdHoc: UInt32 = 0x0000_0002

    /// Slots inside a superblob, in the order the kernel expects them.
    public enum Slot: UInt32 {
        case codeDirectory = 0
        case requirements = 2
        case resourceDirectory = 3
        case entitlements = 5
        case derEntitlements = 7
        case signature = 0x10000
    }

    /// Build a code directory that covers `codeLimit` bytes of `slice`.
    public static func build(
        _ request: IZCodeDirectoryRequest,
        slice: Data,
        codeLimit: Int,
        flags: UInt32 = 0,
        resourceDirectoryDigest: Data? = nil
    ) throws -> Data {
        guard codeLimit > 0, codeLimit <= slice.count else {
            throw IZError.signing("code limit \(codeLimit) is outside the slice")
        }
        guard request.pageSize >= 512, request.pageSize <= 65_536 else {
            throw IZError.signing("page size \(request.pageSize) is not supported")
        }
        let algorithm = request.algorithm
        let pageHashes = pageDigests(slice: slice, codeLimit: codeLimit, request: request)
        let identifier = Data(request.identifier.utf8)
        let team = request.teamIdentifier.map { Data($0.utf8) } ?? Data()

        let headerLength = 88
        let identifierOffset = headerLength
        let teamOffset = request.teamIdentifier == nil ? 0 : identifierOffset + identifier.count + 1
        var stringArea = headerLength + identifier.count + 1
        if request.teamIdentifier != nil {
            stringArea += team.count + 1
        }
        let specialArea = specialSlotCount * algorithm.length
        let hashOffset = stringArea + specialArea
        let totalLength = hashOffset + pageHashes.count * algorithm.length

        let header = headerBytes(
            request: request,
            layout: HeaderLayout(
                totalLength: totalLength,
                hashOffset: hashOffset,
                identifierOffset: identifierOffset,
                teamOffset: teamOffset,
                pageCount: pageHashes.count,
                codeLimit: codeLimit,
                flags: flags
            )
        )
        var output = header
        output.append(identifier)
        output.append(0)
        if request.teamIdentifier != nil {
            output.append(team)
            output.append(0)
        }
        if let resourceDirectoryDigest {
            guard resourceDirectoryDigest.count == algorithm.length else {
                throw IZError.signing("resource digest uses the wrong algorithm")
            }
            let slotPosition = specialSlotCount - Int(Slot.resourceDirectory.rawValue)
            output.append(Data(repeating: 0, count: slotPosition * algorithm.length))
            output.append(resourceDirectoryDigest)
            let remaining = specialArea
                - (slotPosition + 1) * algorithm.length
            output.append(Data(repeating: 0, count: remaining))
        } else {
            output.append(Data(repeating: 0, count: specialArea))
        }
        for hash in pageHashes {
            output.append(hash)
        }
        guard output.count == totalLength else {
            throw IZError.signing("code directory length \(output.count) does not match \(totalLength)")
        }
        return output
    }

    /// Combine blobs into the embedded superblob, ordering them by slot.
    public static func superBlob(_ blobs: [Slot: Data]) throws -> Data {
        let ordered = blobs.keys.sorted { $0.rawValue < $1.rawValue }
        guard !ordered.isEmpty else {
            throw IZError.signing("superblob has no members")
        }
        let indexLength = 12 + ordered.count * 8
        var cursor = indexLength
        var offsets: [UInt32] = []
        for slot in ordered {
            offsets.append(UInt32(cursor))
            cursor += blobs[slot]?.count ?? 0
        }
        var writer = IZBinaryWriter()
        writer.append(superBlobMagic)
        writer.append(UInt32(cursor))
        writer.append(UInt32(ordered.count))
        for (position, slot) in ordered.enumerated() {
            writer.append(slot.rawValue)
            writer.append(offsets[position])
        }
        var output = writer.data
        for slot in ordered {
            guard let blob = blobs[slot] else {
                throw IZError.signing("superblob slot \(slot.rawValue) is missing")
            }
            output.append(blob)
        }
        return output
    }

    /// Wrap a CMS signature in the blob form the superblob expects.
    public static func signatureBlob(cms: Data) -> Data {
        var writer = IZBinaryWriter()
        writer.append(signatureMagic)
        writer.append(UInt32(8 + cms.count))
        var output = writer.data
        output.append(cms)
        return output
    }

    /// Wrap an entitlement property list in the blob form the kernel reads.
    public static func entitlements(_ plist: Data) -> Data {
        wrapped(magic: 0xFADE_7171, payload: plist)
    }

    /// Build the DER entitlements blob used by newer systems.
    public static func derEntitlements(_ plist: Data) throws -> Data {
        let value = try PropertyListSerialization.propertyList(from: plist, format: nil)
        return wrapped(magic: 0xFADE_7172, payload: IZEntitlementDER.der(from: value))
    }

    /// Wrap a payload in the blob header used inside a superblob.
    public static func wrapped(magic: UInt32, payload: Data) -> Data {
        var writer = IZBinaryWriter()
        writer.append(magic)
        writer.append(UInt32(8 + payload.count))
        var output = writer.data
        output.append(payload)
        return output
    }

    // MARK: - Private

    /// Offsets and counts written into the code directory header.
    private struct HeaderLayout {
        var totalLength: Int
        var hashOffset: Int
        var identifierOffset: Int
        var teamOffset: Int
        var pageCount: Int
        var codeLimit: Int
        var flags: UInt32
    }

    private static func headerBytes(request: IZCodeDirectoryRequest, layout: HeaderLayout) -> Data {
        let totalLength = layout.totalLength
        let hashOffset = layout.hashOffset
        let identifierOffset = layout.identifierOffset
        let teamOffset = layout.teamOffset
        let pageCount = layout.pageCount
        let codeLimit = layout.codeLimit
        let flags = layout.flags
        let algorithm = request.algorithm
        var writer = IZBinaryWriter()
        writer.append(directoryMagic)
        writer.append(UInt32(totalLength))
        writer.append(directoryVersion)
        writer.append(flags)
        writer.append(UInt32(hashOffset))
        writer.append(UInt32(identifierOffset))
        writer.append(UInt32(specialSlotCount))
        writer.append(UInt32(pageCount))
        writer.append(UInt32(codeLimit))
        writer.append(algorithm.codeDirectoryHashType)
        writer.append(algorithm.length == 32 ? UInt8(32) : UInt8(48))
        writer.append(UInt8(0))
        writer.append(UInt8(request.pageSize.trailingZeroBitCount))
        writer.append(UInt32(0))
        writer.append(UInt32(0))
        writer.append(UInt32(teamOffset))
        writer.append(UInt32(0))
        writer.append(UInt64(codeLimit))
        writer.append(UInt64(request.executableSegmentOffset))
        writer.append(UInt64(request.executableSegmentLength))
        writer.append(UInt64(request.isMainExecutable ? 1 : 0))
        return writer.data
    }

    private static func pageDigests(
        slice: Data,
        codeLimit: Int,
        request: IZCodeDirectoryRequest
    ) -> [Data] {
        var hashes: [Data] = []
        var offset = 0
        if codeLimit == 0 {
            return hashes
        }
        while offset < codeLimit {
            let end = min(offset + request.pageSize, codeLimit)
            let page = slice[offset..<end]
            hashes.append(IZDigest.hash(Data(page), algorithm: request.algorithm))
            offset = end
        }
        return hashes
    }
}

/// Encodes an entitlement property list into the DER form the system expects.
public enum IZEntitlementDER {
    /// Encode a property list value as `1.2.840.113635.100.6.1` dictionaries.
    public static func der(from value: Any) -> Data {
        let entries = flatten(value: value, prefix: [])
        let encoded = entries.map { pair -> Data in
            let name = IZDER.utf8String(pair.key)
            let value = encodeValue(pair.value)
            return IZDER.sequence([name, value])
        }
        return IZDER.set(encoded)
    }

    private static func flatten(value: Any, prefix: [String]) -> [(key: String, value: Any)] {
        guard let dictionary = value as? [String: Any] else {
            return [(prefix.joined(separator: "."), value)]
        }
        var pairs: [(key: String, value: Any)] = []
        for key in dictionary.keys.sorted() {
            guard let child = dictionary[key] else { continue }
            pairs.append(contentsOf: flatten(value: child, prefix: prefix + [key]))
        }
        return pairs
    }

    private static func encodeValue(_ value: Any) -> Data {
        if let flag = value as? Bool {
            return IZDER.encode(tag: 0x01, content: Data([flag ? 0xFF : 0x00]))
        }
        if let number = value as? Int {
            return IZDER.integer(number)
        }
        if let text = value as? String {
            return IZDER.utf8String(text)
        }
        if let array = value as? [Any] {
            return IZDER.sequence(array.map(encodeValue))
        }
        if let dictionary = value as? [String: Any] {
            return IZDER.set(dictionary.keys.sorted().compactMap { key in
                guard let child = dictionary[key] else { return nil }
                return IZDER.sequence([IZDER.utf8String(key), encodeValue(child)])
            })
        }
        return IZDER.null()
    }
}
