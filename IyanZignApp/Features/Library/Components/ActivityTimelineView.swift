//
//  ActivityTimelineView.swift
//  IyanZign
//
//  A chronological ledger of downloads, imports, signatures, installs, and
//  cleanup. Failures remain visible with their recovery context.
//

import SwiftUI

struct ActivityTimelineView: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(\.dismiss)
    private var dismiss

    var body: some View {
        NavigationStack {
            Group {
                if model.activityEvents.isEmpty {
                    ContentUnavailableView(
                        "No activity",
                        systemImage: "clock.arrow.circlepath",
                        description: Text("Downloads, imports, signatures, and cleanup appear here.")
                    )
                } else {
                    List(model.activityEvents) { event in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: symbol(for: event.kind))
                                .foregroundStyle(event.succeeded ? Color.accentColor : Color.red)
                                .frame(width: 24)
                            VStack(alignment: .leading, spacing: 3) {
                                Text(event.title)
                                    .font(.subheadline.weight(.medium))
                                Text(event.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(3)
                                Text(event.occurredAt, style: .relative)
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .navigationTitle("Activity")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear") {
                        model.clearActivity()
                    }
                    .disabled(model.activityEvents.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
        }
    }

    private func symbol(for kind: IZActivityEvent.Kind) -> String {
        switch kind {
        case .download: return "arrow.down.circle"
        case .importFile: return "tray.and.arrow.down"
        case .sign: return "signature"
        case .install: return "square.and.arrow.down"
        case .remove: return "trash"
        case .cleanup: return "sparkles"
        case .update: return "arrow.triangle.2.circlepath"
        case .failure: return "exclamationmark.triangle"
        }
    }
}

#Preview {
    ActivityTimelineView()
        .environment(IZAppModel())
}
