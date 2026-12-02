//
//  IZResourceHUDView.swift
//  IyanZign
//
//  A compact diagnostics surface: processor count, installed memory, thermal
//  pressure, and uptime, refreshed while the overlay is visible.
//

import SwiftUI

struct IZResourceHUDView: View {
    @State private var thermal = ProcessInfo.processInfo.thermalState
    @State private var uptime = ProcessInfo.processInfo.systemUptime

    private let timer = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 12) {
            Label("CPU \(ProcessInfo.processInfo.activeProcessorCount)"", systemImage: "cpu")
            Label(memoryLabel, systemImage: "memorychip")
            Label(thermalLabel, systemImage: "thermometer.medium")
            Label(uptimeLabel, systemImage: "clock")
        }
        .font(.caption2.weight(.medium))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial, in: Capsule())
        .onReceive(timer) { _ in
            thermal = ProcessInfo.processInfo.thermalState
            uptime = ProcessInfo.processInfo.systemUptime
        }
    }

    private var memoryLabel: String {
        ByteCountFormatter.string(
            fromByteCount: Int64(ProcessInfo.processInfo.physicalMemory),
            countStyle: .memory
        )
    }

    private var thermalLabel: String {
        switch thermal {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }

    private var uptimeLabel: String {
        let minutes = Int(uptime) / 60
        return "\(minutes / 60)h \(minutes % 60)m"
    }
}
