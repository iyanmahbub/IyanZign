//
//  IZMachO.swift
//  IyanZignCore
//
//  Mach-O reader and code-signature rewriter. A package is signed one slice at a
//  time: the engine locates `LC_CODE_SIGNATURE`, appends the signature blob at the
//  next sixteen-byte boundary, grows `__LINKEDIT` so the segment still describes
//  every byte, and repacks a universal binary with page-aligned slices.
//

import Foundation

/// One architecture slice inside a Mach-O image.
public struct IZMachOSlice: Sendable, Equatable {
    /// Byte offset of the slice within the file.
    public let offset: Int
    /// Length of the slice in bytes.
    public let length: Int
    /// CPU type constant, for example `0x0100_000C` for arm64.
    public let cpuType: UInt32
    /// CPU subtype constant.
    public let cpuSubtype: UInt32

    public init(offset: Int, length: Int, cpuType: UInt32, cpuSubtype: UInt32) {
        self.offset = offset
        self.length = length
        self.cpuType = cpuType
        self.cpuSubtype = cpuSubtype
    }
}

/// The `LC_CODE_SIGNATURE` command of one slice.
public struct IZCodeSignatureSlot: Sendable, Equatable {
    /// Offset of the load command inside the slice.
    public let commandOffset: Int
    /// Current offset of the signature blob.
    public let dataOffset: Int
    /// Current length of the signature blob.
    public let dataSize: Int
}

/// Mach-O parsing and signature embedding.
public enum IZMachO {
    /// 64-bit little-endian Mach-O magic.
    public static let magic64: UInt32 = 0xFEED_FACF
    /// 32-bit little-endian Mach-O magic.
    public static let magic32: UInt32 = 0xFEED_FACE
    /// Universal binary magic, stored big-endian.
    public static let fatMagic: UInt32 = 0xCAFE_BABE
    /// 64-bit universal binary magic, stored big-endian.
    public static let fatMagic64: UInt32 = 0xCAFE_BABF
    /// `LC_CODE_SIGNATURE` command identifier.
    public static let codeSignatureCommand: UInt32 = 0x1D
    /// `LC_SEGMENT_64` command identifier.
    public static let segmentCommand64: UInt32 = 0x19
    /// Alignment used for appended signature blobs.
    public static let signatureAlignment = 16
    /// Alignment used for slices inside a universal binary.
    public static let sliceAlignment = 0x4000
    /// Virtual page size written into the `__LINKEDIT` segment.
    public static let pageSize: UInt64 = 0x4000

    /// Every slice in a thin or universal image.
    public static func slices(in data: Data) throws -> [IZMachOSlice] {
        guard data.count >= 8 else {
            throw IZError.signing("image is too small to be Mach-O")
        }
        var reader = IZBinaryReader(data: data)
        let first = try reader.readUInt32()
        switch first {
        case magic64:
            let header = try readHeader(&reader, is64: true)
            return [IZMachOSlice(offset: 0, length: data.count, cpuType: header.cpuType, cpuSubtype: header.cpuSubtype)]
        case magic32:
            let header = try readHeader(&reader, is64: false)
            return [IZMachOSlice(offset: 0, length: data.count, cpuType: header.cpuType, cpuSubtype: header.cpuSubtype)]
        case fatMagic, fatMagic64:
            return try readFatSlices(data: data, is64: first == fatMagic64)
        default:
            throw IZError.signing("unsupported Mach-O magic \(String(format: "%08x", first))")
        }
    }

    /// Locate the code signature command inside one thin slice.
    public static func signatureSlot(in slice: Data) throws -> IZCodeSignatureSlot? {
        var reader = IZBinaryReader(data: slice)
        var headerReader = reader
        let magic = try headerReader.readUInt32()
        guard magic == magic64 || magic == magic32 else {
            throw IZError.signing("slice is not a thin Mach-O image")
        }
        let header = try readHeader(&reader, is64: magic == magic64)
        if header.commandCount > 4096 {
            throw IZError.signing("image declares \(header.commandCount) load commands")
        }
        var offset = header.commandsOffset
        for _ in 0..<header.commandCount {
            try reader.seek(to: offset)
            let command = try reader.readUInt32()
            let size = Int(try reader.readUInt32())
            guard size >= 8, offset + size <= slice.count else {
                throw IZError.signing("load command at \(offset) is malformed")
            }
            if command == codeSignatureCommand {
                guard size >= 16 else {
                    throw IZError.signing("code signature command is truncated")
                }
                let dataOffset = Int(try reader.readUInt32())
                let dataSize = Int(try reader.readUInt32())
                return IZCodeSignatureSlot(commandOffset: offset, dataOffset: dataOffset, dataSize: dataSize)
            }
            offset += size
        }
        return nil
    }

