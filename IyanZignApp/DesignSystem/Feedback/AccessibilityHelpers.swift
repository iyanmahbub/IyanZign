//
//  AccessibilityHelpers.swift
//  IyanZign
//
//  Shared accessibility affordances: reduced-motion-aware animation, labelled
//  icon buttons, and minimum hit targets.
//

import SwiftUI

extension View {
    func izAccessible(_ label: String, hint: String? = nil) -> some View {
        accessibilityLabel(Text(label))
            .accessibilityHint(Text(hint ?? ""))
    }

    func izMinimumHitTarget(_ size: CGFloat = 44) -> some View {
        frame(minWidth: size, minHeight: size)
            .contentShape(Rectangle())
    }
}

struct IZReducedMotionModifier<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion)
    private var reduceMotion

    let animation: Animation?
    let value: Value

    func body(content: Content) -> some View {
        content.animation(reduceMotion ? nil : animation, value: value)
    }
}

extension View {
    func izAnimation<Value: Equatable>(_ animation: Animation?, value: Value) -> some View {
        modifier(IZReducedMotionModifier(animation: animation, value: value))
    }
}
