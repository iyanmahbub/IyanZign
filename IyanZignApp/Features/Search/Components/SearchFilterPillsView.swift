//
//  SearchFilterPillsView.swift
//  IyanZign
//
//  Horizontal filter chips shared by global search and catalog browsers.
//

import SwiftUI

struct SearchFilterPillsView: View {
    let filters: [String]
    @Binding var selection: String

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(filters, id: \.self) { filter in
                    Button {
                        selection = filter
                    } label: {
                        Text(filter)
                            .font(.subheadline.weight(.medium))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(
                                selection == filter ? IZDesign.accent.opacity(0.2) : Color.primary.opacity(0.06),
                                in: Capsule()
                            )
                            .overlay {
                                Capsule()
                                    .strokeBorder(
                                        selection == filter ? IZDesign.accent : IZDesign.cardStroke,
                                        lineWidth: 1
                                    )
                            }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
    }
}

#Preview {
    SearchFilterPillsView(filters: ["All", "Apps", "Sources", "Tweaks"], selection: .constant("All"))
        .padding()
}