    /// Remove the previous signature payload and clear the command that points
    /// at it, so a re-signature does not sign bytes that belong to an older
    /// certificate. The code directory is rebuilt over the cleaned slice.
    public static func strippingSignature(from slice: Data) throws -> Data {
        guard let slot = try signatureSlot(in: slice), slot.dataSize > 0 else {
            return slice
        }
        guard slot.dataOffset > 0, slot.dataOffset + slot.dataSize <= slice.count else {
            throw IZError.signing("existing code signature lies outside the slice")
        }
        var output = slice
        let signatureEnd = slot.dataOffset + slot.dataSize
        if signatureEnd == slice.count {
            output = slice.prefix(slot.dataOffset)
        } else {
            output.replaceSubrange(
                slot.dataOffset..<signatureEnd,
                with: Data(repeating: 0, count: slot.dataSize)
            )
        }
        try patchSignatureCommand(
            in: &output,
            commandOffset: slot.commandOffset,
            dataOffset: 0,
            dataSize: 0
        )
        try growLinkEdit(in: &output, to: output.count)
        return output
    }

    /// Append a signature blob and rewrite the command that points at it.
    public static func embedding(_ signature: Data, in slice: Data) throws -> Data {
        guard !signature.isEmpty else {
            throw IZError.signing("signature blob is empty")
        }
        let slot = try requireSignatureSlot(in: slice)
        var output = slice
        let alignedOffset = alignedLength(for: slice.count, alignment: signatureAlignment)
        if alignedOffset > output.count {
            output.append(Data(repeating: 0, count: alignedOffset - output.count))
        }
        output.append(signature)
        try patchSignatureCommand(
            in: &output,
            commandOffset: slot.commandOffset,
            dataOffset: alignedOffset,
            dataSize: signature.count
        )
        try growLinkEdit(in: &output, to: output.count)
        return output
    }

    /// Whether the code signature command exists but does not describe a blob.
    ///
    /// A placeholder command is the one state a signer must not treat as an
    /// existing signature: there is nothing to strip, and the command still has
    /// to be filled in after the code directory is built.
    public static func hasPlaceholderSignature(in slice: Data) throws -> Bool {
        guard let slot = try signatureSlot(in: slice) else {
            return false
        }
        return slot.dataSize == 0 || slot.dataOffset == 0
    }

    /// Append a code signature command when the image has none.
    ///
    /// Images built by some packers carry no command at all. The command is
    /// sixteen bytes and is written into the header padding in front of the
    /// first section, the same region a library load command uses, so no
    /// existing offset moves.
    public static func addingSignatureCommand(to slice: Data) throws -> Data {
        if try signatureSlot(in: slice) != nil {
            return slice
        }
        let layout = try loadCommandLayout(in: slice)
        let commandLength = 16
        guard layout.firstSectionOffset - layout.commandsEnd >= commandLength else {
            throw IZError.signing("image has no header padding for a signature command")
        }
        var command = IZBinaryWriter()
        command.append(UInt32(codeSignatureCommand))
        command.append(UInt32(commandLength))
        command.append(UInt32(0))
        command.append(UInt32(0))
        var output = slice
        output.replaceSubrange(
            layout.commandsEnd..<(layout.commandsEnd + commandLength),
            with: command.data
        )
        var counter = IZBinaryWriter()
        counter.append(UInt32(layout.commandCount + 1))
        output.replaceSubrange(16..<20, with: counter.data)
        counter = IZBinaryWriter()
        counter.append(UInt32(layout.commandBytes + commandLength))
        output.replaceSubrange(20..<24, with: counter.data)
        return output
    }

    /// Rebuild a universal binary from signed slices.
    public static func universal(slices: [(slice: IZMachOSlice, data: Data)]) throws -> Data {
        guard !slices.isEmpty else {
            throw IZError.signing("no slices to assemble")
        }
        if slices.count == 1, let only = slices.first {
            return only.data
        }
        var writer = IZBinaryWriter()
        writer.append(Data([0xCA, 0xFE, 0xBA, 0xBE]))
        writer.append(UInt32(slices.count))
        var offsets: [Int] = []
        var cursor = 8 + slices.count * 20
        for entry in slices {
            let offset = alignedLength(for: cursor, alignment: sliceAlignment)
            offsets.append(offset)
            writer.append(entry.slice.cpuType)
            writer.append(entry.slice.cpuSubtype)
            writer.append(UInt32(offset))
            writer.append(UInt32(entry.data.count))
            writer.append(UInt32(14))
            cursor = offset + entry.data.count
        }
        var file = writer.data
        for (index, entry) in slices.enumerated() {
            let offset = offsets[index]
            if offset > file.count {
                file.append(Data(repeating: 0, count: offset - file.count))
            }
            file.append(entry.data)
        }
        return file
    }

