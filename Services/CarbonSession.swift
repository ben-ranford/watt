import Combine
import Foundation

@MainActor
final class CarbonSession: ObservableObject {
    private let preferences: PreferencesStore
    private let provider: any CarbonGridProvider
    private let history: CarbonHistoryStore
    private let location: any CarbonLocationDetecting
    private let clock: any WattClock
    private let schedules: Bool
    private var lookup: Task<Void, Never>?
    private var timer: Task<Void, Never>?
    private var generation = UUID()
    private var detectionGeneration = UUID()
    private var readingFloor = Date.distantPast
    private var lastRetentionCheck: Date?
    @Published private(set) var snapshot: CarbonGridSnapshot?
    @Published private(set) var fetching = false
    @Published private(set) var failure: ServiceFailure?
    @Published private(set) var locationState: CarbonLocationState = .idle
    @Published private(set) var historyBuckets: [CarbonEnergyBucket] = []
    @Published private(set) var historyFailure: ServiceFailure?
    @Published private(set) var isLowerCarbonWindow = false

    var now: Date { clock.now }
    var enabled: Bool { preferences.carbon.enabled }
    var region: CarbonRegion? { preferences.carbon.region }
    var historyEnabled: Bool { enabled && preferences.carbon.historyEnabled }
    var hasHistory: Bool { !historyBuckets.isEmpty }

    init(preferences: PreferencesStore, provider: any CarbonGridProvider = ProductionCarbonGridProvider(),
         history: CarbonHistoryStore = CarbonHistoryStore.production(),
         location: any CarbonLocationDetecting = SystemCarbonLocationDetector(),
         clock: any WattClock = SystemWattClock(), schedules: Bool = true) {
        self.preferences = preferences
        self.provider = provider
        self.history = history
        self.location = location
        self.clock = clock
        self.schedules = schedules
        _ = history.flush(at: now)
        resetReading()
        publishHistory()
        if enabled { startRegion() }
    }

    deinit {
        lookup?.cancel()
        timer?.cancel()
    }

    @discardableResult
    func enable(region: CarbonRegion) -> Bool {
        var next = preferences.carbon
        if !next.enabled { next.historyEnabled = true }
        next.consent = true
        next.region = region
        next.markOfferHandled()
        guard preferences.updateCarbon(next) else { return false }
        cancelDetection()
        startRegion()
        return true
    }

    @discardableResult
    func disable() -> Bool {
        var next = preferences.carbon
        next.consent = false
        next.historyEnabled = false
        guard preferences.updateCarbon(next) else { return false }
        cancelDetection()
        stopRegion()
        objectWillChange.send()
        return true
    }

    @discardableResult
    func changeRegion(_ region: CarbonRegion) -> Bool {
        guard enabled else { return false }
        if self.region == region { cancelDetection(); return true }
        return enable(region: region)
    }

    @discardableResult
    func setHistoryEnabled(_ enabled: Bool) -> Bool {
        guard self.enabled else { return false }
        var next = preferences.carbon
        next.historyEnabled = enabled
        guard preferences.updateCarbon(next) else { return false }
        resetReading()
        if enabled, let snapshot { history.applyGrid(snapshot, at: now, matchHistory: true) }
        _ = history.flush(at: now)
        publishHistory()
        objectWillChange.send()
        return true
    }

    @discardableResult
    func clearHistory() -> Bool {
        resetReading()
        let success = history.clear(at: now)
        if success {
            generation = UUID()
            lookup?.cancel()
            lookup = nil
            fetching = false
            scheduleTimer()
        }
        publishHistory()
        return success
    }

    func detectRegion() async {
        cancelDetection()
        let token = detectionGeneration
        locationState = .detecting
        let suggestion = await location.detect()
        guard detectionGeneration == token, !Task.isCancelled else { return }
        locationState = suggestion.map(CarbonLocationState.suggested) ?? .unavailable
    }

    func cancelDetection() {
        detectionGeneration = UUID()
        location.cancel()
        locationState = .idle
    }

    func record(reading: PowerReading, at timestamp: Date) {
        guard historyEnabled, let region else {
            if history.hasPrivateHistory && (lastRetentionCheck.map { timestamp.timeIntervalSince($0) >= 86_400 } ?? true) {
                lastRetentionCheck = timestamp
                history.prune(at: timestamp)
                _ = history.flush(at: timestamp)
                publishHistory()
            }
            return
        }
        guard reading.timestamp >= readingFloor else {
            history.resetReading()
            return
        }
        history.record(reading: reading, region: region, at: timestamp)
        if history.saveIfDue(at: timestamp) { publishHistory() }
    }

    func resetReading() {
        readingFloor = now
        history.resetReading()
    }

    func flush() {
        _ = history.flush(at: now)
        publishHistory()
    }

    func handleWake() {
        resetReading()
        updatePresentation()
        if enabled { refreshIfDue() }
    }

