//
//  IZTweakInjector.swift
//  IyanZignCore
//
//  Library injection. A dynamic library is copied into the bundle's `Frameworks`
//  directory and a matching `LC_LOAD_DYLIB` command is written into the
//  executable header, so the loader maps it at launch without any modification to
//  the code pages that the signature already covers.
//

import Compression
import Foundation

/// Injects dynamic libraries into an application bundle.
public enum IZTweakInjector {
    /// Directory inside the bundle that receives injected libraries.
    public static let frameworksDirectory = "Frameworks"

    /// Copy `libraries` into `bundle` and patch the main executable.
    public static func inject(
        _ libraries: [URL],
        into bundle: URL,
        weakLibraryNames: Set<String> = []
    ) throws -> [String] {
        guard !libraries.isEmpty else { return [] }
        let facts = try IZBundleFacts(bundle: bundle)
        let manager = FileManager.default
        let frameworks = bundle.appendingPathComponent(frameworksDirectory)
        try manager.createDirectory(at: frameworks, withIntermediateDirectories: true)

        var injected: [String] = []
        for library in libraries {
            let name = library.lastPathComponent
            guard name.hasSuffix(".dylib") else {
                throw IZError.invalidInput("\(name) is not a dynamic library")
            }
            let destination = frameworks.appendingPathComponent(name)
            if library.standardizedFileURL != destination.standardizedFileURL {
                if manager.fileExists(atPath: destination.path) {
                    try manager.removeItem(at: destination)
                }
                try manager.copyItem(at: library, to: destination)
            }
            injected.append(name)
        }

        let executable = bundle.appendingPathComponent(facts.executable)
        var binary = try Data(contentsOf: executable)
        let slices = try IZMachO.slices(in: binary)
        guard slices.count >= 1 else {
            throw IZError.signing("executable has no architecture slices")
        }
        var rewritten: [(slice: IZMachOSlice, data: Data)] = []
        for slice in slices {
            var payload = try sliceData(binary, slice: slice)
            for name in injected {
                let path = "@executable_path/\(frameworksDirectory)/\(name)"
                payload = try IZMachO.appending(
                    loadDylib: path,
                    to: payload,
                    weak: weakLibraryNames.contains(name)
                )
            }
            rewritten.append((slice, payload))
        }
        if rewritten.count == 1, let only = rewritten.first {
            binary = only.data
        } else {
            binary = try IZMachO.universal(slices: rewritten)
        }
        try binary.write(to: executable, options: .atomic)
        return injected
    }

    /// Resolve the libraries a package installs, extracting an archive when needed.
    public static func libraries(from package: URL, workingDirectory: URL) throws -> [URL] {
        switch package.pathExtension.lowercased() {
        case "dylib":
            return [package]
        case "deb":
            return try libraries(fromDeb: package, workingDirectory: workingDirectory)
        default:
            throw IZError.unsupported("\(package.lastPathComponent) is not a package the injector understands")
        }
    }

    // MARK: - Debian archives

    private static func libraries(fromDeb package: URL, workingDirectory: URL) throws -> [URL] {
        let manager = FileManager.default
        let root = workingDirectory.appendingPathComponent("injection-\(UUID().uuidString)")
        try manager.createDirectory(at: root, withIntermediateDirectories: true)
        let archive = try Data(contentsOf: package)
        let members = try arMembers(in: archive)
        guard let payload = members.first(where: { $0.name.hasPrefix("data.tar") }) else {
            throw IZError.signing("archive \(package.lastPathComponent) carries no data member")
        }
        let tar: Data
        if payload.name.hasSuffix(".gz") {
            tar = try gunzip(payload.data)
        } else if payload.name.hasSuffix(".tar") {
            tar = payload.data
        } else {
            throw IZError.unsupported("archive member \(payload.name) uses a compression the injector cannot read")
        }
        return try unpackTar(tar, into: root, manager: manager)
    }

