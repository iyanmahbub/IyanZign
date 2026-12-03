//
//  ThemeTokens.swift
//  IyanZign
//
//  Shared visual primitives. Feature views compose these tokens instead of
//  inventing their own corner radii, strokes, and accent treatments.
//

import SwiftUI

/// Palette derived from the selected appearance.
struct IZThemePalette: Sendable {
    let accent: Color
    let canvas: Color
    let cardFill: Color
    let cardStroke: Color
    let usesGlass: Bool
}

enum IZDesign {
    static let accent = Color(red: 0.22, green: 0.74, blue: 0.97)
    static let cardCornerRadius: CGFloat = 18
    static let cardStroke = Color.primary.opacity(0.12)
    static let cardFill = Color.primary.opacity(0.045)
    static let sectionSpacing: CGFloat = 18

    static func palette(for theme: IZThemeChoice) -> IZThemePalette {
        switch theme {
        case .system:
            return IZThemePalette(
                accent: accent,
                canvas: .clear,
                cardFill: cardFill,
                cardStroke: cardStroke,
                usesGlass: false
            )
        case .light:
            return IZThemePalette(
                accent: Color(red: 0.08, green: 0.48, blue: 0.72),
                canvas: Color(red: 0.96, green: 0.97, blue: 0.99),
                cardFill: .white.opacity(0.78),
                cardStroke: .black.opacity(0.1),
                usesGlass: false
            )
        case .dark:
            return IZThemePalette(
                accent: accent,
                canvas: Color(red: 0.06, green: 0.07, blue: 0.1),
                cardFill: .white.opacity(0.055),
                cardStroke: .white.opacity(0.13),
                usesGlass: false
            )
        case .oled:
            return IZThemePalette(
                accent: Color(red: 0.38, green: 0.86, blue: 1),
                canvas: .black,
                cardFill: Color(white: 0.035),
                cardStroke: .white.opacity(0.16),
                usesGlass: false
            )
        case .tinted:
            return IZThemePalette(
                accent: Color(red: 0.66, green: 0.42, blue: 1),
                canvas: Color(red: 0.1, green: 0.065, blue: 0.16),
                cardFill: Color(red: 0.66, green: 0.42, blue: 1).opacity(0.1),
                cardStroke: Color(red: 0.75, green: 0.58, blue: 1).opacity(0.28),
                usesGlass: false
            )
        case .liquidGlass:
            return IZThemePalette(
                accent: Color(red: 0.4, green: 0.85, blue: 1),
                canvas: Color(red: 0.035, green: 0.06, blue: 0.1),
                cardFill: .white.opacity(0.08),
                cardStroke: .white.opacity(0.24),
                usesGlass: true
            )
        }
    }
}

/// Applies the selected canvas and accent at the root while native controls
/// retain their platform materials.
struct IZThemedRoot: ViewModifier {
    @AppStorage("IZThemeChoice")
    private var storedTheme = IZThemeChoice.system.rawValue

    private var theme: IZThemeChoice {
        IZThemeChoice(rawValue: storedTheme) ?? .system
    }

    func body(content: Content) -> some View {
        let palette = IZDesign.palette(for: theme)
        content
            .tint(palette.accent)
            .background(palette.canvas.ignoresSafeArea())
    }
}

extension View {
    func izThemedRoot() -> some View {
        modifier(IZThemedRoot())
    }
}
