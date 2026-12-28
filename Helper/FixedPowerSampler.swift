import Foundation
import Darwin
#if SWIFT_PACKAGE
import WattHelperShared
#endif

public protocol HelperCaptureRunning: Sendable {
    func capture() async -> HelperCapture
}

/// Never accepts executable names, command arguments, environment, or output paths from a peer.
public struct FixedPowerSampler: HelperCaptureRunning {
    public static let executable = SystemFilePaths.powerMetrics
    public static let arguments = ["-f", "plist", "-n", "1", "-i", "1000", "-s", "cpu_power,gpu_power"]

    public static let appEnergyArguments = ["-f", "plist", "-a", "0", "-i", "5000", "-n", "1", "-s", "tasks", "--show-process-energy", "--show-process-coalition", "--show-responsible-pid"]
    private let mode: Mode
    public enum Mode: Sendable { case components, appEnergy }
    public init(mode: Mode = .components) { self.mode = mode }

    public func capture() async -> HelperCapture {
        await Self.captureCommand(executable: Self.executable,
                                  arguments: mode == .components ? Self.arguments : Self.appEnergyArguments,
                                  runtimeSeconds: mode == .components ? HelperLimits.runtimeSeconds : HelperLimits.appEnergyRuntimeSeconds,
                                  captureByteLimit: mode == .components ? HelperLimits.captureBytes : HelperLimits.appEnergyCaptureBytes)
    }

    // Internal, fixed fixtures for adversarial process tests; no XPC surface or caller-selected command.
    enum TestFixture: Sendable {
        case ignoresTermination, overflowingStreams, successful

        var script: String {
            switch self {
            case .ignoresTermination: return "trap '' TERM; echo $$; while :; do :; done"
            case .overflowingStreams: return "while :; do printf '0123456789abcdef0123456789abcdef'; printf 'fedcba9876543210fedcba9876543210' >&2; done"
            case .successful: return "printf 'fixture complete'"
            }
        }
    }

    static func captureFixture(_ fixture: TestFixture) async -> HelperCapture {
        await captureCommand(executable: SystemFilePaths.shell, arguments: ["-c", fixture.script])
    }

    #if DEBUG
    /// One fixed child, chosen by name. The name is not a path, a shell command, or an environment.
    public static func debugFixture(_ name: String) async -> HelperCapture? {
        let fixture: TestFixture?
        switch name {
        case "ignoresTermination": fixture = .ignoresTermination
        case "overflowingStreams": fixture = .overflowingStreams
        case "successful": fixture = .successful
        default: fixture = nil
        }
        guard let fixture else { return nil }
        return await captureFixture(fixture)
    }
    #endif

    #if DEBUG
    /// Tells a debug listener that `run` has a live child. Release builds omit this.
    public final class HelperDebugSpawn: @unchecked Sendable {
        public static let shared = HelperDebugSpawn()
        private let lock = NSLock()
        private var handler: (@Sendable () -> Void)?
        public func arm(_ handler: @escaping @Sendable () -> Void) { lock.withLock { self.handler = handler } }
        public func disarm() { lock.withLock { self.handler = nil } }
        func signal() {
            let handler = lock.withLock { self.handler }
            handler?()
        }
    }
    #endif

    private static func captureCommand(executable: String, arguments: [String],
                                       runtimeSeconds: TimeInterval = HelperLimits.runtimeSeconds,
                                       captureByteLimit: Int = HelperLimits.captureBytes) async -> HelperCapture {
        #if DEBUG
        await BoundedHelperProcess.capture(executable: executable, arguments: arguments, runtimeSeconds: runtimeSeconds, captureByteLimit: captureByteLimit) {
            HelperDebugSpawn.shared.signal()
        }
        #else
        await BoundedHelperProcess.capture(executable: executable, arguments: arguments, runtimeSeconds: runtimeSeconds, captureByteLimit: captureByteLimit)
        #endif
    }
}

/// One instance belongs to the daemon, shared by every authenticated connection.
public actor HelperSamplerCoordinator {
    private let runner: any HelperCaptureRunning
    private let energyRunner: any HelperCaptureRunning
    private var activeMode: FixedPowerSampler.Mode?
    private var activeID: UUID?
    private var energyWaiters = Set<UUID>()
    private var drainingEnergy = false
    private let now: @Sendable () -> Double
    private var lastStart: Double?
    private var active: Task<HelperCapture, Never>?
    private var accepting = true
    private var waitingRequests = 0

    public init(runner: any HelperCaptureRunning = FixedPowerSampler(),
                energyRunner: any HelperCaptureRunning = FixedPowerSampler(mode: .appEnergy),
                now: @escaping @Sendable () -> Double = { ProcessInfo.processInfo.systemUptime }) {
        self.runner = runner
        self.energyRunner = energyRunner
        self.now = now
    }

    /// Returns nil during the minimum interval; never queues or bursts missed acquisitions.
    public func capture(mode: FixedPowerSampler.Mode = .components) async -> HelperCapture? {
        guard accepting, waitingRequests < 16, !Task.isCancelled else { return nil }
        waitingRequests += 1
        defer { waitingRequests -= 1 }

        let task: Task<HelperCapture, Never>
        let acquisition: UUID
        if let active, let activeID {
            guard activeMode == mode, !drainingEnergy else { return nil }
            task = active
            acquisition = activeID
        } else {
            let start = now()
            if let lastStart, start - lastStart < HelperLimits.minimumStartInterval { return nil }
            lastStart = start
            let selectedRunner = mode == .components ? runner : energyRunner
            acquisition = UUID()
            task = Task { await selectedRunner.capture() }
            activeMode = mode
            activeID = acquisition
            active = task
        }

        let waiter = UUID()
        if mode == .appEnergy { energyWaiters.insert(waiter) }
        // Install cancellation while the actor owns the waiter registration. A caller
        // cancelled before admission starts no work. The last energy waiter cancels
        // the child; no new acquisition can start until that child has been reaped.
        let capture = await withTaskCancellationHandler {
            if Task.isCancelled, mode == .appEnergy {
                cancelEnergyWaiter(waiter, acquisition: acquisition)
            }
            return await task.value
        } onCancel: {
            if mode == .appEnergy {
                Task { await self.cancelEnergyWaiter(waiter, acquisition: acquisition) }
            }
        }
        if activeID == acquisition {
            finish(capture)
        }
        return Task.isCancelled ? nil : capture
    }

    private func cancelEnergyWaiter(_ waiter: UUID, acquisition: UUID) {
        guard activeID == acquisition, energyWaiters.remove(waiter) != nil else { return }
        if energyWaiters.isEmpty {
            drainingEnergy = true
            active?.cancel()
        }
    }

    private func finish(_ capture: HelperCapture) {
        active = nil
        activeID = nil
        activeMode = nil
        energyWaiters.removeAll()
        drainingEnergy = false
        if !capture.terminationConfirmed { accepting = false }
    }

    #if DEBUG
    var activeEnergyWaiterCount: Int { energyWaiters.count }
    #endif

    public func stop() async {
        accepting = false
        guard let active else { return }
        self.active?.cancel()
        let capture = await active.value
        finish(capture)
    }
}
