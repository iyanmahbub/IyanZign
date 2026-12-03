//
//  ThemeAndIconPickerView.swift
//  IyanZign
//
//  Appearance selection: system, light, dark, and true-black OLED. The icon
//  picker previews the generated adaptive icon family.
//

import SwiftUI

enum IZThemeChoice: String, CaseIterable, Identifiable, Sendable {
    case system
    case light
    case dark
    case oled
    case tinted
    case liquidGlass

    var id: String { rawValue }

    var title: String {
        switch self {
        case .system: "System"
        case .light: "Light"
        case .dark: "Dark"
        case .oled: "OLED Black"
        case .tinted: "Tinted"
        case .liquidGlass: "Liquid Glass"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark, .oled, .tinted, .liquidGlass: .dark
        }
    }
}

struct ThemeAndIconPickerView: View {
    @AppStorage("IZThemeChoice")
    private var storedTheme = IZThemeChoice.system.rawValue

    private var selection: Binding<IZThemeChoice> {
        Binding(
            get: { IZThemeChoice(rawValue: storedTheme) ?? .system },
            set: { storedTheme = $0.rawValue }
        )
    }

    var body: some View {
        Form {
            Section("Appearance") {
                Picker("Theme", selection: selection) {
                    ForEach(IZThemeChoice.allCases) {
                        Text($0.title).tag($0)
                    }
                }
                Text(
                    "OLED Black removes every trace of background light. Tinted uses a restrained "
                        + "violet surface, and Liquid Glass layers native materials over a deep canvas."
                )
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }
            Section("Icon") {
                HStack(spacing: 16) {
                    Image(systemName: "app.fill")
                        .font(.system(size: 42))
                        .foregroundStyle(IZDesign.accent)
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Adaptive IyanZign mark")
                            .font(.headline)
                        Text(
                            "Light, Dark, Tinted, Clear, and the complete macOS set " +
                            "are generated from one vector source."
                        )
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(.vertical, 4)
            }
            Section("Preview") {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(IZDesign.palette(for: selection.wrappedValue).canvas)
                    .background(
                        IZDesign.palette(for: selection.wrappedValue).usesGlass
                            ? AnyShapeStyle(.ultraThinMaterial)
                            : AnyShapeStyle(Color.primary.opacity(0.06)),
                        in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                    )
                    .frame(height: 96)
                    .overlay {
                        Text(selection.wrappedValue.title)
                            .foregroundStyle(selection.wrappedValue == .oled ? Color.white : Color.primary)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(IZDesign.cardStroke, lineWidth: 1)
                    }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Theme & Icon")
    }
}

#Preview {
    NavigationStack {
        ThemeAndIconPickerView()
    }
}
