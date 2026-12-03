//
//  IZSettingsView.swift
//  IyanZign
//
//  Deep links resolve Settings routes here. Each destination is implemented
//  in its Settings domain folder, so a route and a Settings row share exactly
//  one implementation.
//

import SwiftUI

struct IZSettingsView: View {
    let route: IZRoute

    var body: some View {
        switch route {
        case .device:
            DeviceLinkSettingsView()
        case .backup:
            BackupSettingsView()
        case .home, .discover, .library, .sources, .certificates, .settings:
            AboutSettingsView()
        }
    }
}

#Preview {
    NavigationStack {
        IZSettingsView(route: .device)
            .environment(IZAppModel())
            .environment(IZCredentialModel())
            .environment(AutoRenewalCoordinator())
    }
}
