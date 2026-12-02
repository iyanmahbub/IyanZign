//
//  TweakVaultInjectorView.swift
//  IyanZign
//
//  A reusable vault of dynamic libraries, archives, frameworks, and bundles.
//  Selections become the per-extension injection matrix applied by the
//  pre-flight pipeline before signing.
//

import IyanZignCore
import SwiftUI
import UniformTypeIdentifiers

private actor IZPackageExtensionReader {
    func extensions(in package: URL) async throws -> [String] {
        let work = FileManager.default.temporaryDirectory
            .appendingPathComponent("iyanzign-extensions-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: work) }
        let data = try Data(contentsOf: package)
        try IZArchive.extractAll(data, to: work)
        let payload = work.appendingPathComponent("Payload", isDirectory: true)
        let apps = try FileManager.default.contentsOfDirectory(at: payload, includingPropertiesForKeys: nil)
        guard let app = apps.first(where: { $0.pathExtension == "app" }) else {
            return []
        }
        let plugins = app.appendingPathComponent("PlugIns", isDirectory: true)
        let extensions = (try? FileManager.default.contentsOfDirectory(
            at: plugins,
            includingPropertiesForKeys: nil
        )) ?? []
        return extensions.compactMap { url in
            let info = url.appendingPathComponent("Info.plist")
            guard let data = try? Data(contentsOf: info),
                  let fields = try? PropertyListSerialization.propertyList(from: data, format: nil)
                    as? [String: Any] else {
                return nil
            }
            return fields["CFBundleIdentifier"] as? String
        }
        .sorted()
    }
}

struct TweakVaultInjectorView: View {
    @Environment(IZAppModel.self)
    private var model

    @State private var libraries: [URL] = []
    @State private var selections: [IZInjectionSelection] = []
    @State private var availableExtensions: [String] = []
    @State private var isImportingLibrary = false
    @State private var isPickingPackage = false
    @State private var isPreFlightPresented = false
    @State private var packageURL: URL?

    private let initialLibrary: URL?

    init(initialLibrary: URL? = nil) {
        self.initialLibrary = initialLibrary
    }

    var body: some View {
        List {
            Section("Vault") {
                if libraries.isEmpty {
                    ContentUnavailableView(
                        "No injection artifacts",
                        systemImage: "shippingbox",
                        description: Text("Add .dylib, .deb, .framework, or .bundle items.")
                    )
                } else {
                    ForEach(libraries, id: \.path) { library in
                        libraryRow(library)
                    }
                    .onDelete { offsets in
                        for index in offsets where libraries.indices.contains(index) {
                            remove(libraries[index])
                        }
                    }
                }
                Button {
                    isImportingLibrary = true
                } label: {
                    Label("Add Artifacts", systemImage: "plus")
                }
            }
            Section("Selected Matrix") {
                if selections.isEmpty {
                    Text("Select artifacts to build an injection matrix.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach($selections) { $selection in
                        VStack(alignment: .leading, spacing: 6) {
                            Text(selection.url.lastPathComponent)
                                .font(.subheadline.weight(.medium))
                            Toggle("Weak link", isOn: $selection.weakLink)
                            Toggle("Application extensions only", isOn: $selection.appExtensionOnly)
                            if selection.appExtensionOnly {
                                if availableExtensions.isEmpty {
                                    Text("Choose a package to discover its extensions.")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                } else {
                                    ForEach(availableExtensions, id: \.self) { identifier in
                                        Toggle(identifier, isOn: extensionBinding($selection, identifier))
                                            .font(.caption)
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }
            }
            Section {
                Button("Inject into Package") {
                    isPickingPackage = true
                }
                .disabled(selections.isEmpty)
            }
        }
        .navigationTitle("Tweak Vault")
        .task {
            loadVault()
            if let initialLibrary {
                addSelection(for: initialLibrary)
            }
        }
        .fileImporter(
            isPresented: $isImportingLibrary,
            allowedContentTypes: [.item],
            allowsMultipleSelection: true
        ) { result in
            if case .success(let urls) = result {
                importLibraries(urls)
            }
        }
        .fileImporter(
            isPresented: $isPickingPackage,
            allowedContentTypes: [UTType(filenameExtension: "ipa") ?? .data]
        ) { result in
            if case .success(let url) = result {
                packageURL = url
                Task {
                    availableExtensions = (try? await IZPackageExtensionReader().extensions(in: url)) ?? []
                    isPreFlightPresented = true
                }
            }
        }
        .sheet(isPresented: $isPreFlightPresented) {
            if let packageURL {
                PreFlightModifierView(
                    packageURL: packageURL,
                    initialConfiguration: IZPreFlightConfiguration(injections: selections)
                ) { configuration in
                    model.enqueueConfiguredPackage(at: packageURL, configuration: configuration)
                }
            }
        }
    }

    private func libraryRow(_ library: URL) -> some View {
        let isSelected = selections.contains { $0.path == library.path }
        return HStack {
            Image(systemName: symbol(for: library))
                .foregroundStyle(.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text(library.lastPathComponent)
                    .lineLimit(1)
                Text(library.pathExtension.uppercased())
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button(isSelected ? "Remove" : "Select") {
                if isSelected {
                    selections.removeAll { $0.path == library.path }
                } else {
                    addSelection(for: library)
                }
            }
            .buttonStyle(.borderless)
        }
    }

    private func extensionBinding(
        _ selection: Binding<IZInjectionSelection>,
        _ identifier: String
    ) -> Binding<Bool> {
        Binding(
            get: {
                selection.wrappedValue.extensionBundleIdentifiers.contains(identifier)
            },
            set: { enabled in
                if enabled {
                    if !selection.wrappedValue.extensionBundleIdentifiers.contains(identifier) {
                        selection.wrappedValue.extensionBundleIdentifiers.append(identifier)
                    }
                } else {
                    selection.wrappedValue.extensionBundleIdentifiers.removeAll { $0 == identifier }
                }
            }
        )
    }

    private func symbol(for url: URL) -> String {
        switch url.pathExtension.lowercased() {
        case "dylib": return "curlybraces"
        case "deb": return "archivebox"
        case "framework": return "shippingbox"
        case "bundle": return "square.grid.2x2"
        default: return "doc"
        }
    }

    private func loadVault() {
        let directory = IZAppPaths.injectionVaultDirectory
        let contents = (try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil
        )) ?? []
        libraries = contents.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    private func addSelection(for url: URL) {
        guard !selections.contains(where: { $0.path == url.path }) else {
            return
        }
        selections.append(IZInjectionSelection(path: url.path))
    }

    private func importLibraries(_ urls: [URL]) {
        for url in urls {
            let destination = IZAppPaths.injectionVaultDirectory
                .appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            do {
                try FileManager.default.createDirectory(
                    at: IZAppPaths.injectionVaultDirectory,
                    withIntermediateDirectories: true
                )
                let accessing = url.startAccessingSecurityScopedResource()
                defer {
                    if accessing {
                        url.stopAccessingSecurityScopedResource()
                    }
                }
                try FileManager.default.copyItem(at: url, to: destination)
                addSelection(for: destination)
            } catch {
                model.statusMessage = IZDiagnostics.describe(error)
            }
        }
        loadVault()
    }

    private func remove(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        selections.removeAll { $0.path == url.path }
        loadVault()
    }
}

#Preview {
    NavigationStack {
        TweakVaultInjectorView()
            .environment(IZAppModel())
    }
}
