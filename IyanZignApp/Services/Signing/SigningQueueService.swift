//
//  SigningQueueService.swift
//  IyanZign
//
//  Serializes signing work so certificate access and package mutation never
//  overlap. The coordinator owns the queue; callers only enqueue requests.
//

import Foundation
import IyanZignCore

struct IZSigningRequest: Sendable, Equatable, Identifiable {
    let id: UUID
    let packageURL: URL
    let displayName: String

    init(id: UUID = UUID(), packageURL: URL, displayName: String) {
        self.id = id
        self.packageURL = packageURL
        self.displayName = displayName
    }
}

actor SigningQueueService {
    private var pending: [IZSigningRequest] = []
    private var isProcessing = false

    func enqueue(_ request: IZSigningRequest) {
        pending.append(request)
    }

    func next() -> IZSigningRequest? {
        pending.isEmpty ? nil : pending.removeFirst()
    }

    func drain() -> [IZSigningRequest] {
        defer { pending.removeAll() }
        return pending
    }

    var count: Int {
        pending.count
    }
}
