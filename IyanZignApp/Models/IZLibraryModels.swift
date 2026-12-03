//
//  IZLibraryModels.swift
//  IyanZign
//
//  Local library values: signed records, downloaded/imported artifacts, the
//  activity ledger, and the three library segments.
//

import Foundation
import IyanZignCore

/// Library segments shown by the main library surface.
enum IZLibrarySegment: String, CaseIterable, Identifiable, Sendable {
    case signed
    case downloaded
    case imported

    var id: String { rawValue }

    var title: String {
        switch self {
        case .signed: return "Signed"
        case .downloaded: return "Downloaded"
        case .imported: return "Imported"
        }
    }

    var symbol: String {
        switch self {
        case .signed: return "checkmark.seal"
        case .downloaded: return "arrow.down.circle"
        case .imported: return "tray.and.arrow.down"
        }
    }
}

/// Where an artifact entered the library.
enum IZLibraryOrigin: String, Codable, Sendable {
    case downloaded
    case imported
}

/// One package or injectable artifact on disk.
struct IZLibraryArtifact: Identifiable, Sendable, Equatable {
    let id: String
    let url: URL
    let displayName: String
    let bundleIdentifier: String?
    let version: String?
    let buildNumber: String?
    let minimumOSVersion: String?
    let byteCount: Int64
    let modifiedAt: Date
    let isEncrypted: Bool
    let origin: IZLibraryOrigin

    var isPackage: Bool {
        url.pathExtension.lowercased() == "ipa"
    }

    var requiresNewerOS: Bool {
        guard let minimumOSVersion,
              let required = IZSemanticVersion(minimumOSVersion),
              let current = IZSemanticVersion({
                  let version = ProcessInfo.processInfo.operatingSystemVersion
                  return "\(version.majorVersion).\(version.minorVersion).\(version.patchVersion)"
              }()) else {
            return false
        }
        return required > current
    }
}

/// One entry in the library activity timeline.
struct IZActivityEvent: Identifiable, Codable, Sendable, Equatable {
    enum Kind: String, Codable, Sendable {
        case download
        case importFile
        case sign
        case install
        case remove
        case cleanup
        case update
        case failure
    }

    let id: UUID
    let kind: Kind
    let title: String
    let detail: String
    let occurredAt: Date
    let succeeded: Bool

    init(
        id: UUID = UUID(),
        kind: Kind,
        title: String,
        detail: String,
        occurredAt: Date = Date(),
        succeeded: Bool = true
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.detail = detail
        self.occurredAt = occurredAt
        self.succeeded = succeeded
    }
}

/// Reads enough of an `.ipa` to populate a library row without installing it.
actor IZArtifactIndexer {
    static let shared = IZArtifactIndexer()

    func inspect(_ url: URL, origin: IZLibraryOrigin) -> IZLibraryArtifact {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let byteCount = Int64(values?.fileSize ?? 0)
        let modified = values?.contentModificationDate ?? .distantPast
        var bundle: String?
        var version: String?
        var build: String?
        var minimumOS: String?
        var encrypted = false
        if url.pathExtension.lowercased() == "ipa",
           let data = try? Data(contentsOf: url),
           let entries = try? IZArchive.entries(in: data),
           let plistEntry = entries.first(where: {
               $0.path.hasPrefix("Payload/")
                   && $0.path.hasSuffix(".app/Info.plist")
                   && !$0.path.dropFirst("Payload/".count).dropLast("/Info.plist".count).contains("/")
           }),
           let plistData = try? IZArchive.extract(plistEntry, from: data),
           let fields = try? PropertyListSerialization.propertyList(
               from: plistData,
               format: nil
           ) as? [String: Any] {
            bundle = fields["CFBundleIdentifier"] as? String
            version = fields["CFBundleShortVersionString"] as? String
            build = fields["CFBundleVersion"] as? String
            minimumOS = fields["MinimumOSVersion"] as? String
            if let executable = fields["CFBundleExecutable"] as? String,
               let binaryEntry = entries.first(where: {
                   $0.path == plistEntry.path.replacingOccurrences(
                       of: "Info.plist",
                       with: "\(executable)"
                   )
               }),
               let binary = try? IZArchive.extract(binaryEntry, from: data) {
                encrypted = Self.hasEncryption(binary)
            }
        }
        return IZLibraryArtifact(
            id: url.path,
            url: url,
            displayName: url.deletingPathExtension().lastPathComponent,
            bundleIdentifier: bundle,
            version: version,
            buildNumber: build,
            minimumOSVersion: minimumOS,
            byteCount: byteCount,
            modifiedAt: modified,
            isEncrypted: encrypted,
            origin: origin
        )
    }

    private static func hasEncryption(_ data: Data) -> Bool {
        guard let slices = try? IZMachO.slices(in: data) else {
            return false
        }
        for slice in slices {
            guard slice.offset + slice.length <= data.count else {
                continue
            }
            let bytes = [UInt8](data.subdata(in: slice.offset..<(slice.offset + slice.length)))
            guard bytes.count >= 32 else {
                continue
            }
            let commandCount = Int(read32(bytes, 16))
            var offset = bytes.count > 0 && bytes[0] == 0xCF ? 32 : 28
            if bytes.prefix(4) == [0xCE, 0xFA, 0xED, 0xFE] {
                offset = 28
            }
            for _ in 0..<commandCount {
                guard offset + 24 <= bytes.count else {
                    break
                }
                let command = read32(bytes, offset)
                let size = Int(read32(bytes, offset + 4))
                guard size >= 8, offset + size <= bytes.count else {
                    break
                }
                if command == 0x21 || command == 0x2C, read32(bytes, offset + 16) != 0 {
                    return true
                }
                offset += size
            }
        }
        return false
    }

    private static func read32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= bytes.count else {
            return 0
        }
        return UInt32(bytes[offset])
            | UInt32(bytes[offset + 1]) << 8
            | UInt32(bytes[offset + 2]) << 16
            | UInt32(bytes[offset + 3]) << 24
    }
}
