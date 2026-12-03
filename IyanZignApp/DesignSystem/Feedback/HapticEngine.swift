//
//  HapticEngine.swift
//  IyanZign
//
//  One haptic vocabulary. Platforms without a taptic engine no-op.
//

import SwiftUI

@MainActor
enum HapticEngine {
    enum Feedback {
        case selection
        case success
        case warning
        case error
        case impact
    }

    static func play(_ feedback: Feedback) {
        #if os(iOS)
        switch feedback {
        case .selection:
            UISelectionFeedbackGenerator().selectionChanged()
        case .success:
            UINotificationFeedbackGenerator().notificationOccurred(.success)
        case .warning:
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
        case .error:
            UINotificationFeedbackGenerator().notificationOccurred(.error)
        case .impact:
            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        }
        #endif
    }
}
