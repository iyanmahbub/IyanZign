//
//  PackageXRayInspectorView.swift
//  IyanZign
//
//  Reads a package without installing it: bundle facts, SHA-256, code-directory
//  hash, encryption state, Info.plist, entitlements, and a one-tap cleaner.
//

import IyanZignCore
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

private struct IZPackageXRayReport: Sendable {
    let facts: IZBundleFacts
    let sha256: String
    let cdHash: String
    let isEncrypted: Bool
    let isSigned: Bool
    let architectures: [String]
    let frameworks: [String]
    let extensions: [String]
    let infoPlist: String
    let entitlements: String
}

private actor IZPackageXRay {
    func inspect(_ package: URL) async throws -> IZPackageXRayReport {
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("iyanzign-xray-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let data = try Data(contentsOf: package)
        try IZArchive.extractAll(data, to: work)
        let payload = work.appendingPathComponent("Payload", isDirectory: true)
        let entries = try FileManager.default.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)
        guard let bundle = entries.first(where: { $0.pathExtension == "app" }) else {
            throw IZError.signing("package has no application bundle")
        }
        let facts = try IZBundleFacts(bundle: bundle)
        let executable = try Data(contentsOf: bundle.appendingPathComponent(facts.executable))
        let slices = try IZMachO.slices(in: executable)
        var codeDirectory = Data()
        var encrypted = false
        var architectures: [String] = []
        for slice in slices {
            architectures.append(Self.architectureName(slice))
            guard slice.offset + slice.length <= executable.count else {
                continue
            }
            let sliceData = executable.subdata(in: slice.offset..<(slice.offset + slice.length))
            encrypted = encrypted || Self.hasEncryption(sliceData)
            if let slot = try? IZMachO.signatureSlot(in: sliceData),
               slot.dataOffset + slot.dataSize <= sliceData.count {
                let signature = sliceData.subdata(in: slot.dataOffset..<(slot.dataOffset + slot.dataSize))
                if let directory = Self.codeDirectory(in: signature) {
                    codeDirectory = directory
                    break
                }
            }
        }
        let digest = IZDigest.hexadecimal(IZDigest.hash(data, algorithm: .sha256))
        let cdHash = codeDirectory.isEmpty
            ? "Unsigned"
            : IZDigest.hexadecimal(IZDigest.hash(codeDirectory, algorithm: .sha256).prefix(20))
        let info = Self.pretty(facts.plist)
        let entitlements: String
        if let profileData = try? Data(contentsOf: bundle.appendingPathComponent("embedded.mobileprovision")),
           let profile = try? IZProvisioningProfile(data: profileData) {
            entitlements = Self.pretty(profile.entitlementsPlist)
        } else {
            entitlements = "No embedded provisioning profile."
        }
        return IZPackageXRayReport(
            facts: facts,
            sha256: digest,
            cdHash: cdHash,
            isEncrypted: encrypted,
            isSigned: !codeDirectory.isEmpty,
            architectures: architectures,
            frameworks: Self.frameworks(in: bundle),
            extensions: Self.extensions(in: bundle),
            infoPlist: info,
            entitlements: entitlements
        )
    }

    private static func pretty(_ data: Data) -> String {
        if let text = String(data: data, encoding: .utf8) {
            return text
        }
        return data.base64EncodedString()
    }

    private static func codeDirectory(in superBlob: Data) -> Data? {
        guard superBlob.count >= 12 else {
            return nil
        }
        let bytes = [UInt8](superBlob)
        func bigEndian(_ offset: Int) -> UInt32 {
            guard offset + 4 <= bytes.count else {
                return 0
            }
            return UInt32(bytes[offset]) << 24
                | UInt32(bytes[offset + 1]) << 16
                | UInt32(bytes[offset + 2]) << 8
                | UInt32(bytes[offset + 3])
        }
        guard bigEndian(0) == IZCodeDirectory.superBlobMagic else {
            return nil
        }
        let count = Int(bigEndian(8))
        guard count > 0, 12 + count * 8 <= bytes.count else {
            return nil
        }
        for index in 0..<count {
            let entry = 12 + index * 8
            let type = bigEndian(entry)
            let offset = Int(bigEndian(entry + 4))
            guard type == 0, offset + 8 <= bytes.count else {
                continue
            }
            guard bigEndian(offset) == IZCodeDirectory.directoryMagic else {
                continue
            }
            let length = Int(bigEndian(offset + 4))
            guard length > 0, offset + length <= bytes.count else {
                continue
            }
            return superBlob.subdata(in: offset..<(offset + length))
        }
        return nil
    }

    private static func architectureName(_ slice: IZMachOSlice) -> String {
        let capability = slice.cpuSubtype & 0xFF00_0000
        let subtype = slice.cpuSubtype & 0x00FF_FFFF
        switch slice.cpuType {
        case 0x0100_000C:
            return subtype == 2 || capability == 0x8000_0000 ? "arm64e" : "arm64"
        case 0x0200_000C:
            return "arm64_32"
        case 0x0100_0007:
            return "x86_64"
        case 12:
            return subtype == 9 ? "armv7s" : "armv7"
        case 0x8000_000C:
            return "armv8"
        default:
            return String(format: "cpu 0x%08x", slice.cpuType)
        }
    }

    private static func frameworks(in bundle: URL) -> [String] {
        let manager = FileManager.default
        let frameworks = bundle.appendingPathComponent("Frameworks", isDirectory: true)
        let entries = (try? manager.contentsOfDirectory(at: frameworks, includingPropertiesForKeys: nil)) ?? []
        return entries.map(\.lastPathComponent).sorted()
    }

    private static func extensions(in bundle: URL) -> [String] {
        let manager = FileManager.default
        let plugins = bundle.appendingPathComponent("PlugIns", isDirectory: true)
        let entries = (try? manager.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)) ?? []
        return entries.compactMap { url in
            let info = url.appendingPathComponent("Info.plist")
            guard let data = try? Data(contentsOf: info),
                  let fields = try? PropertyListSerialization.propertyList(
                      from: data,
                      format: nil
                  ) as? [String: Any],
                  let identifier = fields["CFBundleIdentifier"] as? String else {
                return url.lastPathComponent
            }
            return "\(url.lastPathComponent) · \(identifier)"
        }
        .sorted()
    }

    private static func hasEncryption(_ slice: Data) -> Bool {
        let bytes = [UInt8](slice)
        guard bytes.count >= 32 else {
            return false
        }
        func littleEndian(_ offset: Int) -> UInt32 {
            guard offset + 4 <= bytes.count else {
                return 0
            }
            return UInt32(bytes[offset])
                | UInt32(bytes[offset + 1]) << 8
                | UInt32(bytes[offset + 2]) << 16
                | UInt32(bytes[offset + 3]) << 24
        }
        let commandCount = Int(littleEndian(16))
        var offset = 32
        for _ in 0..<commandCount {
            guard offset + 24 <= bytes.count else {
                break
            }
            let command = littleEndian(offset)
            let size = Int(littleEndian(offset + 4))
            guard size >= 8, offset + size <= bytes.count else {
                break
            }
            if command == 0x21 || command == 0x2C {
                return littleEndian(offset + 16) != 0
            }
            offset += size
        }
        return false
    }
}

