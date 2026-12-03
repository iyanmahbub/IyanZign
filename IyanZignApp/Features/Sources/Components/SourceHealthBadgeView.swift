//
//  SourceHealthBadgeView.swift
//  IyanZign
//
//  Reachability badge for a subscribed catalog feed.
//

import SwiftUI

struct SourceHealthBadgeView: View {
    let health: IZSourceHealth

    var body: some View {
        StatusPillBadge(title: title, systemImage: symbol, tint: tint)
    }

    private var title: String {
        switch health.state {
        case .unknown: "Not checked"
        case .checking: "Checking"
        case .healthy: "Healthy"
        case .unreachable: "Unreachable"
        }
    }

    private var symbol: String {
        switch health.state {
        case .unknown: "questionmark.circle"
        case .checking: "arrow.triangle.2.circlepath"
        case .healthy: "checkmark.circle.fill"
        case .unreachable: "exclamationmark.triangle.fill"
        }
    }

    private var tint: Color {
        switch health.state {
        case .unknown, .checking: .secondary
        case .healthy: .green
        case .unreachable: .orange
        }
    }
}
