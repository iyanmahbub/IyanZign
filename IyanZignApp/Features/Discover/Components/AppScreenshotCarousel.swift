//
//  AppScreenshotCarousel.swift
//  IyanZign
//
//  Horizontally scrolling screenshot gallery with an optional zoom callback.
//

import SwiftUI

struct AppScreenshotCarousel: View {
    let screenshots: [URL]
    var onSelect: (URL) -> Void = { _ in }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                ForEach(screenshots, id: \.self) { url in
                    Button {
                        onSelect(url)
                    } label: {
                        AsyncImage(url: url) { phase in
                            switch phase {
                            case .success(let image):
                                image
                                    .resizable()
                                    .aspectRatio(contentMode: .fit)
                            case .failure:
                                Image(systemName: "photo")
                                    .font(.largeTitle)
                                    .foregroundStyle(.secondary)
                            default:
                                ProgressView()
                            }
                        }
                        .frame(width: 180, height: 320)
                        .background(.quaternary.opacity(0.3))
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 2)
        }
    }
}

#Preview {
    AppScreenshotCarousel(screenshots: [])
        .padding()
}
