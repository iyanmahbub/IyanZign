//
//  MorphingInstallButton.swift
//  IyanZign
//
//  One control follows a release through download, signature verification,
//  installation, and launch. Progress and cancellation stay local to the
//  selected release; other cards remain usable.
//

import IyanZignCore
import SwiftUI

struct MorphingInstallButton: View {
    @Environment(IZAppModel.self)
    private var model

    let entry: IZCatalogEntry
    let offer: IZCatalogVersionOffer?

    private var operationKey: String {
        guard let offer else {
            return IZAppModel.operationKey(for: entry)
        }
        return IZAppModel.operationKey(for: offer)
    }

    private var operation: IZInstallOperation {
        model.operation(for: operationKey)
    }

    var body: some View {
        HStack(spacing: 10) {
            Button(action: primaryAction) {
                HStack(spacing: 9) {
                    icon
                    Text(title)
                        .font(.headline)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    if operation.phase == .succeeded {
                        Image(systemName: "arrow.up.forward.app")
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .tint(tint)
            .disabled(isDisabled)
            if operation.isActive {
                Button {
                    model.cancelInstall(for: operationKey)
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Cancel \(entry.app.name)")
            }
        }
        .animation(.snappy, value: operation)
        .accessibilityElement(children: .contain)
        .accessibilityValue(operation.detail)
    }

    @ViewBuilder
    private var icon: some View {
        switch operation.phase {
        case .idle:
            Image(systemName: "arrow.down.circle.fill")
        case .queued:
            Image(systemName: "clock")
        case .running:
            ProgressView()
                .controlSize(.small)
                .tint(.white)
        case .succeeded:
            Image(systemName: "checkmark.circle.fill")
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
        case .cancelled:
            Image(systemName: "arrow.counterclockwise")
        }
    }

    private var title: String {
        switch operation.phase {
        case .idle:
            return offer == nil ? "Get" : "Download"
        case .queued:
            return "Queued"
        case .running:
            return runningTitle
        case .succeeded:
            return "Open"
        case .failed:
            return "Retry"
        case .cancelled:
            return "Download"
        }
    }

    private var runningTitle: String {
        switch operation.stage {
        case .downloading:
            let percent = Int(operation.progress * 100)
            return operation.progress > 0 ? "Downloading \(percent)%" : "Downloading"
        case .signing:
            return "Sign"
        case .installing:
            return "Install"
        case .queued:
            return "Preparing"
        case .ready:
            return "Open"
        case .failed:
            return "Retry"
        }
    }

    private var tint: Color {
        switch operation.phase {
        case .succeeded:
            return .green
        case .failed:
            return .red
        default:
            return .accentColor
        }
    }

    private var isDisabled: Bool {
        operation.phase == .queued || (operation.phase == .running && operation.stage != .ready)
    }

    private func primaryAction() {
        switch operation.phase {
        case .succeeded:
            if let app = model.applications.first(where: {
                $0.sourceBundleIdentifier == entry.app.bundleIdentifier
            }) {
                Task {
                    await model.launch(app)
                }
            }
        case .failed, .cancelled:
            model.resetInstall(for: operationKey)
            start()
        case .idle:
            start()
        case .queued, .running:
            break
        }
    }

    private func start() {
        if let offer {
            model.startInstall(entry: entry, offer: offer)
        } else {
            model.startInstall(entry: entry)
        }
    }
}
