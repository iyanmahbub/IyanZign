//
//  GlassCardContainer.swift
//  IyanZign
//
//  Bordered, material-friendly containers shared by feature surfaces.
//

import SwiftUI

struct GlassCardContainer<Content: View>: View {
    private let content: Content

    init(@ViewBuilder content: () -> Content) {
        self.content = content()
    }

    var body: some View {
        content.izBorderedCard()
    }
}

struct IZBorderedCard: ViewModifier {
    var padding: CGFloat = 18

    @AppStorage("IZThemeChoice")
    private var storedTheme = IZThemeChoice.system.rawValue

    func body(content: Content) -> some View {
        let palette = IZDesign.palette(for: IZThemeChoice(rawValue: storedTheme) ?? .system)
        content
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                if palette.usesGlass {
                    RoundedRectangle(cornerRadius: IZDesign.cardCornerRadius, style: .continuous)
                        .fill(.ultraThinMaterial)
                } else {
                    RoundedRectangle(cornerRadius: IZDesign.cardCornerRadius, style: .continuous)
                        .fill(palette.cardFill)
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: IZDesign.cardCornerRadius, style: .continuous)
                    .strokeBorder(palette.cardStroke, lineWidth: 1)
            }
    }
}

struct IZSectionHeading: View {
    let title: String
    let subtitle: String?

    init(_ title: String, subtitle: String? = nil) {
        self.title = title
        self.subtitle = subtitle
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.title3.weight(.semibold))
            if let subtitle {
                Text(subtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

extension View {
    func izBorderedCard(padding: CGFloat = 18) -> some View {
        modifier(IZBorderedCard(padding: padding))
    }
}
