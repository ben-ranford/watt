import Combine
import Foundation

/// When automatic checks run. Launch is prompt and fixed; later attempts spread out
/// so a fleet does not hit the update host at the same moment.
struct AutomaticUpdateTiming: Equatable, Sendable {
    var launchDelay: TimeInterval
    var interval: TimeInterval
    var jitterFraction: Double
    var initialBackoff: TimeInterval
    var maximumBackoff: TimeInterval
    var busyRetry: TimeInterval
    var minimumDelay: TimeInterval

    static let production = AutomaticUpdateTiming(
        launchDelay: 30,
        interval: 24 * 60 * 60,
        jitterFraction: 0.10,
        initialBackoff: 15 * 60,
        maximumBackoff: 6 * 60 * 60,
        busyRetry: 15 * 60,
        minimumDelay: 0
    )

    /// `unit` is clamped to 0...1. Fraction 0.10 yields 90%...110% of `base`.
    static func scaled(_ base: TimeInterval, fraction: Double, unit: Double, minimum: TimeInterval) -> TimeInterval {
        let clampedUnit = min(1, max(0, unit))
        let clampedFraction = min(1, max(0, fraction))
        let factor = (1 - clampedFraction) + (2 * clampedFraction * clampedUnit)
        return max(minimum, base * factor)
    }
}

@MainActor
protocol UpdateJitter: AnyObject {
    func unit() -> Double
}

@MainActor
final class SystemUpdateJitter: UpdateJitter {
    func unit() -> Double { Double.random(in: 0...1) }
}

@MainActor
protocol UpdateScheduling: AnyObject {
    func schedule(after delay: TimeInterval, perform: @escaping @MainActor () -> Void) -> UUID
    func cancel(_ id: UUID)
}

/// How long a check waits. Under 10 minutes this is a timer with leeway.
/// At 10 minutes and beyond it is one background activity, which is the shortest
/// interval that scheduler is meant to coalesce. There is no polling loop.
enum UpdateWakePlan: Equatable, Sendable {
    case tolerantTimer(delay: TimeInterval, tolerance: TimeInterval)
    case backgroundActivity(interval: TimeInterval, tolerance: TimeInterval)

    static let backgroundMinimum: TimeInterval = 10 * 60
    static let toleranceFraction = 0.10

    static func make(delay: TimeInterval) -> UpdateWakePlan {
        let seconds = delay.isFinite ? max(0, delay) : 0
        let background = seconds >= backgroundMinimum
        let tolerance = Self.tolerance(for: seconds, background: background)
        if background {
            return .backgroundActivity(interval: seconds, tolerance: tolerance)
        }
        return .tolerantTimer(delay: seconds, tolerance: tolerance)
    }

    private static func tolerance(for delay: TimeInterval, background: Bool) -> TimeInterval {
        guard delay > 0 else { return 0 }
        let floor: TimeInterval = background ? 60 : 1
        return min(delay, max(floor, delay * toleranceFraction))
    }
}

enum UpdateActivityDisposition: Equatable, Sendable {
    case finished
    case deferred
}

@MainActor
protocol TolerantUpdateWaiting: AnyObject {
    func wait(delay: TimeInterval, tolerance: TimeInterval) async throws
}

/// One sleep. `tolerance` is leeway the kernel may use to coalesce the wake.
@MainActor
final class TaskTolerantUpdateWait: TolerantUpdateWaiting {
    func wait(delay: TimeInterval, tolerance: TimeInterval) async throws {
        try await Task.sleep(for: .seconds(max(0, delay)), tolerance: .seconds(max(0, tolerance)))
    }
}

@MainActor
protocol UpdateActivityCenter: AnyObject {
    func arm(interval: TimeInterval, tolerance: TimeInterval,
             fire: @escaping @MainActor (Bool) -> UpdateActivityDisposition)
    func invalidate()
}

/// One stable activity id so the system can remember this check across launches.
@MainActor
final class SystemUpdateActivityCenter: UpdateActivityCenter {
    static let identifier = "io.github.ben-ranford.watt.automatic-update"
    private var activity: NSBackgroundActivityScheduler?
    private var generation: UInt = 0
    private var fire: (@MainActor (Bool) -> UpdateActivityDisposition)?

    func arm(interval: TimeInterval, tolerance: TimeInterval,
             fire: @escaping @MainActor (Bool) -> UpdateActivityDisposition) {
        invalidate()
        generation &+= 1
        let token = generation
        let activity = NSBackgroundActivityScheduler(identifier: Self.identifier)
        activity.repeats = false
        activity.interval = interval
        activity.tolerance = tolerance
        activity.qualityOfService = .background
        self.activity = activity
        self.fire = fire
        activity.schedule { [weak self] completion in
            Task { @MainActor in
                let result = self?.result(token: token) ?? .finished
                completion(result)
            }
        }
    }

    func invalidate() {
        generation &+= 1
        fire = nil
        activity?.invalidate()
        activity = nil
    }

    private func result(token: UInt) -> NSBackgroundActivityScheduler.Result {
        guard token == generation, let fire, let activity else { return .finished }
        let disposition = fire(activity.shouldDefer)
        return disposition == .deferred ? .deferred : .finished
    }
}

/// Launch uses a tolerant timer. Later checks use a background activity.
/// A delay of zero still sleeps for nothing, so the caller yields.
@MainActor
final class EnergyAwareUpdateScheduler: UpdateScheduling {
    private struct DeferredWork {
        let id: UUID
        let delay: TimeInterval
        let perform: @MainActor () -> Void
    }

