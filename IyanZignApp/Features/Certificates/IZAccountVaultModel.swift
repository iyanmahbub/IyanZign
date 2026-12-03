//
//  IZAccountVaultModel.swift
//  IyanZign
//
//  Up to five account slots. Metadata stays in preferences; each password is a
//  separate Keychain item. The selected slot and its per-account identifier
//  ledger drive the quota dashboard and automatic slot selection.
//

import Foundation
import IyanZignCore
import Observation
import Security

struct IZAppleAccountSlot: Identifiable, Codable, Sendable, Equatable {
    let id: UUID
    var label: String
    var appleID: String
    var teamIdentifier: String
    var createdAt: Date
    var isVerified: Bool
    var appIdentifiers: [String]

    init(
        id: UUID = UUID(),
        label: String,
        appleID: String,
        teamIdentifier: String = "",
        createdAt: Date = Date(),
        isVerified: Bool = false,
        appIdentifiers: [String] = []
    ) {
        self.id = id
        self.label = label
        self.appleID = appleID
        self.teamIdentifier = teamIdentifier
        self.createdAt = createdAt
        self.isVerified = isVerified
        self.appIdentifiers = appIdentifiers
    }

    var quotaUsed: Int {
        appIdentifiers.count
    }

    var quotaRemaining: Int {
        max(0, IZAccountVaultModel.weeklyQuota - quotaUsed)
    }
}

@MainActor
@Observable
final class IZAccountVaultModel {
    nonisolated static let capacity = 5
    nonisolated static let weeklyQuota = 10
    private static let storageKey = "IZAppleAccountSlots"
    private static let activeKey = "IZAppleAccountActiveSlot"
    private static let keychainService = "com.iyanzign.accounts"

    private(set) var slots: [IZAppleAccountSlot] = []
    var activeSlotID: UUID? {
        didSet {
            defaults.set(activeSlotID?.uuidString, forKey: Self.activeKey)
        }
    }
    var statusMessage = "No account slots yet."

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        slots = Self.decode(defaults.data(forKey: Self.storageKey))
        if let raw = defaults.string(forKey: Self.activeKey) {
            activeSlotID = UUID(uuidString: raw)
        }
        if activeSlotID == nil || !slots.contains(where: { $0.id == activeSlotID }) {
            activeSlotID = slots.first?.id
        }
    }

    var activeSlot: IZAppleAccountSlot? {
        slots.first { $0.id == activeSlotID }
    }

    /// Add an account and keep its password in a dedicated Keychain slot.
    func add(label: String, appleID: String, password: String, teamIdentifier: String) throws {
        guard slots.count < Self.capacity else {
            throw IZError.invalidInput("all five account slots are full")
        }
        guard !appleID.isEmpty, !password.isEmpty else {
            throw IZError.invalidInput("an account and password are required")
        }
        let slot = IZAppleAccountSlot(
            label: label.isEmpty ? "Account \(slots.count + 1)" : label,
            appleID: appleID,
            teamIdentifier: teamIdentifier
        )
        try Self.storePassword(password, account: slot.id.uuidString)
        slots.append(slot)
        if activeSlotID == nil {
            activeSlotID = slot.id
        }
        persist()
        statusMessage = "Added \(slot.label)."
    }

    /// Remove a slot and its isolated Keychain item.
    func remove(_ slot: IZAppleAccountSlot) {
        Self.deletePassword(account: slot.id.uuidString)
        slots.removeAll { $0.id == slot.id }
        if activeSlotID == slot.id {
            activeSlotID = slots.first?.id
        }
        persist()
        statusMessage = "Removed \(slot.label)."
    }

    /// Mark a slot verified after the user enters the six-digit session code.
    func completeVerification(code: String, for slot: IZAppleAccountSlot) throws {
        guard code.count == 6, code.allSatisfy(\.isNumber) else {
            throw IZError.invalidInput("enter the six-digit verification code")
        }
        guard let index = slots.firstIndex(where: { $0.id == slot.id }) else {
            throw IZError.notFound("the account slot is gone")
        }
        slots[index].isVerified = true
        persist()
        statusMessage = "\(slots[index].label) is verified for this session."
    }

    /// Reserve the least-used slot for `bundleIdentifier`, reusing an existing
    /// assignment before consuming a new identifier.
    func smartSlot(for bundleIdentifier: String) -> IZAppleAccountSlot? {
        if let existing = slots.first(where: { $0.appIdentifiers.contains(bundleIdentifier) }) {
            activeSlotID = existing.id
            return existing
        }
        let candidate = slots
            .filter(\.isVerified)
            .min { $0.quotaUsed < $1.quotaUsed }
        guard let candidate, candidate.quotaRemaining > 0 else {
            statusMessage = "Every verified account has reached its identifier quota."
            return nil
        }
        if let index = slots.firstIndex(where: { $0.id == candidate.id }) {
            slots[index].appIdentifiers.append(bundleIdentifier)
            activeSlotID = candidate.id
            persist()
            statusMessage = "Assigned \(bundleIdentifier) to \(candidate.label)."
            return slots[index]
        }
        return nil
    }

    /// Release an identifier so its slot can be recycled.
    func recycle(bundleIdentifier: String) {
        for index in slots.indices {
            slots[index].appIdentifiers.removeAll { $0 == bundleIdentifier }
        }
        persist()
        statusMessage = "Recycled \(bundleIdentifier)."
    }

    // MARK: - Private

    private func persist() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(slots) else {
            return
        }
        defaults.set(data, forKey: Self.storageKey)
    }

    private static func decode(_ data: Data?) -> [IZAppleAccountSlot] {
        guard let data else {
            return []
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode([IZAppleAccountSlot].self, from: data)) ?? []
    }

    private static func storePassword(_ password: String, account: String) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlock,
            kSecValueData as String: Data(password.utf8)
        ]
        SecItemDelete(query as CFDictionary)
        let status = SecItemAdd(query as CFDictionary, nil)
        guard status == errSecSuccess else {
            throw IZError.io("the account vault refused the password (status \(status))")
        }
    }

    private static func deletePassword(account: String) {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keychainService,
            kSecAttrAccount as String: account
        ]
        SecItemDelete(query as CFDictionary)
    }
}
