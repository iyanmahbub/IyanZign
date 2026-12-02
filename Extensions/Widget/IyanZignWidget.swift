//
//  IyanZignWidget.swift
//  IyanZignWidget
//
//  Home screen widget that reports the runtime inventory shared through the App
//  Group container.
//

import SwiftUI
import WidgetKit

struct IZWidgetEntry: TimelineEntry {
    let date: Date
    let applicationCount: Int
    let isTunnelActive: Bool
}

struct IZWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> IZWidgetEntry {
        IZWidgetEntry(date: Date(), applicationCount: 0, isTunnelActive: false)
    }

    func getSnapshot(in context: Context, completion: @escaping (IZWidgetEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<IZWidgetEntry>) -> Void) {
        let next = Date().addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry()], policy: .after(next)))
    }

    private func entry() -> IZWidgetEntry {
        let defaults = UserDefaults(suiteName: "group.com.iyanzign.app")
        return IZWidgetEntry(
            date: Date(),
            applicationCount: defaults?.integer(forKey: "IZRuntimeApplicationCount") ?? 0,
            isTunnelActive: defaults?.bool(forKey: "IZTunnelActive") ?? false
        )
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
            Text("\(entry.applicationCount)")
                .font(.system(size: 34, weight: .semibold, design: .rounded))
            Text(entry.applicationCount == 1 ? "application" : "applications")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Label(
                entry.isTunnelActive ? "Tunnel active" : "Tunnel stopped",
                systemImage: entry.isTunnelActive ? "bolt.horizontal.circle" : "bolt.slash"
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