    // MARK: - Private

    private struct Header {
        let cpuType: UInt32
        let cpuSubtype: UInt32
        let commandCount: Int
        let commandsOffset: Int
    }

    private static func readHeader(_ reader: inout IZBinaryReader, is64: Bool) throws -> Header {
        let cpuType = try reader.readUInt32()
        let cpuSubtype = try reader.readUInt32()
        _ = try reader.readUInt32()
        _ = try reader.readUInt32()
        let commandCount = Int(try reader.readUInt32())
        _ = try reader.readUInt32()
        _ = try reader.readUInt32()
        if is64 {
            _ = try reader.readUInt32()
        }
        return Header(
            cpuType: cpuType,
            cpuSubtype: cpuSubtype,
            commandCount: commandCount,
            commandsOffset: is64 ? 32 : 28
        )
    }

    private static func readFatSlices(data: Data, is64: Bool) throws -> [IZMachOSlice] {
        var reader = IZBinaryReader(data: data)
        let magic = try reader.readUInt32()
        guard magic == fatMagic || magic == fatMagic64 else {
            throw IZError.signing("universal header uses an unsupported byte order")
        }
        let count = Int(try reader.readUInt32())
        guard count > 0, count <= 32 else {
            throw IZError.signing("universal header declares \(count) slices")
        }
        var slices: [IZMachOSlice] = []
        for _ in 0..<count {
            let cpuType = try reader.readUInt32()
            let cpuSubtype = try reader.readUInt32()
            let offset: Int
            let size: Int
            if is64 {
                offset = Int(try reader.readUInt64())
                size = Int(try reader.readUInt64())
                _ = try reader.readUInt32()
                _ = try reader.readUInt32()
            } else {
                offset = Int(try reader.readUInt32())
                size = Int(try reader.readUInt32())
                _ = try reader.readUInt32()
            }
            guard offset >= 0, size > 0, offset + size <= data.count else {
                throw IZError.signing("universal slice at \(offset) lies outside the file")
            }
            slices.append(
                IZMachOSlice(offset: offset, length: size, cpuType: cpuType, cpuSubtype: cpuSubtype)
            )
        }
        return slices
    }

    private static func requireSignatureSlot(in slice: Data) throws -> IZCodeSignatureSlot {
        if let slot = try signatureSlot(in: slice) {
            return slot
        }
        throw IZError.signing("slice has no LC_CODE_SIGNATURE command to rewrite")
    }

    private static func patchSignatureCommand(
        in slice: inout Data,
        commandOffset: Int,
        dataOffset: Int,
        dataSize: Int
    ) throws {
        guard commandOffset + 16 <= slice.count else {
            throw IZError.signing("signature command offset \(commandOffset) is outside the slice")
        }
        var writer = IZBinaryWriter()
        writer.append(UInt32(codeSignatureCommand))
        writer.append(UInt32(16))
        writer.append(UInt32(dataOffset))
        writer.append(UInt32(dataSize))
        slice.replaceSubrange(commandOffset..<(commandOffset + 16), with: writer.data)
    }

    private static func growLinkEdit(in slice: inout Data, to totalLength: Int) throws {
        var reader = IZBinaryReader(data: slice)
        let magic = try reader.readUInt32()
        let header = try readHeader(&reader, is64: magic == magic64)
        var offset = header.commandsOffset
        for _ in 0..<header.commandCount {
            try reader.seek(to: offset)
            let command = try reader.readUInt32()
            let size = Int(try reader.readUInt32())
            guard size >= 8, offset + size <= slice.count else {
                return
            }
            if command == segmentCommand64, size >= 72 {
                try reader.seek(to: offset + 8)
                let name = try reader.readCString(limit: 16)
                if name == "__LINKEDIT" {
                    let fileOffset = Int(try uint64(in: slice, at: offset + 40))
                    let required = max(0, totalLength - fileOffset)
                    let rounded = alignedLength(for: required, alignment: Int(pageSize))
                    try patchUInt64(
                        in: &slice,
                        at: offset + 48,
                        value: UInt64(rounded)
                    )
                    try patchUInt64(
                        in: &slice,
                        at: offset + 32,
                        value: UInt64(rounded)
                    )
                    return
                }
            }
            offset += size
        }
    }

    private static func uint64(in data: Data, at offset: Int) throws -> UInt64 {
        guard offset >= 0, offset + 8 <= data.count else {
            throw IZError.signing("field offset \(offset) is outside the slice")
        }
        var reader = IZBinaryReader(bytes: [UInt8](data[offset..<(offset + 8)]))
        return try reader.readUInt64()
    }

