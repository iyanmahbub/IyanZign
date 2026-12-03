//
//  ThemeTokens.swift
//  IyanZign
//
//  Shared visual primitives. Feature views compose these tokens instead of
//  inventing their own corner radii, strokes, and accent treatments.
//

import SwiftUI

enum IZDesign {
    static let accent = Color(red: 0.22, green: 0.74, blue: 0.97)
    static let cardCornerRadius: CGFloat = 18
    static let cardStroke = Color.primary.opacity(0.12)
    static let cardFill = Color.primary.opacity(0.045)
    static let sectionSpacing: CGFloat = 18
}
