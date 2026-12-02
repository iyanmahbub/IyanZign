//
//  IyanZignWidget.swift
//  IyanZignWidget
//
//  Home screen widget that reports the runtime inventory shared through the App
//  Group container.
//

import IyanZignShared
import SwiftUI
import WidgetKit

struct IZWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: IZSharedSnapshot
}

struct IZWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> IZWidgetEntry {
        IZWidgetEntry(date: Date(), snapshot: .empty)
    }

    func getSnapshot(in context: Context, completion: @escaping (IZWidgetEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<IZWidgetEntry>) -> Void) {
        let next = Date().addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry()], policy: .after(next)))
    }

    private func entry() -> IZWidgetEntry {
        IZWidgetEntry(date: Date(), snapshot: IZAppGroupStore.read())
    }
}

struct IZWidgetView: View {
    let entry: IZWidgetEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "signature")
                Text("IyanZign")
                    .font(.caption.weight(.semibold))
            }
            Text("\(entry.snapshot.applicationCount)")
                .font(.system(size: 34, weight: .semibold, design: .rounded))
            Text(entry.snapshot.applicationLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Label(
                entry.snapshot.tunnelActive ? "Tunnel active" : "Tunnel stopped",
                systemImage: entry.snapshot.tunnelActive ? "bolt.horizontal.circle" : "bolt.slash"
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

@main
struct IyanZignWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.iyanzign.app.widget", provider: IZWidgetProvider()) { entry in
            IZWidgetView(entry: entry)
        }
        .configurationDisplayName("IyanZign")
        .description("Applications in the virtual runtime and the device link state.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
