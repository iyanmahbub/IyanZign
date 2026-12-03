//
//  DirectLinkImportBar.swift
//  IyanZign
//
//  Paste a package, release page, beta invitation, or source feed and resolve it
//  without leaving the command center.
//

import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct DirectLinkImportBar: View {
    @Environment(IZAppModel.self)
    private var model
    @Environment(\.openURL)
    private var openURL

    let handle: (IZDirectLinkResolution) -> Void

    @State private var text = ""
    @State private var isWorking = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "link")
                .foregroundStyle(.secondary)
            TextField("Paste a direct link", text: $text)
                .autocorrectionDisabled()
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif
                .onSubmit {
                    Task {
                        await fetch()
                    }
                }
            Button("Paste") {
                if let value = IZPasteboard.string {
                    text = value
                }
            }
            .buttonStyle(.borderless)
            Button {
                Task {
                    await fetch()
                }
            } label: {
                if isWorking {
                    ProgressView()
                        .controlSize(.small)
                } else {
                    Text("Fetch")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isWorking)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(.quaternary.opacity(0.4), in: Capsule())
        .onAppear {
            if text.isEmpty, let candidate = IZPasteboard.string,
               candidate.contains("http") {
                text = candidate
            }
        }
    }

    private func fetch() async {
        isWorking = true
        defer { isWorking = false }
        let resolution = await model.resolveDirectLink(text)
        if case .beta(let url) = resolution {
            openURL(url)
            model.statusMessage = "Opened the beta invitation."
        } else {
            handle(resolution)
        }
    }
}

/// Clipboard access is isolated so source and Home import share one behavior.
enum IZPasteboard {
    static var string: String? {
        #if os(iOS)
        UIPasteboard.general.string
        #elseif os(macOS)
        NSPasteboard.general.string(forType: .string)
        #else
        nil
        #endif
    }

    /// Put `text` on the clipboard so a link can be shared without a server.
    static func copy(_ text: String) {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}
