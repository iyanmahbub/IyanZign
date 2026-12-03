//
//  IZAppModel+Presets.swift
//  IyanZign
//
//  Reusable pre-flight configurations. A preset never owns key material; it
//  stores only presentation, identity, injection, and compatibility choices.
//

import Foundation

extension IZAppModel {
    /// Save the current pre-flight values as a named preset.
    func savePreset(named name: String, configuration: IZPreFlightConfiguration) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            statusMessage = "Give the signing preset a name."
            return
        }
        let preset = IZSigningPreset(
            name: trimmed,
            displayNameSuffix: "",
            bundleIdentifierPrefix: configuration.bundleIdentifierPrefix,
            verifyRevocation: true,
            removeIncompatibleEntitlements: configuration.removeIncompatibleEntitlements,
            liquidGlassCompatibility: configuration.liquidGlassCompatibility
        )
        signingPresets.removeAll { $0.name.caseInsensitiveCompare(trimmed) == .orderedSame }
        signingPresets.append(preset)
        persistPresets()
        statusMessage = "Saved the \(trimmed) preset."
    }

    /// Apply a preset to a pre-flight configuration.
    func configuration(
        _ configuration: IZPreFlightConfiguration,
        applying preset: IZSigningPreset
    ) -> IZPreFlightConfiguration {
        var result = configuration
        result.bundleIdentifierPrefix = preset.bundleIdentifierPrefix
        result.removeIncompatibleEntitlements = preset.removeIncompatibleEntitlements
        result.liquidGlassCompatibility = preset.liquidGlassCompatibility
        return result
    }

    /// Remove a saved preset, leaving the built-in standard configuration.
    func removePreset(_ preset: IZSigningPreset) {
        signingPresets.removeAll { $0.id == preset.id }
        if signingPresets.isEmpty {
            signingPresets = [.standard]
        }
        persistPresets()
    }

    private func persistPresets() {
        guard let data = try? JSONEncoder().encode(signingPresets) else {
            return
        }
        UserDefaults.standard.set(data, forKey: Self.presetsKey)
    }
}