    private static func arMembers(in archive: Data) throws -> [(name: String, data: Data)] {
        var reader = IZBinaryReader(data: archive)
        let magic = try reader.readBytes(8)
        guard magic == Array("!<arch>\n".utf8) else {
            throw IZError.signing("package is not an ar archive")
        }
        var members: [(name: String, data: Data)] = []
        while reader.remaining >= 60 {
            let header = try reader.readBytes(60)
            guard let name = String(bytes: header[0..<16], encoding: .utf8)?
                .trimmingCharacters(in: .whitespaces) else {
                throw IZError.signing("archive member name is not readable")
            }
            guard let sizeText = String(bytes: header[48..<58], encoding: .utf8)?
                .trimmingCharacters(in: .whitespaces), let size = Int(sizeText) else {
                throw IZError.signing("archive member size is not readable")
            }
            guard size >= 0, reader.remaining >= size else {
                throw IZError.signing("archive member \(name) is truncated")
            }
            let payload = try reader.readData(size)
            if size % 2 == 1 {
                _ = try reader.readUInt8()
            }
            members.append((name.hasSuffix("/") ? String(name.dropLast()) : name, payload))
        }
        return members
    }

    private static func unpackTar(_ tar: Data, into root: URL, manager: FileManager) throws -> [URL] {
        var reader = IZBinaryReader(data: tar)
        var libraries: [URL] = []
        while reader.remaining >= 512 {
            let header = try reader.readBytes(512)
            guard header.contains(where: { $0 != 0 }) else { break }
            guard let rawName = String(bytes: header[0..<100], encoding: .utf8) else {
                throw IZError.signing("tar member name is not readable")
            }
            let name = rawName.split(separator: "\u{0}").first.map(String.init) ?? rawName
            guard let sizeText = String(bytes: header[124..<136], encoding: .utf8)?
                .trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: "\u{0}"))),
                  let size = Int(sizeText, radix: 8) else {
                throw IZError.signing("tar member size is not readable")
            }
            let payload = try reader.readData(size)
            let padding = (512 - size % 512) % 512
            if padding > 0, reader.remaining >= padding {
                _ = try reader.readBytes(padding)
            }
            guard name.contains("MobileSubstrate/DynamicLibraries/"), name.hasSuffix(".dylib") else {
                continue
            }
            let destination = root.appendingPathComponent((name as NSString).lastPathComponent)
            try payload.write(to: destination, options: .atomic)
            libraries.append(destination)
        }
        guard !libraries.isEmpty else {
            throw IZError.notFound("the package installs no dynamic library")
        }
        return libraries.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private static func gunzip(_ data: Data) throws -> Data {
        let bytes = [UInt8](data)
        guard bytes.count > 18, bytes[0] == 0x1F, bytes[1] == 0x8B else {
            throw IZError.signing("payload is not a gzip stream")
        }
        let flags = bytes[3]
        var cursor = 10
        if flags & 0x04 != 0 {
            guard cursor + 2 <= bytes.count else { throw IZError.signing("gzip header is truncated") }
            let extra = Int(bytes[cursor]) | Int(bytes[cursor + 1]) << 8
            cursor += 2 + extra
        }
        if flags & 0x08 != 0 {
            while cursor < bytes.count, bytes[cursor] != 0 { cursor += 1 }
            cursor += 1
        }
        if flags & 0x10 != 0 {
            while cursor < bytes.count, bytes[cursor] != 0 { cursor += 1 }
            cursor += 1
        }
        if flags & 0x02 != 0 {
            cursor += 2
        }
        guard cursor < bytes.count - 8 else {
            throw IZError.signing("gzip payload is truncated")
        }
        let trailer = bytes.suffix(4)
        let size = Int(UInt32(trailer[trailer.startIndex])
            | UInt32(trailer[trailer.startIndex + 1]) << 8
            | UInt32(trailer[trailer.startIndex + 2]) << 16
            | UInt32(trailer[trailer.startIndex + 3]) << 24)
        let deflatedBytes = Data(bytes[cursor..<(bytes.count - 8)])
        var output = Data(count: size)
        let written = output.withUnsafeMutableBytes { destination -> Int in
            guard let base = destination.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return deflatedBytes.withUnsafeBytes { source -> Int in
                guard let origin = source.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(base, size, origin, deflatedBytes.count, nil, COMPRESSION_ZLIB)
            }
        }
        guard written == size else {
            throw IZError.signing("gzip payload expanded to \(written) bytes instead of \(size)")
        }
        return output
    }

    private static func sliceData(_ binary: Data, slice: IZMachOSlice) throws -> Data {
        guard slice.offset + slice.length <= binary.count else {
            throw IZError.signing("slice lies outside the executable")
        }
        return binary.subdata(in: slice.offset..<(slice.offset + slice.length))
    }
}
