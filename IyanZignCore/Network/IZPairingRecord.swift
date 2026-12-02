//
//  IZPairingRecord.swift
//  IyanZignCore
//
//  The pairing record the operating system writes when a host and a device
//  establish trust. Every wireless session starts from this record: it holds the
//  host certificate, the host private key, the device certificate, the root
//  certificate, the device identifier, and the system identifier that lockdown
//  expects in `StartSession`.
//

import Foundation
import Security

/// A parsed pairing record.
public struct IZPairingRecord: Sendable, Equatable {
    /// Device identifier, a 40-character hexadecimal string on modern hardware.
    public let udid: String
    /// Host identifier chosen when the record was created.
    public let hostID: String
    /// System identifier of the pairing daemon that produced the record.
    public let systemBUID: String?
    /// Wireless MAC address, present when the record supports Wi-Fi sessions.
    public let wifiMACAddress: String?
    /// Device certificate in DER form.
    public let deviceCertificate: Data
    /// Host certificate in DER form.
    public let hostCertificate: Data
    /// Host private key, PEM or raw PKCS #1.
    public let hostPrivateKey: Data
    /// Root certificate in DER form.
    public let rootCertificate: Data
    /// Root private key, present only on records minted by a host tool.
    public let rootPrivateKey: Data?

    /// Whether the record can open a wireless session.
    public var supportsWireless: Bool {
        if let wifiMACAddress, !wifiMACAddress.isEmpty {
            return true
        }
        return false
    }

    /// Whether the record carries everything a lockdown session needs.
    public var isComplete: Bool {
        !udid.isEmpty
            && !hostID.isEmpty
            && !deviceCertificate.isEmpty
            && !hostCertificate.isEmpty
            && !hostPrivateKey.isEmpty
            && !rootCertificate.isEmpty
    }

    /// Create a record from its property-list representation.
    public init(plistData: Data) throws {
        let parsed = try PropertyListSerialization.propertyList(from: plistData, format: nil)
        guard let fields = parsed as? [String: Any] else {
            throw IZError.invalidInput("pairing record is not a dictionary")
        }
        func text(_ key: String) -> String? {
            fields[key] as? String
        }
        func data(_ key: String) -> Data? {
            fields[key] as? Data
        }
        guard let udid = text("UDID"), !udid.isEmpty else {
            throw IZError.invalidInput("pairing record is missing UDID")
        }
        guard let hostCertificate = data("HostCertificate"), !hostCertificate.isEmpty else {
            throw IZError.invalidInput("pairing record is missing HostCertificate")
        }
        guard let hostPrivateKey = data("HostPrivateKey"), !hostPrivateKey.isEmpty else {
            throw IZError.invalidInput("pairing record is missing HostPrivateKey")
        }
        guard let rootCertificate = data("RootCertificate"), !rootCertificate.isEmpty else {
            throw IZError.invalidInput("pairing record is missing RootCertificate")
        }
        self.udid = udid
        self.hostID = text("HostID") ?? ""
        self.systemBUID = text("SystemBUID")
        self.wifiMACAddress = text("WiFiMACAddress")
        self.deviceCertificate = data("DeviceCertificate") ?? Data()
        self.hostCertificate = hostCertificate
        self.hostPrivateKey = hostPrivateKey
        self.rootCertificate = rootCertificate
        self.rootPrivateKey = data("RootPrivateKey")
    }

    /// Load a record from disk.
    public init(contentsOf url: URL) throws {
        do {
            try self.init(plistData: Data(contentsOf: url))
        } catch let error as IZError {
            throw error
        } catch {
            throw IZError.io("pairing record at \(url.lastPathComponent) could not be read")
        }
    }

    /// Serialize the record back to a property list for storage in the vault.
    public func propertyList() throws -> Data {
        var fields: [String: Any] = [
            "UDID": udid,
            "HostID": hostID,
            "DeviceCertificate": deviceCertificate,
            "HostCertificate": hostCertificate,
            "HostPrivateKey": hostPrivateKey,
            "RootCertificate": rootCertificate
        ]
        if let systemBUID { fields["SystemBUID"] = systemBUID }
        if let wifiMACAddress { fields["WiFiMACAddress"] = wifiMACAddress }
        if let rootPrivateKey { fields["RootPrivateKey"] = rootPrivateKey }
        return try PropertyListSerialization.data(fromPropertyList: fields, format: .xml, options: 0)
    }

    /// Import the host certificate and key, returning the identity lockdown needs.
    public func importHostIdentity() throws -> IZTLSIdentity {
        try IZKeychain.importIdentity(
            certificate: hostCertificate,
            privateKey: hostPrivateKey,
            label: "com.iyanzign.pairing.\(udid)"
        )
    }

    /// The device certificate as a `SecCertificate`, when it parses.
    public var securityCertificate: SecCertificate? {
        SecCertificateCreateWithData(nil, deviceCertificate as CFData)
    }
}
