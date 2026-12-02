//
//  DeepLinkRouter.swift
//  IyanZign
//
//  Shareable one-tap links and their QR codes. The same builder feeds the
//  source, install, and signing surfaces, so a scanned code and a tapped link
//  reach the parser with identical parameters.
//

import CoreImage
import CoreImage.CIFilterBuiltins
import Foundation
import SwiftUI
#if os(iOS)
import UIKit
#endif

extension Notification.Name {
    static let izQuickAction = Notification.Name("com.iyanzign.quickAction")
}

/// Builds the application's public links.
enum DeepLinkRouter {
    static func install(_ address: String) -> URL? {
        make(host: "install", items: [URLQueryItem(name: "url", value: address)])
    }

    static func source(_ address: String) -> URL? {
        make(host: "source", items: [URLQueryItem(name: "url", value: address)])
    }

    static func certificate(p12: String, provision: String?, password: String?) -> URL? {
        var items = [URLQueryItem(name: "p12", value: p12)]
        if let provision {
            items.append(URLQueryItem(name: "prov", value: provision))
        }
        if let password {
            items.append(URLQueryItem(name: "pass", value: password))
        }
        return make(host: "cert", items: items)
    }

    /// Render `text` as a crisp QR image.
    static func qrImage(for text: String, scale: CGFloat = 12) -> CGImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else {
            return nil
        }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        return CIContext().createCGImage(transformed, from: transformed.extent)
    }

    private static func make(host: String, items: [URLQueryItem]) -> URL? {
        var components = URLComponents()
        components.scheme = IZDeepLink.scheme
        components.host = host
        components.queryItems = items
        return components.url
    }
}

/// A QR code view that updates whenever the shared link changes.
struct IZQRCodeView: View {
    let text: String

    var body: some View {
        if let image = DeepLinkRouter.qrImage(for: text) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .accessibilityLabel("QR code for \(text)")
        } else {
            ContentUnavailableView(
                "QR unavailable",
                systemImage: "qrcode",
                description: Text("The link could not be encoded.")
            )
        }
    }
}

#if os(iOS)
/// Receives Home Screen quick actions and forwards them to the SwiftUI scene.
final class IZQuickActionAppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        performActionFor shortcutItem: UIApplicationShortcutItem,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let raw = shortcutItem.type.split(separator: ".").last.map(String.init) ?? ""
        let action: IZQuickAction?
        switch raw {
        case "import":
            action = .importPackage
        case "renew":
            action = .renewAll
        case "jit":
            action = .activateJIT
        case "drop":
            action = .startDrop
        default:
            action = nil
        }
        if let action {
            NotificationCenter.default.post(name: .izQuickAction, object: action.rawValue)
        }
        completionHandler(action != nil)
    }
}
#endif
