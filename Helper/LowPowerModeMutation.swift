import Foundation
#if SWIFT_PACKAGE
import WattHelperShared
#endif

public protocol LowPowerModeSetting: Sendable {
    func setEnabled(_ enabled: Bool) async -> HelperCapture
}

/// The caller chooses a Boolean only. The executable and every argument stay in the helper.
public struct FixedLowPowerModeSetter: LowPowerModeSetting {
    private let run: @Sendable (String, [String]) async -> HelperCapture

    public init() {
        run = { await BoundedHelperProcess.capture(executable: $0, arguments: $1) }
    }

    init(run: @escaping @Sendable (String, [String]) async -> HelperCapture) {
        self.run = run
    }

    public func setEnabled(_ enabled: Bool) async -> HelperCapture {
        await run(SystemFilePaths.powerManagement, ["-a", "lowpowermode", enabled ? "1" : "0"])
    }
}

/// One instance per daemon. Busy writers are refused so their intentions cannot queue past an update.
public actor LowPowerModeMutation {
    private let setter: any LowPowerModeSetting
    private var active: Task<HelperCapture, Never>?
    private var accepting = true
    private var terminationConfirmed = true

    public init(setter: any LowPowerModeSetting) {
        self.setter = setter
    }

    public var capability: HelperReplyStatus { accepting ? .ready : .unavailable }

    public func setEnabled(_ enabled: Bool) async -> HelperReplyStatus {
        guard accepting, !Task.isCancelled else { return .unavailable }
        guard active == nil else { return .busy }
        let task = Task { await setter.setEnabled(enabled) }
        active = task
        let capture = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            task.cancel()
        }
        terminationConfirmed = capture.terminationConfirmed
        if !terminationConfirmed { accepting = false }
        active = nil
        guard accepting, !Task.isCancelled, capture.status == .completed,
              capture.exitStatus == 0 else { return .unavailable }
        return .ready
    }

    /// Closes admission before suspension. Never acknowledges maintenance without proof of exit.
    public func stop() async -> Bool {
        accepting = false
        guard let active else { return terminationConfirmed }
        active.cancel()
        return await active.value.terminationConfirmed
    }
}
