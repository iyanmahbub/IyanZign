//
//  IyanZignLiveActivity.swift
//  IyanZignShared
//
//  The surface a signing or install operation presents while the app is in the
//  background. Both the app and its widget extension compile this type so the
//  activity content always matches.
//

#if os(iOS)
import ActivityKit
#endif
import Foundation

#if os(iOS)
/// Live operation shown on the Lock Screen and in the Dynamic Island.
public struct IZOperationActivityAttributes: ActivityAttributes, Sendable {
    /// Stable operation identity.
    public let operationID: String
    /// Short operation label, for example "Sign" or "Install".
    public let operation: String
    /// Application or package name.
    public let subject: String

    public init(operationID: String, operation: String, subject: String) {
        self.operationID = operationID
        self.operation = operation
        self.subject = subject
    }

    /// Values that change as the operation advances.
    public struct ContentState: Codable, Hashable, Sendable {
        /// Normalized progress from zero to one.
        public var progress: Double
        /// Short stage label.
        public var stage: String
        /// Whether the operation has finished.
        public var isComplete: Bool
        /// Whether a completed operation failed.
        public var failed: Bool

        public init(progress: Double, stage: String, isComplete: Bool = false, failed: Bool = false) {
            self.progress = min(1, max(0, progress))
            self.stage = stage
            self.isComplete = isComplete
            self.failed = failed
        }
    }
}
#endif

/// Process-local live activity ownership. The app starts, updates, and ends one
/// activity at a time; stale activities from a previous launch are cleaned up.
@MainActor
public final class IZOperationActivityCenter {
    /// Shared center.
    public static let shared = IZOperationActivityCenter()

    #if os(iOS)
    private var activity: Activity<IZOperationActivityAttributes>?
    #endif

    private init() {}

    /// Whether Live Activities are enabled and permitted by the user.
    public var isAvailable: Bool {
        #if os(iOS)
        return ActivityAuthorizationInfo().areActivitiesEnabled
        #else
        return false
        #endif
    }

    /// Begin an operation, replacing any previous activity.
    public func start(operationID: String, operation: String, subject: String, stage: String) {
        #if os(iOS)
        guard isAvailable else {
            return
        }
        Task {
            await endExisting()
            do {
                activity = try Activity.request(
                    attributes: IZOperationActivityAttributes(
                        operationID: operationID,
                        operation: operation,
                        subject: subject
                    ),
                    content: .init(
                        state: IZOperationActivityAttributes.ContentState(
                            progress: 0,
                            stage: stage
                        ),
                        staleDate: Date().addingTimeInterval(3600)
                    )
                )
            } catch {
                activity = nil
            }
        }
        #endif
    }

    /// Publish progress for the active operation.
    public func update(progress: Double, stage: String) {
        #if os(iOS)
        guard let activity else {
            return
        }
        Task {
            await activity.update(
                .init(
                    state: IZOperationActivityAttributes.ContentState(
                        progress: progress,
                        stage: stage
                    ),
                    staleDate: Date().addingTimeInterval(3600)
                )
            )
        }
        #endif
    }

    /// Finish the active operation with a compact terminal state.
    public func finish(stage: String, failed: Bool = false) {
        #if os(iOS)
        guard let activity else {
            return
        }
        self.activity = nil
        Task {
            let state = IZOperationActivityAttributes.ContentState(
                progress: failed ? 0 : 1,
                stage: stage,
                isComplete: true,
                failed: failed
            )
            await activity.end(
                .init(state: state, staleDate: nil),
                dismissalPolicy: .after(Date().addingTimeInterval(8))
            )
        }
        #endif
    }

    /// End the active operation immediately.
    public func end() {
        #if os(iOS)
        guard let activity else {
            return
        }
        self.activity = nil
        Task {
            let state = IZOperationActivityAttributes.ContentState(
                progress: 1,
                stage: "Finished",
                isComplete: true
            )
            await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .immediate)
        }
        #endif
    }

    #if os(iOS)
    private func endExisting() async {
        for activity in Activity<IZOperationActivityAttributes>.activities {
            let state = IZOperationActivityAttributes.ContentState(
                progress: 1,
                stage: "Finished",
                isComplete: true
            )
            await activity.end(.init(state: state, staleDate: nil), dismissalPolicy: .immediate)
        }
        activity = nil
    }
    #endif
}
