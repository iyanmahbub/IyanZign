//
//  PreFlightModifierView.swift
//  IyanZign
//
//  The sheet shown before a package enters the signing queue. Every choice is
//  explicit and reversible: identity, design compatibility, icon, entitlement
//  cleanup, and the injection matrix.
//

import IyanZignCore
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

    @State private var configuration: IZPreFlightConfiguration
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
                Section("Identity") {
                    TextField("Display name", text: $configuration.displayName)
                    TextField("Bundle identifier", text: $configuration.bundleIdentifier)
                        .autocorrectionDisabled()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        #endif
                    TextField("Version", text: $configuration.version)
                    TextField("Build", text: $configuration.buildNumber)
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
                ToolbarItem(placement: .confirmationAction) {
                    Button("Apply") {
                        onSave(configuration)
                        dismiss()
                    }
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
        configuration.iconPNGData = square.pngData()
        #else
        configuration.iconPNGData = data
        #endif
        statusMessage = "Icon artwork is ready."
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
