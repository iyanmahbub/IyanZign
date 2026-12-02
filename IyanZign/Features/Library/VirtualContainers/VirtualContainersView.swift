//
//  VirtualContainersView.swift
//  IyanZign
//
//  Virtual containers: side-by-side installations with isolated data, per-app
//  signing presets, cloning, the file browser, and the optional performance
//  overlay. Every action runs through the runtime model.
//

import IyanZignCore
import SwiftUI

struct VirtualContainersView: View {
    @Environment(IZAppModel.self)
    private var model

    @State private var isShowingHUD = false
    @State private var isShowingDock = false
    @State private var browserApp: IZVirtualApp?
    @State private var cloneApp: IZVirtualApp?
    @State private var isCloningWithData = false
    @State private var presets: [String: IZSigningPreset] = [:]
    @State private var editingPresetApp: IZVirtualApp?

    var body: some View {
        List {
            Section("Containers (\(model.applications.count))") {
                if model.applications.isEmpty {
                    ContentUnavailableView(
                        "No containers",
                        systemImage: "shippingbox",
                        description: Text("Install a signed package to create an isolated container.")
                    )
                } else {
                    ForEach(model.applications) { app in
                        containerRow(app)
                    }
                }
            }
            Section("Overlays") {
                Toggle("Performance HUD", isOn: $isShowingHUD)
                Toggle("Floating dock", isOn: $isShowingDock)
            }
            Section("Status") {
                Text(model.statusMessage)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
        }
        .navigationTitle("Virtual Containers")
        .overlay(alignment: .bottomTrailing) {
            if isShowingDock {
                FloatingPiPDockOverlay()
                    .environment(model)
                    .padding()
            }
        }
        .overlay(alignment: .top) {
            if isShowingHUD {
                IZResourceHUDView()
                    .padding(.top, 8)
            }
        }
        .task {
            await model.refresh()
            loadPresets()
        }
        .sheet(item: $browserApp) { app in
            NavigationStack {
                ContainerFileBrowserView(
                    root: IZAppPaths.runtimeRoot.appendingPathComponent(app.containerPath)
                )
            }
        }
        .sheet(item: $editingPresetApp) { app in
            IZSigningPresetEditor(preset: preset(for: app)) { updated in
                presets[app.bundleIdentifier] = updated
                savePresets()
            }
        }
        .confirmationDialog(
            "Clone this container?",
            isPresented: Binding(
                get: { cloneApp != nil },
                set: { presented in
                    if !presented {
                        cloneApp = nil
                    }
                }
            ),
            presenting: cloneApp
        ) { app in
            Button("Clone with a fresh container") {
                Task {
                    await model.clone(app, copyContainer: false)
                }
            }
            Button("Clone with its data") {
                Task {
                    await model.clone(app, copyContainer: true)
                }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    private func containerRow(_ app: IZVirtualApp) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(app.displayName)
                        .font(.subheadline.weight(.medium))
                    Text(app.bundleIdentifier)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text(app.sourceBundleIdentifier)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                Spacer(minLength: 8)
                Button("Launch") {
                    Task {
                        await model.launch(app)
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            HStack(spacing: 8) {
                Button("Clone") {
                    cloneApp = app
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Button("Files") {
                    browserApp = app
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Button("Preset: \(preset(for: app).name)") {
                    editingPresetApp = app
                }
                .buttonStyle(.borderless)
                .font(.caption)
                Spacer(minLength: 0)
                Button("Remove", role: .destructive) {
                    Task {
                        await model.remove(app)
                    }
                }
                .buttonStyle(.borderless)
                .font(.caption)
            }
        }
        .padding(.vertical, 4)
    }

    private func preset(for app: IZVirtualApp) -> IZSigningPreset {
        presets[app.bundleIdentifier] ?? .standard
    }

    private func loadPresets() {
        guard let data = UserDefaults.standard.data(forKey: "IZSigningPresets"),
              let decoded = try? JSONDecoder().decode([String: IZSigningPreset].self, from: data) else {
            return
        }
        presets = decoded
    }

    private func savePresets() {
        if let data = try? JSONEncoder().encode(presets) {
            UserDefaults.standard.set(data, forKey: "IZSigningPresets")
        }
    }
}

/// Editor for one reusable signing configuration.
private struct IZSigningPresetEditor: View {
    @Environment(\.dismiss)
    private var dismiss

    @State private var preset: IZSigningPreset
    let onSave: (IZSigningPreset) -> Void

    init(preset: IZSigningPreset, onSave: @escaping (IZSigningPreset) -> Void) {
        _preset = State(initialValue: preset)
        self.onSave = onSave
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Preset") {
                    TextField("Name", text: $preset.name)
                    TextField("Display name suffix", text: $preset.displayNameSuffix)
                    TextField("Bundle identifier prefix", text: $preset.bundleIdentifierPrefix)
                }
                Section("Behavior") {
                    Toggle("Verify revocation", isOn: $preset.verifyRevocation)
                    Toggle("Remove incompatible entitlements", isOn: $preset.removeIncompatibleEntitlements)
                    Toggle("Design compatibility", isOn: $preset.liquidGlassCompatibility)
                }
            }
            .navigationTitle("Signing preset")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        onSave(preset)
                        dismiss()
                    }
                }
            }
        }
    }
}
