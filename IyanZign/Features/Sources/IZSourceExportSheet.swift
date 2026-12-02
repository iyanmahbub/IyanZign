//
//  IZSourceExportSheet.swift
//  IyanZign
//
//  The current source list as a portable document. The text is selectable and
//  can be copied straight into a message or a file, which is all an export has
//  to do.
//

import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

struct IZSourceExportSheet: View {
    let document: Data

    @Environment(\.dismiss)
    private var dismiss

    private var text: String {
        String(data: document, encoding: .utf8) ?? "{}"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                Text(text)
                    .font(.system(.footnote, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding()
            }
            .navigationTitle("Source list")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Done") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        copyToPasteboard()
                    } label: {
                        Label("Copy", systemImage: "doc.on.doc")
                    }
                }
            }
        }
    }

    private func copyToPasteboard() {
        #if os(iOS)
        UIPasteboard.general.string = text
        #elseif os(macOS)
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        #endif
    }
}

#Preview {
    IZSourceExportSheet(document: Data("{}".utf8))
}