    private let waiting: any TolerantUpdateWaiting
    private let activities: any UpdateActivityCenter
    private var sleeps: [UUID: Task<Void, Never>] = [:]
    private var activityToken: UUID?
    private var deliveringActivity = false
    private var deferred: DeferredWork?
    private var queued: DeferredWork?

    init(waiting: any TolerantUpdateWaiting = TaskTolerantUpdateWait(),
         activities: any UpdateActivityCenter = SystemUpdateActivityCenter()) {
        self.waiting = waiting
        self.activities = activities
    }

    func schedule(after delay: TimeInterval, perform: @escaping @MainActor () -> Void) -> UUID {
        let id = UUID()
        if deliveringActivity {
            deferred = DeferredWork(id: id, delay: delay, perform: perform)
            return id
        }
        begin(id, delay: delay, perform: perform)
        return id
    }

    func cancel(_ id: UUID) {
        if deferred?.id == id { deferred = nil }
        if queued?.id == id { queued = nil }
        sleeps.removeValue(forKey: id)?.cancel()
        if activityToken == id {
            activityToken = nil
            activities.invalidate()
        }
    }

    private func begin(_ id: UUID, delay: TimeInterval, perform: @escaping @MainActor () -> Void) {
        switch UpdateWakePlan.make(delay: delay) {
        case .tolerantTimer(let delay, let tolerance):
            sleeps[id] = Task { @MainActor in
                do { try await self.waiting.wait(delay: delay, tolerance: tolerance) } catch { return }
                guard !Task.isCancelled, self.sleeps[id] != nil else { return }
                self.sleeps[id] = nil
                perform()
            }
        case .backgroundActivity(let interval, let tolerance):
            activityToken = id
            activities.arm(interval: interval, tolerance: tolerance) { [weak self] shouldDefer in
                guard let self else { return .finished }
                return self.finishActivity(id: id, shouldDefer: shouldDefer, perform: perform)
            }
        }
    }

    private func finishActivity(id: UUID, shouldDefer: Bool,
                                perform: @MainActor () -> Void) -> UpdateActivityDisposition {
        guard activityToken == id else { return .finished }
        if shouldDefer { return .deferred }
        deliveringActivity = true
        activityToken = nil
        perform()
        deliveringActivity = false
        let next = deferred
        deferred = nil
        if let next {
            queued = next
            Task { @MainActor in
                guard let queued = self.queued, queued.id == next.id else { return }
                self.queued = nil
                self.begin(queued.id, delay: queued.delay, perform: queued.perform)
            }
        }
        return .finished
    }
}

/// Owns the timer only. The router owns check, download, verification and install.
@MainActor
final class AutomaticUpdateCoordinator {
    private let router: AppRouter
    private let preferences: PreferencesStore
    private let scheduler: any UpdateScheduling
    private let timing: AutomaticUpdateTiming
    private let jitter: any UpdateJitter
    private var token: UUID?
    private var failures = 0
    private var started = false
    private var checkInFlight = false
    private var observation: AnyCancellable?

    init(router: AppRouter, preferences: PreferencesStore, scheduler: any UpdateScheduling,
         timing: AutomaticUpdateTiming = .production, jitter: any UpdateJitter = SystemUpdateJitter()) {
        self.router = router
        self.preferences = preferences
        self.scheduler = scheduler
        self.timing = timing
        self.jitter = jitter
    }

    func start() {
        guard !started else { return }
        started = true
        guard router.canScheduleAutomaticChecks else { return }
        observation = preferences.$checkForUpdatesAutomatically
            .removeDuplicates()
            .sink { [weak self] enabled in
                self?.apply(enabled)
            }
    }

    private func apply(_ enabled: Bool) {
        if enabled {
            guard token == nil, !checkInFlight else { return }
            arm(after: timing.launchDelay)
        } else if let token {
            scheduler.cancel(token)
            self.token = nil
        }
    }

    private func arm(after delay: TimeInterval) {
        if let token { scheduler.cancel(token) }
        token = scheduler.schedule(after: delay) { [weak self] in
            self?.token = nil
            self?.runScheduledCheck()
        }
    }

    private func runScheduledCheck() {
        guard preferences.checkForUpdatesAutomatically, !checkInFlight else { return }
        let startedCheck = router.checkForUpdatesInBackground(isEnabled: { [weak self] in
            self?.preferences.checkForUpdatesAutomatically == true
        }, finished: { [weak self] outcome in
            guard let self else { return }
            self.checkInFlight = false
            guard self.preferences.checkForUpdatesAutomatically else { return }
            self.arm(after: self.delay(for: outcome))
        })
        if startedCheck {
            checkInFlight = true
        } else if preferences.checkForUpdatesAutomatically {
            arm(after: scaled(timing.busyRetry))
        }
    }

    private func delay(for outcome: ServiceOutcome<String?>) -> TimeInterval {
        switch outcome {
        case .success:
            failures = 0
            return scaled(timing.interval)
        case .failure(.cancelled):
            return scaled(timing.busyRetry)
        case .failure:
            failures = min(failures + 1, 10)
            let multiplier = pow(2, Double(failures - 1))
            return scaled(min(timing.maximumBackoff, timing.initialBackoff * multiplier))
        }
    }

    private func scaled(_ base: TimeInterval) -> TimeInterval {
        AutomaticUpdateTiming.scaled(base, fraction: timing.jitterFraction, unit: jitter.unit(), minimum: timing.minimumDelay)
    }
}
