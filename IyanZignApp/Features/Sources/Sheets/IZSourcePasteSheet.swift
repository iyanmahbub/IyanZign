//
//  IZSourcePasteSheet.swift
//  IyanZign
//
//  Adding a source from something the user already has on the clipboard. The
//  sheet is a plain text field, pre-filled when the clipboard held a link, so a
//  copied address is one tap away without typing it again.
//

import SwiftUI

struct IZSourcePasteSheet: View {
    @Binding var address: String
    let onAdd: (String) -> Void

    @Environment(\.dismiss)
    private var dismiss

    private var trimmed: String {
        address.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("Address") {
                    TextField("https://example.com/apps.json", text: $address, axis: .vertical)
                        .autocorrectionDisabled()
                        .labelsHidden()
                        #if os(iOS)
                        .textInputAutocapitalization(.never)
                        .keyboardType(.URL)
                        #endif
                }
                Section {
                    Button {
                        if let value = IZPasteboard.string {
                            address = value
                        }
                    } label: {
                        Label("Paste from clipboard", systemImage: "doc.on.clipboard")
                    }
                    Text("The address is read before it is saved, so a mistyped one is never kept.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Paste a Source")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        onAdd(trimmed)
                        dismiss()
                    }
                    .disabled(trimmed.isEmpty)
                }
            }
        }
    }
}

#Preview {
    IZSourcePasteSheet(address: .constant("https://example.com/apps.json")) { _ in }
}
