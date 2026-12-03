//
//  NotificationSettingsView.swift
//  IyanZign
//
//  Local notification preferences. Every reminder is scheduled on this device
//  from renewal, download, source-health, and security events; no notification
//  service or remote push token is used.
//

import SwiftUI
@preconcurrency import UserNotifications

struct NotificationSettingsView: View {
    @AppStorage("IZNotifyRenewals")
    private var renewalReminders = true
    @AppStorage("IZNotifyDownloads")
    private var downloadAlerts = true
    @AppStorage("IZNotifySourceHealth")
    private var sourceHealthAlerts = false
    @AppStorage("IZNotifySecurity")
    private var securityAlerts = true

    @State private var authorization = "Checking…"
    @State private var isRequesting = false
    @State private var statusMessage = ""

    var body: some View {
        Form {
            Section("Local notifications") {
                Toggle("Renewal reminders", isOn: $renewalReminders)
                Toggle("Download completion", isOn: $downloadAlerts)
                Toggle("Source health changes", isOn: $sourceHealthAlerts)
                Toggle("Security and integrity alerts", isOn: $securityAlerts)
            }
            Section("Permission") {
                LabeledContent("Authorization", value: authorization)
                Button {
                    Task {
                        await requestAuthorization()
                    }
                } label: {
                    Label(
                        isRequesting ? "Requesting…" : "Allow notifications",
                        systemImage: "bell.badge"
                    )
                }
                .disabled(isRequesting)
                Button {
                    Task {
                        await scheduleTestNotification()
                    }
                } label: {
                    Label("Send test notification", systemImage: "bell")
                }
                .disabled(authorization != "Allowed")
            }
            Section {
                Text(
                    "Notifications are generated locally for renewal windows, finished " +
                    "downloads, source health, and package verification. They never leave " +
                    "this device and no push token is registered."
                )
                .font(.footnote)
                .foregroundStyle(.secondary)
                if !statusMessage.isEmpty {
                    Text(statusMessage)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Notifications")
        .task {
            await refreshAuthorization()
        }
    }

    private func refreshAuthorization() async {
        let settings = await UNUserNotificationCenter.current().notificationSettings()
        authorization = Self.label(for: settings.authorizationStatus)
    }

    private func requestAuthorization() async {
        isRequesting = true
        defer { isRequesting = false }
        do {
            let granted = try await UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .badge, .sound])
            statusMessage = granted
                ? "Notifications are allowed."
                : "Notifications remain disabled in System Settings."
            await refreshAuthorization()
        } catch {
            statusMessage = "Permission request failed: \(error.localizedDescription)"
        }
    }

    private func scheduleTestNotification() async {
        let content = UNMutableNotificationContent()
        content.title = "IyanZign notifications are ready"
        content.body = "Renewal, download, source, and security alerts will appear here."
        content.sound = .default
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: 2, repeats: false)
        let request = UNNotificationRequest(
            identifier: "com.iyanzign.notifications.test",
            content: content,
            trigger: trigger
        )
        do {
            try await UNUserNotificationCenter.current().add(request)
            statusMessage = "A test notification will arrive shortly."
        } catch {
            statusMessage = "Could not schedule the test: \(error.localizedDescription)"
        }
    }

    private static func label(for status: UNAuthorizationStatus) -> String {
        switch status {
        case .notDetermined:
            "Not requested"
        case .denied:
            "Denied"
        case .authorized:
            "Allowed"
        case .provisional:
            "Provisional"
        case .ephemeral:
            "Temporary"
        @unknown default:
            "Unknown"
        }
    }
}

#Preview {
    NavigationStack {
        NotificationSettingsView()
    }
}
