//
//  PreFlightModifierView.swift
//  IyanZign
//
//  The sheet shown before a package enters the signing queue. Every choice is
//  explicit and reversible: identity, design compatibility, icon, entitlement
//  cleanup, and the injection matrix.
//

import IyanZignCore
import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers
#if os(iOS)
import UIKit
#endif

struct PreFlightModifierView: View {
    let packageURL: URL
    let onSave: (IZPreFlightConfiguration) -> Void

    @Environment(\.dismiss)
    private var dismiss
    @Environment(IZAppModel.self)
    private var model

    @State private var configuration: IZPreFlightConfiguration
    @State private var presetName = ""
    @State private var isSavingPreset = false
    @State private var selectedPhoto: PhotosPickerItem?
    @State private var isImportingInjection = false
    @State private var statusMessage = ""

    init(
        packageURL: URL,
        initialConfiguration: IZPreFlightConfiguration = .standard,
        onSave: @escaping (IZPreFlightConfiguration) -> Void
    ) {
        self.packageURL = packageURL
        self.onSave = onSave
        _configuration = State(initialValue: initialConfiguration)
    }

    var body: some View {
        NavigationStack {
            Form {
                previewSection
                Section("Identity") {
                    TextField("Display name", text: $configuration.displayName)
                    TextField("Bundle identifier", text: $configuration.bundleIdentifier)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    TextField("Bundle ID prefix", text: $configuration.bundleIdentifierPrefix)
                        .autocorrectionDisabled()
                    TextField("Bundle ID suffix", text: $configuration.bundleIdentifierSuffix)
                        .autocorrectionDisabled()
                    knownIdentifierMenu
                    TextField("Version", text: $configuration.version)
                    TextField("Build", text: $configuration.buildNumber)
                        .font(.body.monospacedDigit())
                }
                Section("Bundle contents") {
                    Toggle("Strip Watch applications", isOn: $configuration.removeWatchApps)
                    Toggle("Strip application extensions", isOn: $configuration.removeExtensions)
                    Toggle("Strip unused languages", isOn: $configuration.removeUnusedLanguages)
                    Toggle("Enable Files sharing", isOn: $configuration.enablesFilesSharing)
                }
                Section("Compatibility") {
                    Toggle("iOS 26 / 27 Liquid Glass compatibility", isOn: $configuration.liquidGlassCompatibility)
                    Toggle("Remove incompatible entitlements", isOn: $configuration.removeIncompatibleEntitlements)
                    Text(
                        "Compatibility writes the design-surface key into Info.plist and cleans "
                            + "private entitlement keys before signing."
                    )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Section("Photo to App Icon") {
                    let iconTitle = configuration.iconPNGData == nil
                        ? "Choose Photo"
                        : "Replace Selected Photo"
                    PhotosPicker(selection: $selectedPhoto, matching: .images) {
                        Label(iconTitle, systemImage: "photo.on.rectangle")
                    }
                    if configuration.iconPNGData != nil {
                        Button("Remove Custom Icon", role: .destructive) {
                            configuration.iconPNGData = nil
                            selectedPhoto = nil
                        }
                    }
                }
                Section("Injection Matrix") {
                    if configuration.injections.isEmpty {
                        Text("Add dynamic libraries, archives, frameworks, or bundles.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach($configuration.injections) { $injection in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(injection.url.lastPathComponent)
                                    .font(.subheadline.weight(.medium))
                                    .lineLimit(1)
                                Toggle("Weak link", isOn: $injection.weakLink)
                                Toggle("Application extensions only", isOn: $injection.appExtensionOnly)
                            }
                            .padding(.vertical, 4)
                        }
                        .onDelete { offsets in
                            configuration.injections.remove(atOffsets: offsets)
                        }
                    }
                    Button {
                        isImportingInjection = true
                    } label: {
                        Label("Add .dylib / .deb / .framework / .bundle", systemImage: "plus")
                    }
                }
                if !statusMessage.isEmpty {
                    Section("Status") {
                        Text(statusMessage)
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .navigationTitle("Pre-Flight")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Menu {
                        ForEach(model.signingPresets) { preset in
                            Button(preset.name) {
                                configuration = model.configuration(configuration, applying: preset)
                                statusMessage = "Applied the \(preset.name) preset."
                            }
                        }
                        Divider()
                        Button("Save current as preset") {
                            isSavingPreset = true
                        }
                    } label: {
                        Label("Presets", systemImage: "slider.horizontal.3")
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        onSave(configuration)
                        dismiss()
                    }
                }
            }
            .alert("Save Signing Preset", isPresented: $isSavingPreset) {
                TextField("Name", text: $presetName)
                Button("Save") {
                    model.savePreset(named: presetName, configuration: configuration)
                    presetName = ""
                }
                Button("Cancel", role: .cancel) {
                    presetName = ""
                }
            }
            .onChange(of: selectedPhoto) { _, item in
                Task {
                    await loadPhoto(item)
                }
            }
            .fileImporter(
                isPresented: $isImportingInjection,
                allowedContentTypes: [.item],
                allowsMultipleSelection: true
            ) { result in
                if case .success(let urls) = result {
                    importInjections(urls)
                }
            }
        }
    }

    private var previewSection: some View {
        Section("Live preview") {
            HStack(spacing: 14) {
                if let data = configuration.iconPNGData, let image = platformImage(data) {
                    image
                        .resizable()
                        .scaledToFill()
                        .frame(width: 64, height: 64)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                } else {
                    Image(systemName: "app.fill")
                        .font(.system(size: 44))
                        .foregroundStyle(.tint)
                        .frame(width: 64, height: 64)
                        .background(.quaternary, in: RoundedRectangle(cornerRadius: 14))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(configuration.displayName.isEmpty ? "Application" : configuration.displayName)
                        .font(.headline)
                        .lineLimit(1)
                    Text(configuration.bundleIdentifier.isEmpty ? "Bundle identifier" : configuration.bundleIdentifier)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(configuration.version.isEmpty ? "Version" : configuration.version)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private var knownIdentifierMenu: some View {
        Menu("Use a known Bundle ID") {
            ForEach(model.applications) { app in
                Button(app.sourceBundleIdentifier) {
                    configuration.bundleIdentifier = app.sourceBundleIdentifier
                }
            }
            if model.applications.isEmpty {
                Button("No installed identifiers") {}
                    .disabled(true)
            }
        }
        .font(.footnote)
    }

    private func platformImage(_ data: Data) -> Image? {
        #if os(iOS)
        guard let image = UIImage(data: data) else {
            return nil
        }
        return Image(uiImage: image)
        #elseif os(macOS)
        guard let image = NSImage(data: data) else {
            return nil
        }
        return Image(nsImage: image)
        #else
        return nil
        #endif
    }

    private func loadPhoto(_ item: PhotosPickerItem?) async {
        guard let item else {
            return
        }
        guard let data = try? await item.loadTransferable(type: Data.self) else {
            statusMessage = "The selected photo could not be read."
            return
        }
        #if os(iOS)
        guard let image = UIImage(data: data) else {
            statusMessage = "The selected item is not an image."
            return
        }
        let side: CGFloat = 180
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: side, height: side))
        let square = renderer.image { context in
            let source = image.size
            let scale = max(side / source.width, side / source.height)
            let size = CGSize(width: source.width * scale, height: source.height * scale)
            let origin = CGPoint(x: (side - size.width) / 2, y: (side - size.height) / 2)
            UIColor.systemBackground.setFill()
            context.fill(CGRect(origin: .zero, size: CGSize(width: side, height: side)))
            image.draw(in: CGRect(origin: origin, size: size))
        }
        let png = square.pngData()
        configuration.iconPNGData = png
        #else
        configuration.iconPNGData = data
        #endif
        if let data = configuration.iconPNGData {
            statusMessage = iconValidation(data)
        }
    }

    private func iconValidation(_ data: Data) -> String {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            return "The selected artwork is not a readable image."
        }
        guard image.width == image.height, image.width >= 120 else {
            configuration.iconPNGData = nil
            return "Icon must be square and at least 120 pixels. Choose another image."
        }
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast:
            return "Icon artwork is ready."
        default:
            return "Icon is square; its transparent background will be flattened for every required size."
        }
    }

    private func importInjections(_ urls: [URL]) {
        for url in urls {
            let destination = IZAppPaths.injectionVaultDirectory
                .appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            do {
                try FileManager.default.createDirectory(
                    at: IZAppPaths.injectionVaultDirectory,
                    withIntermediateDirectories: true
                )
                if FileManager.default.fileExists(atPath: destination.path) {
                    try FileManager.default.removeItem(at: destination)
                }
                let accessing = url.startAccessingSecurityScopedResource()
                defer {
                    if accessing {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                try FileManager.default.copyItem(at: url, to: destination)
                configuration.injections.append(IZInjectionSelection(path: destination.path))
            } catch {
                statusMessage = IZDiagnostics.describe(error)
            }
        }
    }
}
