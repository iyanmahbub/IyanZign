//
//  IZPackagePreflight.swift
//  IyanZign
//
//  Applies the values chosen in the pre-flight sheet to a package before
//  signing: identity fields, design compatibility, icon artwork, entitlement
//  cleanup, and the injection matrix.
//

import Foundation
import ImageIO
import IyanZignCore
import UniformTypeIdentifiers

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
        try stripBundleContents(in: bundle, configuration: configuration)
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
            fields["CFBundleIdentifier"] = resolvedBundleIdentifier(from: configuration)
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
        if configuration.enablesFilesSharing {
            fields["UIFileSharingEnabled"] = true
            fields["LSSupportsOpeningDocumentsInPlace"] = true
            fields["UISupportsDocumentBrowser"] = true
        }
        let encoded = try PropertyListSerialization.data(
            fromPropertyList: fields,
            format: .xml,
            options: 0
        )
        try encoded.write(to: url, options: .atomic)
    }

    private func writeIcons(_ data: Data, into bundle: URL) throws {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
              image.width == image.height,
              image.width >= 120 else {
            throw IZError.invalidInput("icon artwork must be a square image of at least 120 pixels")
        }
        let sizes: [(String, Int)] = [
            ("AppIcon60x60@2x.png", 120),
            ("AppIcon60x60@3x.png", 180),
            ("AppIcon76x76@2x~ipad.png", 152),
            ("AppIcon83.5x83.5@2x~ipad.png", 167),
            ("AppIcon1024.png", 1024)
        ]
        for (name, side) in sizes {
            let rendered = try resizedPNG(image, side: side)
            try rendered.write(to: bundle.appendingPathComponent(name), options: .atomic)
        }
        let url = bundle.appendingPathComponent("Info.plist")
        let info = try Data(contentsOf: url)
        guard var fields = try PropertyListSerialization.propertyList(from: info, format: nil)
            as? [String: Any] else {
            return
        }
        let icons = [
            "CFBundlePrimaryIcon": [
                "CFBundleIconFiles": ["AppIcon60x60", "AppIcon76x76", "AppIcon83.5x83.5"]
            ]
        ]
        fields["CFBundleIcons"] = icons
        fields["CFBundleIcons~ipad"] = icons
        let encoded = try PropertyListSerialization.data(
            fromPropertyList: fields,
            format: .xml,
            options: 0
        )
        try encoded.write(to: url, options: .atomic)
    }

    private func resizedPNG(_ image: CGImage, side: Int) throws -> Data {
        guard let context = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else {
            throw IZError.io("icon surface could not be created")
        }
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: side, height: side))
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
        guard let rendered = context.makeImage() else {
            throw IZError.io("icon could not be rendered")
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            output as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw IZError.io("icon encoder could not be created")
        }
        CGImageDestinationAddImage(destination, rendered, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw IZError.io("icon could not be encoded")
        }
        return output as Data
    }

    private func resolvedBundleIdentifier(from configuration: IZPreFlightConfiguration) -> String {
        var value = configuration.bundleIdentifier
        if !configuration.bundleIdentifierPrefix.isEmpty {
            let prefix = configuration.bundleIdentifierPrefix.hasSuffix(".")
                ? configuration.bundleIdentifierPrefix
                : "\(configuration.bundleIdentifierPrefix)."
            if !value.hasPrefix(prefix) {
                value = prefix + value
            }
        }
        if !configuration.bundleIdentifierSuffix.isEmpty {
            let suffix = configuration.bundleIdentifierSuffix.hasPrefix(".")
                ? configuration.bundleIdentifierSuffix
                : ".\(configuration.bundleIdentifierSuffix)"
            if !value.hasSuffix(suffix) {
                value += suffix
            }
        }
        return value
    }

    private func stripBundleContents(in bundle: URL, configuration: IZPreFlightConfiguration) throws {
        if configuration.removeWatchApps {
            for name in ["Watch", "WatchKit", "Complications"] {
                let url = bundle.appendingPathComponent(name, isDirectory: true)
                if fileManager.fileExists(atPath: url.path) {
                    try fileManager.removeItem(at: url)
                }
            }
        }
        if configuration.removeExtensions {
            for name in ["PlugIns", "Extensions"] {
                let url = bundle.appendingPathComponent(name, isDirectory: true)
                if fileManager.fileExists(atPath: url.path) {
                    try fileManager.removeItem(at: url)
                }
            }
        }
        if configuration.removeUnusedLanguages {
            let keep = Set(Bundle.main.preferredLocalizations + ["en", "bn", "Base"])
            let contents = try fileManager.contentsOfDirectory(
                at: bundle,
                includingPropertiesForKeys: nil
            )
            for url in contents where url.pathExtension == "lproj" {
                let language = url.deletingPathExtension().lastPathComponent
                if !keep.contains(language) {
                    try fileManager.removeItem(at: url)
                }
            }
        }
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