struct PackageXRayInspectorView: View {
    @State private var packageURL: URL?
    @State private var report: IZPackageXRayReport?
    @State private var infoText = ""
    @State private var entitlementsText = ""
    @State private var isPicking = false
    @State private var isWorking = false
    @State private var failure: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Button {
                    isPicking = true
                } label: {
                    Label(
                        packageURL == nil ? "Choose Package" : "Choose Another Package",
                        systemImage: "doc.viewfinder"
                    )
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                if isWorking {
                    ProgressView("Inspecting package…")
                }
                if let failure {
                    Text(failure)
                        .font(.footnote)
                        .foregroundStyle(.red)
                }
                if let report {
                    summary(report)
                    editor("Info.plist", text: $infoText)
                    editor("Entitlements", text: $entitlementsText)
                    HStack {
                        Button("Clean Incompatible Entitlements") {
                            cleanEntitlements()
                        }
                        .buttonStyle(.bordered)
                        Button("Copy Entitlements") {
                            copy(entitlementsText)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding()
        }
        .navigationTitle("Package X-Ray")
        .fileImporter(
            isPresented: $isPicking,
            allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]
        ) { result in
            if case .success(let url) = result {
                packageURL = url
                Task {
                    await inspect(url)
                }
            }
        }
    }

    private func summary(_ report: IZPackageXRayReport) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(report.facts.displayName)
                .font(.title3.weight(.semibold))
            LabeledContent("Bundle", value: report.facts.bundleIdentifier)
            LabeledContent("Version", value: "\(report.facts.version) (\(report.facts.buildNumber))")
            LabeledContent("Minimum OS", value: report.facts.minimumOSVersion)
            LabeledContent("Architectures", value: report.architectures.joined(separator: ", "))
            LabeledContent("Signature", value: report.isSigned ? "Signed" : "Unsigned")
            LabeledContent("FairPlay", value: report.isEncrypted ? "Encrypted" : "Not encrypted")
            if !report.frameworks.isEmpty {
                LabeledContent("Frameworks", value: report.frameworks.joined(separator: ", "))
            }
            if !report.extensions.isEmpty {
                LabeledContent("Extensions", value: report.extensions.joined(separator: ", "))
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("SHA-256")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(report.sha256)
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
                Text("CDHash")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Text(report.cdHash)
                    .font(.system(.caption2, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 16))
    }

    private func editor(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title)
                .font(.headline)
            TextEditor(text: text)
                .font(.system(.caption, design: .monospaced))
                .frame(minHeight: 160)
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(.quaternary)
                }
        }
    }

    private func inspect(_ url: URL) async {
        isWorking = true
        failure = nil
        defer { isWorking = false }
        let accessing = url.startAccessingSecurityScopedResource()
        defer {
            if accessing {
                url.stopAccessingSecurityScopedResource()
            }
        }
        do {
            let result = try await IZPackageXRay().inspect(url)
            report = result
            infoText = result.infoPlist
            entitlementsText = result.entitlements
        } catch {
            failure = IZDiagnostics.describe(error)
        }
    }

    private func cleanEntitlements() {
        guard let data = entitlementsText.data(using: .utf8),
              var fields = try? PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any] else {
            failure = "The entitlement editor is not a property list."
            return
        }
        fields.removeValue(forKey: "get-task-allow")
        fields.removeValue(forKey: "dynamic-codesigning")
        for key in fields.keys where key.hasPrefix("com.apple.private.") {
            fields.removeValue(forKey: key)
        }
        if let cleaned = try? PropertyListSerialization.data(
            fromPropertyList: fields,
            format: .xml,
            options: 0
        ), let text = String(data: cleaned, encoding: .utf8) {
            entitlementsText = text
        }
    }

    private func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
