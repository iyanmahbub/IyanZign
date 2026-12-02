//
//  IZDeveloperImageMounter.swift
//  IyanZignCore
//
//  Developer disk image and cryptex mounting. The image mounter service is asked
//  whether an image is present, receives the image bytes and its signature, and
//  mounts it. A personalized image (the cryptex form used from iOS 17) must be
//  paired with the signature Apple issues for the device.
//

import Foundation

/// Developer image to mount on a device.
public struct IZDeveloperImage: Sendable, Equatable {
    /// Image type reported to the service, `Developer` or `Personalized`.
    public let imageType: String
    /// Image bytes.
    public let bytes: Data
    /// Signature issued for the device.
    public let signature: Data
    /// Trust cache that accompanies a personalized image.
    public let trustCache: Data?

    public init(imageType: String, bytes: Data, signature: Data, trustCache: Data? = nil) {
        self.imageType = imageType
        self.bytes = bytes
        self.signature = signature
        self.trustCache = trustCache
    }
}

/// Supplies the image bytes for a device.
public protocol IZDeveloperImageProviding: Sendable {
    func image(for device: IZJITDevice) async throws -> IZDeveloperImage
}

/// Request and reply channel to a lockdown service.
public protocol IZLockdownChannel: Sendable {
    /// Exchange one property-list request for its reply.
    func exchange(_ request: Data) async throws -> Data
    /// Send raw bytes after the service accepted a streaming command.
    func stream(_ payload: Data) async throws
}

/// Mounter backed by the device image service.
public struct IZDeveloperDiskImageMounter: IZDeveloperDiskImageMounting {
    /// Opens a channel to the image mounter service for one device.
    public typealias ChannelFactory = @Sendable (IZJITDevice) async throws -> any IZLockdownChannel

    /// Service label the mounter talks to.
    public static let serviceName = "com.apple.mobile.mobile_image_mounter"

    private let channelFactory: ChannelFactory
    private let provider: any IZDeveloperImageProviding

    public init(
        provider: any IZDeveloperImageProviding,
        channelFactory: @escaping ChannelFactory
    ) {
        self.provider = provider
        self.channelFactory = channelFactory
    }

    public func isImageMounted(for device: IZJITDevice) async -> Bool {
        guard let channel = try? await channelFactory(device) else {
            return false
        }
        let request = ["Command": "LookupImage", "ImageType": "Personalized"]
        guard let reply = try? await exchange(request, on: channel),
              let signatures = reply["ImageSignature"] as? [Data] else {
            return false
        }
        return !signatures.isEmpty
    }

    public func mountImage(for device: IZJITDevice) async throws -> String {
        let image = try await provider.image(for: device)
        guard !image.bytes.isEmpty, !image.signature.isEmpty else {
            throw IZError.notFound("no developer image is available for \(device.name)")
        }
        let channel = try await channelFactory(device)
        let receive: [String: Any] = [
            "Command": "ReceiveBytes",
            "ImageSize": image.bytes.count,
            "ImageType": image.imageType,
            "ImageSignature": image.signature
        ]
        let acknowledgement = try await exchange(receive, on: channel)
        if let error = acknowledgement["Error"] as? String {
            throw IZError.runtime("the device rejected the image transfer: \(error)")
        }
        try await channel.stream(image.bytes)
        if let trustCache = image.trustCache, !trustCache.isEmpty {
            let trust: [String: Any] = [
                "Command": "ReceiveBytes",
                "ImageSize": trustCache.count,
                "ImageType": "TrustCache",
                "ImageSignature": image.signature
            ]
            _ = try await exchange(trust, on: channel)
            try await channel.stream(trustCache)
        }
        let mount: [String: Any] = [
            "Command": "MountImage",
            "ImageType": image.imageType,
            "ImageSignature": image.signature
        ]
        let reply = try await exchange(mount, on: channel)
        if let error = reply["Error"] as? String {
            throw IZError.runtime("the device rejected the image mount: \(error)")
        }
        return "/Developer/\(image.imageType)"
    }

    private func exchange(_ request: [String: Any], on channel: any IZLockdownChannel) async throws -> [String: Any] {
        let encoded = try PropertyListSerialization.data(fromPropertyList: request, format: .xml, options: 0)
        let reply = try await channel.exchange(encoded)
        guard let fields = try PropertyListSerialization.propertyList(from: reply, format: nil)
            as? [String: Any] else {
            throw IZError.protocolViolation("image service replied without a dictionary")
        }
        return fields
    }
}

/// Channel that carries property lists over a lockdown session.
public struct IZLockdownTransportChannel: IZLockdownChannel {
    private let client: IZLockdownClient

    public init(client: IZLockdownClient) {
        self.client = client
    }

    public func exchange(_ request: Data) async throws -> Data {
        guard let fields = try PropertyListSerialization.propertyList(from: request, format: nil)
            as? [String: Any] else {
            throw IZError.invalidInput("image service request is not a dictionary")
        }
        let reply = try await client.perform(fields)
        return try PropertyListSerialization.data(fromPropertyList: reply, format: .xml, options: 0)
    }

    public func stream(_ payload: Data) async throws {
        throw IZError.unsupported(
            "the image service requires a streaming channel; connect the service socket directly"
        )
    }
}
