//
//  IyanZignWidget.swift
//  IyanZignWidget
//
//  Home screen widget that reports the runtime inventory shared through the App
//  Group container. It also counts the packages the share sheet left in the
//  inbox, so a dropped bundle is visible without opening the application.
//

import IyanZignShared
import SwiftUI
import WidgetKit

struct IZWidgetEntry: TimelineEntry {
    let date: Date
    let snapshot: IZSharedSnapshot
    let inboxCount: Int

    static let placeholder = IZWidgetEntry(
        date: Date(),
        snapshot: .empty,
        inboxCount: 0
    )
}

struct IZWidgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> IZWidgetEntry {
        .placeholder
    }

    func getSnapshot(in context: Context, completion: @escaping (IZWidgetEntry) -> Void) {
        completion(entry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<IZWidgetEntry>) -> Void) {
        let next = Date().addingTimeInterval(15 * 60)
        completion(Timeline(entries: [entry()], policy: .after(next)))
    }

    private func entry() -> IZWidgetEntry {
        IZWidgetEntry(
            date: Date(),
            snapshot: IZAppGroupStore.read(),
            inboxCount: IZAppGroupStore.inbox().count
        )
    }
}

struct IZWidgetView: View {
    let entry: IZWidgetEntry

    @Environment(\.widgetFamily)
    private var family

    var body: some View {
        content
            .containerBackground(.fill.tertiary, for: .widget)
            .widgetURL(URL(string: "iyanzign://home"))
    }

    @ViewBuilder private var content: some View {
        switch family {
        case .systemMedium:
            HStack(alignment: .top, spacing: 18) {
                countColumn
                Divider()
                VStack(alignment: .leading, spacing: 6) {
                    Label(
                        entry.snapshot.tunnelActive ? "Tunnel active" : "Tunnel stopped",
                        systemImage: entry.snapshot.tunnelActive ? "bolt.horizontal.circle" : "bolt.slash"
                    )
                    Label("\(entry.inboxCount) waiting to install", systemImage: "tray.and.arrow.down")
                    if let device = entry.snapshot.deviceName, !device.isEmpty {
                        Label(device, systemImage: "iphone")
                    }
                    if entry.snapshot.hasData {
                        Text(entry.snapshot.updatedAt, format: .relative(presentation: .named))
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        default:
            VStack(alignment: .leading, spacing: 6) {
                header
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
                if entry.inboxCount > 0 {
                    Label("\(entry.inboxCount) in the inbox", systemImage: "tray.and.arrow.down")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var countColumn: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            Text("\(entry.snapshot.applicationCount)")
                .font(.system(size: 40, weight: .semibold, design: .rounded))
            Text(entry.snapshot.applicationLabel)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "signature")
            Text("IyanZign")
                .font(.caption.weight(.semibold))
        }
    }
}

struct IyanZignHomeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "com.iyanzign.app.widget", provider: IZWidgetProvider()) { entry in
            IZWidgetView(entry: entry)
        }
        .configurationDisplayName("IyanZign")
        .description("Applications in the virtual runtime, the device link, and packages waiting in the inbox.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

@main
struct IyanZignWidgetBundle: WidgetBundle {
    var body: some Widget {
        IyanZignHomeWidget()
        if #available(iOS 16.2, *) {
            IyanZignLiveActivity()
        }
    }
}

#if canImport(ActivityKit)
import ActivityKit
import WidgetKit
import SwiftUI

/// Live operation presentation for the Lock Screen and Dynamic Island.
struct IyanZignLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: IZOperationActivityAttributes.self) {
            context in
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Label(context.attributes.operation, systemImage: "signature")
                        .font(.headline)
                    Spacer()
                    Text(context.state.stage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text(context.attributes.subject)
                    .font(.subheadline)
                    .lineLimit(1)
                ProgressView(value: context.state.progress)
                    .tint(context.state.failed ? .red : .accentColor)
            }
            .padding()
            .activityBackgroundTint(.black.opacity(0.65))
            .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.operation, systemImage: "signature")
                        .font(.caption)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.stage)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(context.attributes.subject)
                            .font(.caption)
                            .lineLimit(1)
                        ProgressView(value: context.state.progress)
                            .tint(context.state.failed ? .red : .accentColor)
                    }
                }
            } compactLeading: {
                Image(systemName: "signature")
            } compactTrailing: {
                Text("\(Int(context.state.progress * 100))%")
                    .font(.caption2.monospacedDigit())
            } minimal: {
                Image(systemName: context.state.failed ? "xmark" : "signature")
            }
        }
    }
}
#endif
