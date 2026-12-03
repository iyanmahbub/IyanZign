//
//  IZServiceAdapters.swift
//  IyanZign
//
//  Implementations the interface binds to the engine protocols. They exist so
//  the views and the model never construct a socket or a device link; when a
//  paired transport becomes available it is substituted here, in one place.
//

import Foundation
import IyanZignCore
import IyanZignShared

/// Image mounter used before a paired device link exists. The engine swaps in
/// the paired implementation as soon as a device is available.
struct IZUnpairedImageMounter: IZDeveloperDiskImageMounting {
    func mountImage(for device: IZJITDevice) async throws -> String {
        throw IZError.notFound("no developer image is staged for \(device.name)")
    }

    func isImageMounted(for device: IZJITDevice) async -> Bool {
        false
    }
}

/// Debug server attacher used before a paired device link exists.
struct IZUnpairedDebugAttacher: IZDebugServerAttaching {
    func attach(to target: IZJITTarget) async throws -> Int {
        throw IZError.notFound("the debug server is unreachable for \(target.bundleIdentifier)")
    }

    func detach(processIdentifier: Int) async {}
}

/// Adapter that publishes runtime state into the shared container.
enum IZSharedStatePublisher {
    /// Publish `applications` and the tunnel flag for the widget and extensions.
    static func publish(applicationCount: Int, tunnelActive: Bool) {
        IZAppGroupStore.publish(
            IZSharedSnapshot(
                applicationCount: applicationCount,
                tunnelActive: tunnelActive
            )
        )
    }
}
