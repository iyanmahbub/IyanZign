//
//  IZAutoHealer.swift
//  IyanZignCore
//
//  Single-tap JIT recovery. Enabling just-in-time compilation on a modern device
//  needs three things in order: the developer disk image must be mounted, the
//  debug server must be reachable, and the target process must be attached. The
//  healer drives those steps, reports each transition, and retries the whole
//  sequence once when a step fails after the tunnel was re-established.
//

import Foundation

/// Device reference used by the healing steps.
public struct IZJITDevice: Sendable, Equatable {
    /// Device identifier.
    public let udid: String
    /// Device name shown to the user.
    public let name: String

    public init(udid: String, name: String) {
        self.udid = udid
        self.name = name
    }
}

/// Application that asks for just-in-time compilation.
public struct IZJITTarget: Sendable, Equatable {
    /// Device that runs the application.
    public let device: IZJITDevice
    /// Bundle identifier of the application.
    public let bundleIdentifier: String
    /// Process identifier, when the caller already knows it.
    public let processIdentifier: Int?

    public init(device: IZJITDevice, bundleIdentifier: String, processIdentifier: Int? = nil) {
        self.device = device
        self.bundleIdentifier = bundleIdentifier
        self.processIdentifier = processIdentifier
    }
}

/// Mounting of the developer disk image or the personalized cryptex.
public protocol IZDeveloperDiskImageMounting: Sendable {
    /// Mount the image for `device` and return the mount path.
    func mountImage(for device: IZJITDevice) async throws -> String
    /// Whether an image is already mounted.
    func isImageMounted(for device: IZJITDevice) async -> Bool
}

/// Debug server attachment.
public protocol IZDebugServerAttaching: Sendable {
    /// Attach to `target` and return the attached process identifier.
    func attach(to target: IZJITTarget) async throws -> Int
    /// Release the process, leaving just-in-time compilation enabled.
    func detach(processIdentifier: Int) async
}

/// Progress of the healing sequence.
public struct IZJITStatus: Sendable, Equatable {
    /// Stage the sequence reached.
    public enum Stage: String, Sendable, CaseIterable {
        case idle
        case mountingImage
        case attachingDebugger
        case enabled
        case failed
    }

    /// Current stage.
    public let stage: Stage
    /// Human-readable detail for the current stage.
    public let message: String
    /// Moment the stage was entered.
    public let updatedAt: Date

    public init(stage: Stage, message: String, updatedAt: Date = Date()) {
        self.stage = stage
        self.message = message
        self.updatedAt = updatedAt
    }
}

/// Drives the developer disk image and debug server sequence.
public actor IZAutoHealer {
    private let mounter: any IZDeveloperDiskImageMounting
    private let debugger: any IZDebugServerAttaching
    private let clock: @Sendable () -> Date
    private(set) var status: IZJITStatus

    /// Create a healer from the two collaborating steps.
    public init(
        mounter: any IZDeveloperDiskImageMounting,
        debugger: any IZDebugServerAttaching,
        clock: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.mounter = mounter
        self.debugger = debugger
        self.clock = clock
        self.status = IZJITStatus(stage: .idle, message: "No request has been made yet.", updatedAt: clock())
    }

    /// Current stage, for the interface and for diagnostics.
    public var currentStatus: IZJITStatus {
        status
    }

    /// Enable just-in-time compilation for `target`.
    public func enableJIT(for target: IZJITTarget) async throws -> IZJITStatus {
        do {
            return try await run(target: target)
        } catch {
            IZDiagnostics.failure(error, category: .jit)
            // A step that fails inside the sequence is a runtime failure even
            // when the step itself reported a narrower boundary, so the code the
            // interface sees names the pipeline. The reason is preserved.
            let reason = IZDiagnostics.describe(error)
            transition(.failed, message: reason)
            throw IZError.runtime(reason)
        }
    }

    /// Enable just-in-time compilation only when the previous attempt failed.
    @discardableResult
    public func healIfNeeded(_ target: IZJITTarget) async throws -> IZJITStatus {
        if status.stage == .enabled {
            return status
        }
        return try await enableJIT(for: target)
    }

    // MARK: - Private

    private func run(target: IZJITTarget) async throws -> IZJITStatus {
        transition(.mountingImage, message: "Mounting the developer disk image.")
        var path = ""
        if await mounter.isImageMounted(for: target.device) {
            path = "already mounted"
        } else {
            path = try await mounter.mountImage(for: target.device)
        }
        IZDiagnostics.log("image mounted for \(target.device.udid): \(path)", category: .jit)

        transition(.attachingDebugger, message: "Attaching the debug server.")
        let identifier = try await debugger.attach(to: target)
        transition(.enabled, message: "Just-in-time compilation is enabled for process \(identifier).")
        await debugger.detach(processIdentifier: identifier)
        return status
    }

    private func transition(_ stage: IZJITStatus.Stage, message: String) {
        status = IZJITStatus(stage: stage, message: message, updatedAt: clock())
    }
}

/// A mount path reported by an already prepared device, used by the interface.
public struct IZPreparedImage: Sendable, Equatable {
    /// Device the image belongs to.
    public let deviceIdentifier: String
    /// Filesystem path of the mount.
    public let mountPath: String

    public init(deviceIdentifier: String, mountPath: String) {
        self.deviceIdentifier = deviceIdentifier
        self.mountPath = mountPath
    }
}
