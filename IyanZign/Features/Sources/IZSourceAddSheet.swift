//
//  IZSourceAddSheet.swift
//  IyanZign
//
//  Adding a source. The sheet never keeps an address it could not read: the feed
//  is fetched while the sheet is open, and the reason is shown when it fails.
//

import SwiftUI

struct IZSourceAddSheet: View {
    @Environment(IZCatalogModel.self)
    private var catalog
    @Environment(\.dismiss) private var dismiss

    @State private var address = ""
    @State private var isWorking = false
    @State private var failure: String?

    var body: some View {
        NavigationStack {
            Form {
                Section("Source address") {
                    TextField("https://example.com/apps.json", text: $address)
                        .textContentType(.URL)
                        .autocorrectionDisabled()
                        .labelsHidden()
                }
                if let failure {
                    Section {
                        Label(failure, systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
                Section {
                    Text("A source is a JSON feed. It is read before it is saved, so a mistyped address is never kept.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Add Source")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        Task {
                            await add()
                        }
                    }
                    .disabled(address.isEmpty || isWorking)
                }
            }
            .disabled(isWorking)
        }
    }

    private func add() async {
        isWorking = true
        failure = nil
        let added = await catalog.addSource(address)
        isWorking = false
        if added {
            dismiss()
        } else {
            failure = catalog.statusMessage
        }
    }
}

#Preview {
    IZSourceAddSheet()
        .environment(IZCatalogModel())
}
