//
//  LanguageAndAccessibilityView.swift
//  IyanZign
//
//  Language and accessibility preferences. The portal mirrors these settings
//  and renders right-to-left when the selected language requires it.
//

import SwiftUI

struct LanguageAndAccessibilityView: View {
    @AppStorage("IZLanguage")
    private var language = "system"
    @AppStorage("IZReduceMotion")
    private var reduceMotion = false
    @AppStorage("IZHapticFeedback")
    private var hapticFeedback = true

    var body: some View {
        Form {
            Section("Language") {
                Picker("Language", selection: $language) {
                    Text("System").tag("system")
                    Text("English").tag("en")
                    Text("বাংলা").tag("bn")
                    Text("Español").tag("es")
                    Text("العربی").tag("ar")
                    Text("日本語").tag("ja")
                    Text("Français").tag("fr")
                }
                Text("The release portal supports the same languages, including right-to-left layout.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Accessibility") {
                Toggle("Reduce motion", isOn: $reduceMotion)
                Toggle("Haptic feedback", isOn: $hapticFeedback)
                Text("System accessibility settings always take precedence over these controls.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("System") {
                #if os(iOS)
                Link(
                    "Open Accessibility settings",
                    destination: URL(string: UIApplication.openSettingsURLString)
                        ?? URL(fileURLWithPath: "/")
                )
                #else
                Text("Open System Settings → Accessibility for VoiceOver, display, and motion options.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                #endif
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Language & Accessibility")
    }
}

#Preview {
    NavigationStack {
        LanguageAndAccessibilityView()
    }
}
