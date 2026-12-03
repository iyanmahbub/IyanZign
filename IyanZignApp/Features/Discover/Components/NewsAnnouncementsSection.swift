//
//  NewsAnnouncementsSection.swift
//  IyanZign
//
//  Source announcements rendered from the merged catalog feed.
//

import SwiftUI

struct NewsAnnouncementsSection: View {
    let items: [IZSourceNews]

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            IZSectionHeading("News", subtitle: "Announcements from your sources.")
            if items.isEmpty {
                Text("No announcements have been published.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(items) {
                    NewsAnnouncementRow(item: $0)
                }
            }
        }
    }
}

private struct NewsAnnouncementRow: View {
    let item: IZSourceNews

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(item.title)
                .font(.headline)
            if let caption = item.caption, !caption.isEmpty {
                Text(caption)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let date = item.date {
                Text(date.formatted(date: .abbreviated, time: .omitted))
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .izBorderedCard()
    }
}

#Preview {
    NewsAnnouncementsSection(items: [])
        .padding()
}
