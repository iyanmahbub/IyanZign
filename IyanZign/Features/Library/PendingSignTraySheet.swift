//
//  PendingSignTraySheet.swift
//  IyanZign
//
//  The bulk signing queue. Each row can open its pre-flight sheet, every stage
//  is visible, and one button signs the whole tray.
//

import IyanZignCore
import SwiftUI

struct PendingSignTraySheet: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(\.dismiss)
    private var dismiss

    @State private var editingItem: IZSigningQueueItem?

    var body: some View {
        NavigationStack {
            Group {
                if model.signingQueue.isEmpty {
                    ContentUnavailableView(
                        "No packages queued",
                        systemImage: "tray",
                        description: Text("Use the unified importer or a direct link to add packages.")
                    )
                } else {
                    List {
                        Section("Queue") {
                            ForEach(model.signingQueue) { item in
                                row(item)
                            }
                            .onDelete { offsets in
                                model.signingQueue.remove(atOffsets: offsets)
                            }
                        }
                        Section {
                            Button {
                                Task {
                                    await model.processSigningQueue()
                                }
                            } label: {
                                HStack {
                                    if model.isBusy {
                                        ProgressView()
                                            .controlSize(.small)
                                    }
                                    Text("Sign & Install All")
                                        .frame(maxWidth: .infinity)
                                }
                            }
                            .buttonStyle(.borderedProminent)
                            .disabled(model.isBusy)
                        }
                        Section("Status") {
                            Text(model.statusMessage)
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .navigationTitle("Signing Tray")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
            }
            .sheet(item: $editingItem) { item in
                PreFlightModifierView(
                    packageURL: item.packageURL,
                    initialConfiguration: item.configuration
                ) { configuration in
                    if let index = model.signingQueue.firstIndex(where: { $0.id == item.id }) {
                        model.signingQueue[index].configuration = configuration
                    }
                }
            }
        }
    }

    private func row(_ item: IZSigningQueueItem) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.displayName)
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text(item.detail)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                OneViewInstallPill(stage: item.stage, progress: item.progress) {
                    if item.stage == .failed, let index = model.signingQueue.firstIndex(where: { $0.id == item.id }) {
                        model.signingQueue[index].stage = .queued
                        model.signingQueue[index].detail = "Waiting"
                    }
                }
            }
            HStack {
                Button("Pre-Flight") {
                    editingItem = item
                }
                .buttonStyle(.borderless)
                .font(.caption)
                if !item.configuration.injections.isEmpty {
                    Text("\(item.configuration.injections.count) injection(s)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(.vertical, 4)
    }
}

#Preview {
    PendingSignTraySheet()
        .environment(IZAppModel())
}
