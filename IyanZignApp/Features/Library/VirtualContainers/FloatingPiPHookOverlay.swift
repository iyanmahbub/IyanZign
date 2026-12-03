//
//  FloatingPiPDockOverlay.swift
//  IyanZign
//
//  A draggable in-app dock for long-running work: renewal, JIT, and the current
//  tunnel state remain reachable without leaving a container.
//

import SwiftUI

struct FloatingPiPDockOverlay: View {
    @Environment(IZAppModel.self)
    private var model

    @State private var isExpanded = false
    @State private var offset = CGSize(width: -18, height: -96)
    @GestureState private var drag = CGSize.zero

    var body: some View {
        VStack(alignment: .trailing, spacing: 10) {
            if isExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    Label(
                        "\(model.applications.count) container(s)",
                        systemImage: "shippingbox"
                    )
                    Label(
                        model.tunnelActive ? "Tunnel active" : "Tunnel stopped",
                        systemImage: model.tunnelActive ? "bolt.horizontal.circle.fill" : "bolt.slash"
                    )
                    Button("Renew All") {
                        Task {
                            await model.renewAll()
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Activate JIT") {
                        Task {
                            await model.enableJIT()
                        }
                    }
                    .buttonStyle(.bordered)
                }
                .font(.caption)
                .padding(14)
                .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16))
            }
            Button {
                withAnimation(.snappy) {
                    isExpanded.toggle()
                }
            } label: {
                Image(systemName: isExpanded ? "xmark" : "pip")
                    .font(.headline)
                    .foregroundStyle(.white)
                    .frame(width: 48, height: 48)
                    .background(.tint, in: Circle())
                    .shadow(radius: 8, y: 4)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isExpanded ? "Close floating dock" : "Open floating dock")
        }
        .offset(
            x: offset.width + drag.width,
            y: offset.height + drag.height
        )
        .gesture(
            DragGesture()
                .updating($drag) { value, state, _ in
                    state = value.translation
                }
                .onEnded { value in
                    offset.width += value.translation.width
                    offset.height += value.translation.height
                }
        )
    }
}

#Preview {
    ZStack {
        Color.black.ignoresSafeArea()
        FloatingPiPDockOverlay()
            .environment(IZAppModel())
    }
}
