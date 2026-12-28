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
    var source: CarbonDataSource? { preferences.carbon.source }
    var accessDenied: Bool {
        guard enabled, let region, let source else { return false }
        return history.cooldown(for: region, source: source)?.denied == true
    }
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
        let remembered = preferences.carbon
        let selected: CarbonDataSource = if region == .greatBritain {
            .neso
        } else if remembered.australianSource == .openElectricity && remembered.acceptedCommunityTerms == true {
            .openElectricity
        } else {
            .aemo
        }
        return enable(region: region, source: selected,
                      acceptedCommunityTerms: remembered.acceptedCommunityTerms == true)
    }

    @discardableResult
    func enable(region: CarbonRegion, source: CarbonDataSource, acceptedCommunityTerms: Bool = false,
                recordHistory: Bool? = nil) -> Bool {
        guard source.supports(region),
              source != .openElectricity || acceptedCommunityTerms else { return false }
        var next = preferences.carbon
        if !next.enabled { next.historyEnabled = true }
        if let recordHistory { next.historyEnabled = recordHistory }
        next.consent = true
        next.region = region
        if region != .greatBritain {
            next.australianSource = source
            next.acceptedCommunityTerms = source == .openElectricity && acceptedCommunityTerms
        }
        next.markOfferHandled()
        guard preferences.updateCarbon(next) else { return false }
        cancelDetection()
        startRegion()
        return true
    }

    @discardableResult
    func changeSource(_ source: CarbonDataSource, acceptedCommunityTerms: Bool = false) -> Bool {
        guard enabled, let region, source.supports(region),
              source != .openElectricity || acceptedCommunityTerms else { return false }
        if self.source == source { return true }
        // An explicit live-source selection may clear a previous access denial.
        if source == .openElectricity && history.cooldown(for: region, source: source)?.denied == true {
            guard history.clearCooldown(for: region, source: source, at: now) else {
                failure = .persistence
                return false
            }
        }
        return enable(region: region, source: source, acceptedCommunityTerms: acceptedCommunityTerms)
    }

    @discardableResult
    func retryLiveSource() -> Bool {
        guard enabled, let region, source == .openElectricity, accessDenied, lookup == nil else { return false }
        guard history.clearCooldown(for: region, source: .openElectricity, at: now) else {
            failure = .persistence
            return false
        }
        failure = nil
        updatePresentation()
        refreshIfDue(force: true)
        scheduleTimer()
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
        guard historyEnabled, let region, let source else {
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
        history.record(reading: reading, region: region, source: source, at: timestamp)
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
        guard let region, let source, !accessDenied else { return nil }
        let normal = history.cachedGrid(for: region, source: source).map {
            $0.fetchedAt.addingTimeInterval(source.refreshInterval)
        }
        return [normal, history.cooldown(for: region, source: source)?.until].compactMap { $0 }.max()
    }

    func refreshIfDue() { refreshIfDue(force: false) }

    private func refreshIfDue(force: Bool) {
        guard enabled, let region, let source, !accessDenied, lookup == nil,
              force || (nextLookup.map({ now >= $0 }) ?? true) else { return }
        let token = generation
        let cached = history.cachedGrid(for: region, source: source)
        let requestedAt = now
        let priorFailures = history.cooldown(for: region, source: source)?.failures ?? 0
        // Reserve the provider slot durably before contacting the server.
        // Cancellation must not make another request immediately eligible.
        guard history.setCooldown(for: region, source: source, until: now.addingTimeInterval(source.refreshInterval),
                                  failures: priorFailures, at: now) else {
            failure = .persistence
            return
        }
        fetching = true
        lookup = Task { [weak self, provider] in
            do {
                try Task.checkCancellation()
                let grid = try await provider.fetch(region: region, source: source, now: requestedAt, cached: cached)
                self?.complete(grid, token: token, region: region, source: source)
            } catch {
                self?.failed(error, token: token, region: region, source: source)
            }
        }
    }

    private func startRegion() {
        stopRegion()
        guard let region, let source, enabled else { return }
        snapshot = history.cachedGrid(for: region, source: source)
        if let snapshot { history.applyGrid(snapshot, at: now, matchHistory: true); publishHistory() }
        if accessDenied { failure = .network }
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

    private func complete(_ grid: CarbonGridSnapshot, token: UUID, region: CarbonRegion, source: CarbonDataSource) {
        guard generation == token, self.region == region, self.source == source, enabled else {
            if let retry = grid.retryAfter { extendCooldown(for: region, source: source, retry: retry) }
            return
        }
        guard grid.region == region, grid.source == source else {
            failed(ServiceFailure.invalidData, token: token, region: region, source: source)
            return
        }
        lookup = nil
        fetching = false
        failure = nil
        snapshot = grid
        // Reconcile previously consented energy even when new recording is paused.
        history.applyGrid(grid, at: now, matchHistory: true)
        publishHistory()
        if let retry = grid.retryAfter {
            extendCooldown(for: region, source: source, retry: max(retry, source.refreshInterval))
        } else if let cooldown = history.cooldown(for: region, source: source),
                  !cooldown.denied, cooldown.until <= grid.fetchedAt.addingTimeInterval(source.refreshInterval) {
            _ = history.clearCooldown(for: region, source: source, at: now)
        }
        updatePresentation()
        scheduleTimer()
    }

    private func failed(_ error: Error, token: UUID, region: CarbonRegion, source: CarbonDataSource) {
        let retry: TimeInterval
        if case CarbonProviderError.retryAfter(let seconds) = error { retry = seconds }
        else { retry = 0 }
        let denied = source == .openElectricity && (error as? CarbonProviderError) == .accessDenied
        guard generation == token, self.region == region, self.source == source, enabled else {
            if retry > 0 { extendCooldown(for: region, source: source, retry: retry) }
            // A canceled request can return a provider-wide denial after a
            // same-source region switch or disable. Honor it for later lookups.
            if denied && self.source == source {
                extendCooldown(for: region, source: source, retry: source.refreshInterval, denied: true)
                if enabled { failure = .network; updatePresentation(); scheduleTimer() }
            }
            return
        }
        lookup = nil
        fetching = false
        failure = .network
        let count = min((history.cooldown(for: region, source: source)?.failures ?? 0) + 1, 5)
        let delay = source.refreshInterval * pow(2.0, Double(count - 1))
        extendCooldown(for: region, source: source, retry: max(delay, retry), failures: count, denied: denied)
        updatePresentation()
        scheduleTimer()
    }

    private func extendCooldown(for region: CarbonRegion, source: CarbonDataSource, retry: TimeInterval,
                                failures: Int? = nil, denied: Bool = false) {
        let prior = history.cooldown(for: region, source: source)
        let deadline = max(prior?.until ?? now, now.addingTimeInterval(retry))
        if !history.setCooldown(for: region, source: source, until: deadline,
                                failures: failures ?? prior?.failures ?? 0, at: now,
                                denied: denied || prior?.denied == true) {
            failure = .persistence
        }
    }

    private func publishHistory() {
        historyBuckets = history.buckets
        historyFailure = history.failure
        lastRetentionCheck = now
    }

    private func updatePresentation() {
        let green = enabled && !accessDenied && (snapshot?.isLowerCarbonWindow(at: now) ?? false)
        if green != isLowerCarbonWindow { isLowerCarbonWindow = green }
        objectWillChange.send()
    }

    private func scheduleTimer() {
        timer?.cancel()
        guard schedules, enabled else { return }
        // Wake only at hour/half-hour boundaries, freshness expiry, or refresh.
        let epoch = now.timeIntervalSince1970
        let interval = source?.bucketDuration ?? 86_400
        var deadline = Date(timeIntervalSince1970: (floor(epoch / interval) + 1) * interval)
        if let fetch = snapshot?.forecastFetchedAt {
            let expiry = fetch.addingTimeInterval(3_600.05)
            if expiry > now { deadline = min(deadline, expiry) }
        }
        if source == .openElectricity, let end = snapshot?.latestHistoricalActual(at: now)?.end {
            let expiry = end.addingTimeInterval(CarbonGridSnapshot.observedFreshness + 0.05)
            if expiry > now { deadline = min(deadline, expiry) }
        }
        if let nextLookup, lookup == nil, failure != .persistence { deadline = min(deadline, nextLookup) }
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