    private static func patchUInt64(in data: inout Data, at offset: Int, value: UInt64) throws {
        guard offset + 8 <= data.count else {
            throw IZError.signing("link edit field offset \(offset) is outside the slice")
        }
        var writer = IZBinaryWriter()
        writer.append(value)
        data.replaceSubrange(offset..<(offset + 8), with: writer.data)
    }

    private static func alignedLength(for length: Int, alignment: Int) -> Int {
        guard alignment > 1 else { return length }
        let remainder = length % alignment
        return remainder == 0 ? length : length + (alignment - remainder)
    }
}

extension IZMachO {
    /// Insert an `LC_LOAD_DYLIB` command for `path` into a thin slice.
    ///
    /// The command is written into the header padding that precedes the first
    /// section, which is the only region a signed image can grow into without
    /// moving content that page hashes already cover.
    public static func appending(
        loadDylib path: String,
        to slice: Data,
        weak: Bool = false
    ) throws -> Data {
        guard !path.isEmpty else {
            throw IZError.signing("injected library path is empty")
        }
        var headerReader = IZBinaryReader(data: slice)
        let magic = try headerReader.readUInt32()
        guard magic == magic64 else {
            throw IZError.signing("only 64-bit slices accept injected libraries")
        }
        let header = try loadCommandLayout(in: slice)
        let nameBytes = Data(path.utf8)
        let commandLength = 24 + nameBytes.count + 1
        let paddedLength = (commandLength + 7) / 8 * 8
        guard header.firstSectionOffset - header.commandsEnd >= paddedLength else {
            throw IZError.signing("image has no header padding for \(path)")
        }
        var command = IZBinaryWriter()
        // LC_LOAD_WEAK_DYLIB lets an optional runtime capability be absent
        // without preventing the application from launching.
        // LC_LOAD_WEAK_DYLIB is LC_LOAD_DYLIB with the LC_REQ_DYLD bit set; the
        // bare 0x1F value is not a command the loader recognises.
        command.append(UInt32(weak ? 0x8000_001F : 0x0C))
        command.append(UInt32(paddedLength))
        command.append(UInt32(24))
        command.append(UInt32(2))
        command.append(UInt32(0x0001_0000))
        command.append(UInt32(0x0001_0000))
        command.append(nameBytes)
        command.append(UInt8(0))
        command.align(to: 8)
        guard command.count == paddedLength else {
            throw IZError.signing("load command length \(command.count) is inconsistent")
        }
        var output = slice
        output.replaceSubrange(
            header.commandsEnd..<(header.commandsEnd + paddedLength),
            with: command.data
        )
        var counter = IZBinaryWriter()
        counter.append(UInt32(header.commandCount + 1))
        output.replaceSubrange(16..<20, with: counter.data)
        counter = IZBinaryWriter()
        counter.append(UInt32(header.commandBytes + paddedLength))
        output.replaceSubrange(20..<24, with: counter.data)
        return output
    }

    private struct CommandLayout {
        let commandCount: Int
        let commandBytes: Int
        let commandsEnd: Int
        let firstSectionOffset: Int
    }

    private static func loadCommandLayout(in slice: Data) throws -> CommandLayout {
        var reader = IZBinaryReader(data: slice)
        let header = try readHeader(&reader, is64: true)
        let commandEnd = header.commandsOffset
        var offset = header.commandsOffset
        var maximumEnd = header.commandsOffset
        var firstSection = slice.count
        for _ in 0..<header.commandCount {
            try reader.seek(to: offset)
            let command = try reader.readUInt32()
            let size = Int(try reader.readUInt32())
            guard size >= 8, offset + size <= slice.count else {
                throw IZError.signing("load command at \(offset) is malformed")
            }
            maximumEnd = max(maximumEnd, offset + size)
            if command == segmentCommand64, size >= 72 {
                try reader.seek(to: offset + 64)
                let sectionCount = Int(try reader.readUInt32())
                var sectionOffset = offset + 72
                for _ in 0..<sectionCount {
                    guard sectionOffset + 80 <= offset + size else { break }
                    try reader.seek(to: sectionOffset + 48)
                    let fileOffset = Int(try reader.readUInt32())
                    if fileOffset > 0 {
                        firstSection = min(firstSection, fileOffset)
                    }
                    sectionOffset += 80
                }
            }
            offset += size
        }
        return CommandLayout(
            commandCount: header.commandCount,
            commandBytes: maximumEnd - commandEnd,
            commandsEnd: maximumEnd,
            firstSectionOffset: firstSection
        )
    }
}
