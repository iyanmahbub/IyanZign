//
//  OneViewInstallPill.swift
//  IyanZign
//
//  The install control morphs through the same stages the package is actually
//  in: queued, downloading, signing, installing, then Open.
//

import SwiftUI

struct OneViewInstallPill: View {
    let stage: IZInstallStage
    let progress: Double
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                if stage.isActive && stage != .queued {
                    ProgressView(value: max(0.02, progress))
                        .progressViewStyle(.circular)
                        .controlSize(.small)
                        .tint(.white)
                } else {
                    Image(systemName: stage.symbolName)
                }
                Text(label)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 13)
            .padding(.vertical, 8)
            .background(background, in: Capsule())
        }
        .buttonStyle(.plain)
        .disabled(stage.isActive || stage == .queued)
        .animation(.snappy, value: stage)
        .animation(.easeInOut, value: progress)
    }

    private var label: String {
        switch stage {
        case .downloading:
            return "Downloading \(Int(progress * 100))%"
        case .signing:
            return "Signing"
        case .installing:
            return "Installing"
        case .ready:
            return "Open"
        case .failed:
            return "Retry"
        case .queued:
            return "Queued"
        }
    }

    private var background: Color {
        switch stage {
        case .failed:
            return .red
        case .ready:
            return .green
        default:
            return .accentColor
        }
    }
}
