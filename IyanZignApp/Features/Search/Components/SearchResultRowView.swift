//
//  SearchResultRowView.swift
//  IyanZign
//
//  One typed search result row: application, source, or local artifact.
//

import SwiftUI

struct SearchResultRowView: View {
    let title: String
    let subtitle: String
    var iconURL: URL? = nil
    var systemImage: String = "app.dashed"

    var body: some View {
        HStack(spacing: 12) {
            if let iconURL {
                IZIconView(url: iconURL, size: 40)
            } else {
                Image(systemName: systemImage)
                    .font(.title2)
                    .foregroundStyle(IZDesign.accent)
                    .frame(width: 40, height: 40)
                    .background(IZDesign.cardFill, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }
}

#Preview {
    List {
        SearchResultRowView(title: "IyanZign", subtitle: "Utilities")
        SearchResultRowView(
            title: "Community source",
            subtitle: "example.com",
            systemImage: "square.stack.3d.down.right"
        )
    }
}