    // Exposed for deterministic clock-driven tests; normally driven by the
    // session's single timer and the wake notification.
    private var nextLookup: Date? {
        guard let region else { return nil }
        let normal = history.cachedGrid(for: region).map {
            $0.fetchedAt.addingTimeInterval(region.refreshInterval)
        }
        return [normal, history.cooldown(for: region)?.until].compactMap { $0 }.max()
    }

    func refreshIfDue() {
        guard enabled, let region, lookup == nil,
              nextLookup.map({ now >= $0 }) ?? true else { return }
        let token = generation
        let cached = history.cachedGrid(for: region)
        let requestedAt = now
        let priorFailures = history.cooldown(for: region)?.failures ?? 0
        // Reserve the provider slot durably before contacting the server.
        // Cancellation must not make another request immediately eligible.
        guard history.setCooldown(for: region, until: now.addingTimeInterval(region.refreshInterval),
                                  failures: priorFailures, at: now) else {
            failure = .persistence
            return
        }
        fetching = true
        lookup = Task { [weak self, provider] in
            do {
                let grid = try await provider.fetch(region: region, now: requestedAt, cached: cached)
                self?.complete(grid, token: token, region: region)
            } catch {
                self?.failed(error, token: token, region: region)
            }
        }
    }

    private func startRegion() {
        stopRegion()
        guard let region, enabled else { return }
        snapshot = history.cachedGrid(for: region)
        updatePresentation()
        // Initial production activation fetches only after committed consent.
        if schedules { refreshIfDue(); scheduleTimer() }
    }

    private func stopRegion() {
        generation = UUID()
        lookup?.cancel(); lookup = nil
        timer?.cancel(); timer = nil
        resetReading()
        _ = history.flush(at: now)
        publishHistory()
        snapshot = nil
        fetching = false
        failure = nil
        isLowerCarbonWindow = false
    }

    private func complete(_ grid: CarbonGridSnapshot, token: UUID, region: CarbonRegion) {
        guard generation == token, self.region == region, enabled else {
            if let retry = grid.retryAfter { extendCooldown(for: region, retry: retry) }
            return
        }
        guard grid.region == region else { failed(ServiceFailure.invalidData, token: token, region: region); return }
        lookup = nil
        fetching = false
        failure = nil
        snapshot = grid
        history.applyGrid(grid, at: now, matchHistory: historyEnabled)
        publishHistory()
        if let retry = grid.retryAfter {
            extendCooldown(for: region, retry: max(retry, region.refreshInterval))
        } else if let cooldown = history.cooldown(for: region),
                  cooldown.until <= grid.fetchedAt.addingTimeInterval(region.refreshInterval) {
            history.clearCooldown(for: region, at: now)
        }
        updatePresentation()
        scheduleTimer()
    }

    private func failed(_ error: Error, token: UUID, region: CarbonRegion) {
        let retry: TimeInterval
        if case CarbonProviderError.retryAfter(let seconds) = error { retry = seconds }
        else { retry = 0 }
        guard generation == token, self.region == region, enabled else {
            if retry > 0 { extendCooldown(for: region, retry: retry) }
            return
        }
        lookup = nil
        fetching = false
        failure = .network
        let count = min((history.cooldown(for: region)?.failures ?? 0) + 1, 5)
        let delay = region.refreshInterval * pow(2.0, Double(count - 1))
        extendCooldown(for: region, retry: max(delay, retry), failures: count)
        updatePresentation()
        scheduleTimer()
    }

    private func extendCooldown(for region: CarbonRegion, retry: TimeInterval, failures: Int? = nil) {
        let prior = history.cooldown(for: region)
        let deadline = max(prior?.until ?? now, now.addingTimeInterval(retry))
        _ = history.setCooldown(for: region, until: deadline,
                                failures: failures ?? prior?.failures ?? 0, at: now)
    }

    private func publishHistory() {
        historyBuckets = history.buckets
        historyFailure = history.failure
        lastRetentionCheck = now
    }

    private func updatePresentation() {
        let green = enabled && (snapshot?.isLowerCarbonWindow(at: now) ?? false)
        if green != isLowerCarbonWindow { isLowerCarbonWindow = green }
        objectWillChange.send()
    }

    private func scheduleTimer() {
        timer?.cancel()
        guard schedules, enabled else { return }
        // Wake only at hour/half-hour boundaries, freshness expiry, or refresh.
        let epoch = now.timeIntervalSince1970
        let interval: TimeInterval = region?.supportsForecast == true ? 1_800 : 86_400
        var deadline = Date(timeIntervalSince1970: (floor(epoch / interval) + 1) * interval)
        if let fetch = snapshot?.forecastFetchedAt {
            let expiry = fetch.addingTimeInterval(3_600.05)
            if expiry > now { deadline = min(deadline, expiry) }
        }
        if let nextLookup, lookup == nil { deadline = min(deadline, nextLookup) }
        let delay = max(0.05, deadline.timeIntervalSince(now))
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard let self else { return }
            _ = self.history.flush(at: self.now)
            self.publishHistory()
            self.updatePresentation()
            self.refreshIfDue()
            self.scheduleTimer()
        }
    }
}
