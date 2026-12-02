//
//  IZPackagePreflight.swift
//  IyanZign
//
//  Applies the values chosen in the pre-flight sheet to a package before
//  signing: identity fields, design compatibility, icon artwork, entitlement
//  cleanup, and the injection matrix.
//

import Foundation
import IyanZignCore

struct IZPreFlightResult: Sendable {
    let packageURL: URL
    let entitlementsOverride: Data?
}

actor IZPackagePreflight {
    private let fileManager = FileManager.default

    func apply(
        package: URL,
        configuration: IZPreFlightConfiguration
    ) async throws -> IZPreFlightResult {
        let work = fileManager.temporaryDirectory
            .appendingPathComponent("iyanzign-preflight-\(UUID().uuidString)", isDirectory: true)
        try fileManager.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: work) }

        let payload = work.appendingPathComponent("Payload", isDirectory: true)
        try fileManager.createDirectory(at: payload, withIntermediateDirectories: true)
        let data = try Data(contentsOf: package)
        try IZArchive.extractAll(data, to: work)
        let bundle = try applicationBundle(in: payload)
        try rewriteInfo(in: bundle, configuration: configuration)
        if let icon = configuration.iconPNGData {
            try writeIcons(icon, into: bundle)
        }
        let entitlements = try cleanedEntitlements(
            in: bundle,
            enabled: configuration.removeIncompatibleEntitlements
        )
        try applyInjections(configuration.injections, into: bundle, work: work)
        let output = IZAppPaths.downloadsDirectory
            .appendingPathComponent("preflight-\(UUID().uuidString)")
            .appendingPathExtension("ipa")
        try fileManager.createDirectory(
            at: IZAppPaths.downloadsDirectory,
            withIntermediateDirectories: true
        )
        let archive = try IZArchive.archive(directoryAt: work)
        try archive.write(to: output, options: .atomic)
        return IZPreFlightResult(packageURL: output, entitlementsOverride: entitlements)
    }

    // MARK: - Bundle edits

    private func applicationBundle(in payload: URL) throws -> URL {
        let entries = try fileManager.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)
        guard let bundle = entries.first(where: { $0.pathExtension == "app" }) else {
            throw IZError.signing("package has no application bundle")
        }
        return bundle
    }

    private func rewriteInfo(in bundle: URL, configuration: IZPreFlightConfiguration) throws {
        let url = bundle.appendingPathComponent("Info.plist")
        let data = try Data(contentsOf: url)
        guard var fields = try PropertyListSerialization.propertyList(from: data, format: nil)
            as? [String: Any] else {
            throw IZError.signing("Info.plist is not a dictionary")
        }
        if !configuration.displayName.isEmpty {
            fields["CFBundleDisplayName"] = configuration.displayName
            fields["CFBundleName"] = configuration.displayName
        }
        if !configuration.bundleIdentifier.isEmpty {
            fields["CFBundleIdentifier"] = configuration.bundleIdentifier
        }
        if !configuration.version.isEmpty {
            fields["CFBundleShortVersionString"] = configuration.version
        }
        if !configuration.buildNumber.isEmpty {
            fields["CFBundleVersion"] = configuration.buildNumber
        }
        // The key selects the system compatibility surface. Disabling it lets
        // the package adopt the current design; enabling it keeps the legacy
        // metrics for applications that have not been audited yet.
        fields["UIDesignRequiresCompatibility"] = !configuration.liquidGlassCompatibility
        let encoded = try PropertyListSerialization.data(
            fromPropertyList: fields,
            format: .xml,
            options: 0
        )
        try encoded.write(to: url, options: .atomic)
    }

    private func writeIcons(_ data: Data, into bundle: URL) throws {
        let names = [
            "AppIcon60x60@2x.png",
            "AppIcon60x60@3x.png",
            "AppIcon76x76@2x~ipad.png"
        ]
        for name in names {
            try data.write(to: bundle.appendingPathComponent(name), options: .atomic)
        }
        let url = bundle.appendingPathComponent("Info.plist")
        let info = try Data(contentsOf: url)
        guard var fields = try PropertyListSerialization.propertyList(from: info, format: nil)
            as? [String: Any] else {
            return
        }
        let icons = ["CFBundlePrimaryIcon": ["CFBundleIconFiles": ["AppIcon60x60"]]]
        fields["CFBundleIcons"] = icons
        fields["CFBundleIcons~ipad"] = icons
        let encoded = try PropertyListSerialization.data(
            fromPropertyList: fields,
            format: .xml,
            options: 0
        )
        try encoded.write(to: url, options: .atomic)
    }

    private func cleanedEntitlements(in bundle: URL, enabled: Bool) throws -> Data? {
        guard enabled else {
            return nil
        }
        let profileURL = bundle.appendingPathComponent("embedded.mobileprovision")
        guard let profileData = try? Data(contentsOf: profileURL),
              let profile = try? IZProvisioningProfile(data: profileData),
              var fields = try PropertyListSerialization.propertyList(
                from: profile.entitlementsPlist,
                format: nil
              ) as? [String: Any] else {
            return nil
        }
        fields.removeValue(forKey: "get-task-allow")
        fields.removeValue(forKey: "dynamic-codesigning")
        for key in fields.keys where key.hasPrefix("com.apple.private.") {
            fields.removeValue(forKey: key)
        }
        return try PropertyListSerialization.data(
            fromPropertyList: fields,
            format: .xml,
            options: 0
        )
    }

    // MARK: - Injection

    private func applyInjections(
        _ selections: [IZInjectionSelection],
        into bundle: URL,
        work: URL
    ) throws {
        let frameworks = bundle.appendingPathComponent("Frameworks", isDirectory: true)
        try fileManager.createDirectory(at: frameworks, withIntermediateDirectories: true)
        let extensions = appExtensions(in: bundle)
        for selection in selections {
            let source = selection.url
            switch source.pathExtension.lowercased() {
            case "dylib":
                try injectLibraries(
                    [source],
                    selection: selection,
                    mainBundle: bundle,
                    extensions: extensions
                )
            case "deb":
                let libraries = try IZTweakInjector.libraries(
                    from: source,
                    workingDirectory: work
                )
                try injectLibraries(
                    libraries,
                    selection: selection,
                    mainBundle: bundle,
                    extensions: extensions
                )
            case "framework":
                try copyFramework(
                    source,
                    into: selection.appExtensionOnly ? extensions : [bundle],
                    selection: selection
                )
            case "bundle":
                let destination = bundle.appendingPathComponent(source.lastPathComponent)
                try replaceCopy(from: source, to: destination)
            default:
                throw IZError.unsupported("\(source.lastPathComponent) cannot be injected")
            }
        }
    }

    private func injectLibraries(
        _ libraries: [URL],
        selection: IZInjectionSelection,
        mainBundle: URL,
        extensions: [URL]
    ) throws {
        if selection.appExtensionOnly {
            for appExtension in extensions where shouldInject(into: appExtension, selection: selection) {
                let names = try IZTweakInjector.inject(
                    libraries,
                    into: appExtension,
                    weakLibraryNames: selection.weakLink
                        ? Set(libraries.map { $0.lastPathComponent })
                        : []
                )
                _ = names
            }
        } else {
            _ = try IZTweakInjector.inject(
                libraries,
                into: mainBundle,
                weakLibraryNames: selection.weakLink
                    ? Set(libraries.map { $0.lastPathComponent })
                    : []
            )
        }
    }

    private func copyFramework(
        _ source: URL,
        into bundles: [URL],
        selection: IZInjectionSelection
    ) throws {
        for bundle in bundles where bundle.pathExtension == "app"
            || shouldInject(into: bundle, selection: selection) {
            let weak = selection.weakLink
            let frameworks = bundle.appendingPathComponent("Frameworks", isDirectory: true)
            try fileManager.createDirectory(at: frameworks, withIntermediateDirectories: true)
            let destination = frameworks.appendingPathComponent(source.lastPathComponent)
            try replaceCopy(from: source, to: destination)
            let info = destination.appendingPathComponent("Info.plist")
            let executable: String
            if let data = try? Data(contentsOf: info),
               let fields = try PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any],
               let name = fields["CFBundleExecutable"] as? String {
                executable = name
            } else {
                executable = source.deletingPathExtension().lastPathComponent
            }
            let loadPath = "@executable_path/Frameworks/"
                + "\(source.lastPathComponent)/\(executable)"
            try patchMainExecutable(in: bundle, loadPath: loadPath, weak: weak)
        }
    }

    private func patchMainExecutable(in bundle: URL, loadPath: String, weak: Bool) throws {
        let facts = try IZBundleFacts(bundle: bundle)
        let executable = bundle.appendingPathComponent(facts.executable)
        let binary = try Data(contentsOf: executable)
        let slices = try IZMachO.slices(in: binary)
        var rewritten: [(slice: IZMachOSlice, data: Data)] = []
        for slice in slices {
            guard slice.offset + slice.length <= binary.count else {
                throw IZError.signing("slice lies outside the executable")
            }
            let sliceData = binary.subdata(in: slice.offset..<(slice.offset + slice.length))
            let patched = try IZMachO.appending(loadDylib: loadPath, to: sliceData, weak: weak)
            rewritten.append((slice, patched))
        }
        let output: Data
        if rewritten.count == 1, let only = rewritten.first {
            output = only.data
        } else {
            output = try IZMachO.universal(slices: rewritten)
        }
        try output.write(to: executable, options: .atomic)
    }

    private func shouldInject(
        into appExtension: URL,
        selection: IZInjectionSelection
    ) -> Bool {
        guard !selection.extensionBundleIdentifiers.isEmpty else {
            return true
        }
        let info = appExtension.appendingPathComponent("Info.plist")
        guard let data = try? Data(contentsOf: info),
              let fields = try? PropertyListSerialization.propertyList(from: data, format: nil)
                as? [String: Any],
              let identifier = fields["CFBundleIdentifier"] as? String else {
            return false
        }
        return selection.extensionBundleIdentifiers.contains(identifier)
    }

    private func appExtensions(in bundle: URL) -> [URL] {
        let plugins = bundle.appendingPathComponent("PlugIns", isDirectory: true)
        let entries = (try? fileManager.contentsOfDirectory(at: plugins, includingPropertiesForKeys: nil)) ?? []
        return entries.filter { $0.pathExtension == "appex" }
    }

    private func replaceCopy(from source: URL, to destination: URL) throws {
        if fileManager.fileExists(atPath: destination.path) {
            try fileManager.removeItem(at: destination)
        }
        try fileManager.copyItem(at: source, to: destination)
    }
}
