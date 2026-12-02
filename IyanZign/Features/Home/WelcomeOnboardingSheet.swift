//
//  WelcomeOnboardingSheet.swift
//  IyanZign
//
//  Three steps: understand the local-first model, load the curated catalog, and
//  choose whether the floating search pill stays visible.
//

import SwiftUI

struct WelcomeOnboardingSheet: View {
    @Environment(IZCatalogModel.self)
    private var catalog
    @Environment(\.dismiss)
    private var dismiss
    @AppStorage("IZOnboardingComplete")
    private var isComplete = false
    @AppStorage("IZFloatingSearchVisible")
    private var isSearchVisible = true

    @State private var step = 0

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                Spacer(minLength: 0)
                Image(systemName: symbol)
                    .font(.system(size: 64))
                    .foregroundStyle(.tint)
                    .symbolEffect(.pulse, value: step)
                Text(title)
                    .font(.title2.weight(.bold))
                    .multilineTextAlignment(.center)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                if step == 1 {
                    Toggle("Show the floating search pill", isOn: $isSearchVisible)
                        .padding(.horizontal)
                }
                Spacer(minLength: 0)
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { index in
                        Capsule()
                            .fill(index == step ? Color.accentColor : Color.secondary.opacity(0.25))
                            .frame(width: index == step ? 24 : 8, height: 8)
                    }
                }
                Button(step == 2 ? "Start Using IyanZign" : "Continue") {
                    if step < 2 {
                        withAnimation {
                            step += 1
                        }
                    } else {
                        isComplete = true
                        dismiss()
                    }
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .frame(maxWidth: .infinity)
                .padding(.horizontal)
            }
            .padding(.vertical)
            .navigationTitle("Welcome")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        .interactiveDismissDisabled()
    }

    private var symbol: String {
        switch step {
        case 0: return "signature"
        case 1: return "square.stack.3d.down.right"
        default: return "magnifyingglass"
        }
    }

    private var title: String {
        switch step {
        case 0: return "Your signing workspace"
        case 1: return "A catalog that stays tidy"
        default: return "Search everything at once"
        }
    }

    private var message: String {
        switch step {
        case 0:
            return "Packages, identities, and containers stay on this device. "
                + "Nothing is uploaded to sign an application."
        case 1:
            return "Curated feeds load together, matching bundle identifiers merge into one card, "
                + "and offline sources are skipped without blocking the catalog."
        default:
            return "Use the floating pill above the tab bar to find applications, sources, "
                + "versions, and injection libraries.\(catalog.sources.isEmpty ? "" : " Your catalog is ready.")"
        }
    }
}
