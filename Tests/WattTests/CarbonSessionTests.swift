import XCTest
@testable import Watt

private actor CarbonTestProvider: CarbonGridProvider {
    private(set) var calls: [CarbonRegion] = []
    private(set) var sources: [CarbonDataSource] = []
    var error: CarbonProviderError?
    init(error: CarbonProviderError? = nil) { self.error = error }
    func fetch(region: CarbonRegion, now: Date, cached: CarbonGridSnapshot?) async throws -> CarbonGridSnapshot {
        try await fetch(region: region, source: region.defaultSource, now: now, cached: cached)
    }
    func fetch(region: CarbonRegion, source: CarbonDataSource, now: Date, cached _: CarbonGridSnapshot?) async throws -> CarbonGridSnapshot {
        calls.append(region)
        sources.append(source)
        if let error { throw error }
        return .init(
            region: region,
            actuals: [],
            forecasts: [],
            forecastFetchedAt: nil,
            fetchedAt: now,
            metadata: .init(source: source)
        )
    }
    var count: Int { calls.count }
}

private actor CarbonPausedProvider: CarbonGridProvider {
    private var continuation: CheckedContinuation<CarbonGridSnapshot, Never>?
    var waiting: Bool { continuation != nil }
    func fetch(region _: CarbonRegion, now _: Date, cached _: CarbonGridSnapshot?) async throws -> CarbonGridSnapshot {
        await withCheckedContinuation { continuation = $0 }
    }
    func complete(_ snapshot: CarbonGridSnapshot) {
        continuation?.resume(returning: snapshot)
        continuation = nil
    }
}

@MainActor
private final class CarbonTestLocation: CarbonLocationDetecting {
    var calls = 0
    var region: CarbonRegion?
    func detect() async -> CarbonRegion? { calls += 1; return region }
    func cancel() { () }
}

@MainActor
final class CarbonSessionTests: XCTestCase {
    func testConsentEnablesHistoryByDefaultAndOfferAndLocationDoNot() async {
        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        let provider = CarbonTestProvider()
        let location = CarbonTestLocation()
        let session = CarbonSession(preferences: preferences, provider: provider,
                                    history: CarbonHistoryStore(), location: location, schedules: false)
        session.refreshIfDue()
        XCTAssertFalse(session.enabled)
        XCTAssertFalse(session.historyEnabled)
        XCTAssertEqual(location.calls, 0)
        XCTAssertTrue(preferences.markCarbonOfferHandled())
        XCTAssertFalse(session.enabled)
        await session.detectRegion()
        XCTAssertEqual(location.calls, 1)
        XCTAssertEqual(session.locationState, .unavailable)
        XCTAssertFalse(session.enabled)
        let initialCount = await provider.count
        XCTAssertEqual(initialCount, 0)
        XCTAssertTrue(session.enable(region: .nsw))
        XCTAssertTrue(session.historyEnabled)
        session.refreshIfDue()
        for _ in 0..<100 where session.fetching { await Task.yield() }
        let consentCount = await provider.count
        XCTAssertEqual(consentCount, 1)
        XCTAssertTrue(session.disable())
        session.refreshIfDue()
        XCTAssertNil(session.snapshot)
        XCTAssertFalse(session.isLowerCarbonWindow)
        let disabledCount = await provider.count
        XCTAssertEqual(disabledCount, 1)
        let reloaded = PreferencesStore(storage: storage)
        XCTAssertFalse(reloaded.carbon.enabled)
        XCTAssertFalse(reloaded.carbon.historyEnabled)
        XCTAssertTrue(reloaded.carbon.offerHandled)
    }

    func testDisableBeforeLookupTaskStartsDoesNotContactProvider() async {
        let provider = CarbonTestProvider()
        let session = CarbonSession(preferences: PreferencesStore(storage: InMemoryStorage()),
                                    provider: provider, history: CarbonHistoryStore(),
                                    location: CarbonTestLocation(), schedules: false)
        XCTAssertTrue(session.enable(region: .nsw, source: .openElectricity, acceptedCommunityTerms: true))
        session.refreshIfDue()
        XCTAssertTrue(session.fetching)
        XCTAssertTrue(session.disable())
        for _ in 0..<100 { await Task.yield() }
        let count = await provider.count
        XCTAssertEqual(count, 0)
        XCTAssertNil(session.snapshot)
    }

    func testUpgradeAndLiveConsentAreIndependent() async {
        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        XCTAssertTrue(preferences.updateCarbon(.init(region: .nsw, consent: true, historyEnabled: false, offerHandledVersion: 1)))
        XCTAssertFalse(preferences.carbon.offerHandled)
        let provider = CarbonTestProvider()
        let session = CarbonSession(preferences: preferences, provider: provider, history: CarbonHistoryStore(),
                                    location: CarbonTestLocation(), schedules: false)
        XCTAssertEqual(session.source, .aemo)
        XCTAssertTrue(preferences.markCarbonOfferHandled())
        XCTAssertTrue(preferences.carbon.offerHandled)
        XCTAssertEqual(session.source, .aemo)
        XCTAssertFalse(session.changeSource(.openElectricity))
        XCTAssertFalse(session.enable(region: .greatBritain, source: .openElectricity, acceptedCommunityTerms: true))
        XCTAssertTrue(session.changeSource(.openElectricity, acceptedCommunityTerms: true))
        XCTAssertFalse(session.historyEnabled)
        XCTAssertEqual(session.source, .openElectricity)
        session.refreshIfDue()
        for _ in 0..<1_000 where session.fetching { await Task.yield() }
        let sources = await provider.sources
        XCTAssertEqual(sources, [.openElectricity])
        XCTAssertTrue(session.changeRegion(.greatBritain))
        XCTAssertEqual(session.source, .neso)
        XCTAssertTrue(session.changeRegion(.vic))
        XCTAssertEqual(session.source, .openElectricity)
        XCTAssertFalse(session.historyEnabled)
        XCTAssertEqual(PreferencesStore(storage: storage).carbon.source, .openElectricity)
        XCTAssertTrue(session.changeSource(.aemo))
        XCTAssertEqual(PreferencesStore(storage: storage).carbon.source, .aemo)
    }

    func testLiveAccessDenialPersistsAcrossRelaunchAndRegionUntilExplicitRetry() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.json")
        let clock = FakeWattClock()
        let preferences = PreferencesStore()
        let provider = CarbonTestProvider(error: .accessDenied)
        let session = CarbonSession(preferences: preferences, provider: provider,
                                    history: CarbonHistoryStore(url: url), location: CarbonTestLocation(),
                                    clock: clock, schedules: false)
        XCTAssertTrue(session.enable(region: .nsw, source: .openElectricity, acceptedCommunityTerms: true))
        session.refreshIfDue()
        for _ in 0..<1_000 where session.fetching { await Task.yield() }
        XCTAssertTrue(session.accessDenied)
        XCTAssertFalse(session.isLowerCarbonWindow)
        XCTAssertTrue(session.changeRegion(.vic))
        clock.advance(by: 86_400)
        session.refreshIfDue()
        let reconstructed = CarbonSession(preferences: preferences, provider: provider,
                                          history: CarbonHistoryStore(url: url), location: CarbonTestLocation(),
                                          clock: clock, schedules: false)
        XCTAssertTrue(reconstructed.accessDenied)
        reconstructed.refreshIfDue()
        let blockedCount = await provider.count
        XCTAssertEqual(blockedCount, 1)
        XCTAssertTrue(reconstructed.retryLiveSource())
        for _ in 0..<1_000 where reconstructed.fetching { await Task.yield() }
        let retriedCount = await provider.count
        XCTAssertEqual(retriedCount, 2)
        XCTAssertTrue(reconstructed.accessDenied)
    }

    func testLiveGuidanceExpiresOnWakeWithoutAnOpenPanel() {
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = FakeWattClock(now: end)
        let history = CarbonHistoryStore()
        let factors = (0...288).map { index -> CarbonIntensityInterval in
            let start = end.addingTimeInterval(Double(index - 289) * 300)
            return .init(start: start, end: start.addingTimeInterval(300),
                         gramsPerKWh: index == 288 ? 50 : 200 + Double(index % 50))
        }
        history.applyGrid(.init(
            region: .nsw,
            actuals: factors,
            forecasts: [],
            forecastFetchedAt: nil,
            fetchedAt: end,
            metadata: .init(source: .openElectricity)
        ),
                          at: end, matchHistory: false)
        let session = CarbonSession(preferences: PreferencesStore(), provider: CarbonTestProvider(),
                                    history: history, location: CarbonTestLocation(), clock: clock, schedules: false)
        XCTAssertTrue(session.enable(region: .nsw, source: .openElectricity, acceptedCommunityTerms: true))
        XCTAssertTrue(session.isLowerCarbonWindow)
        clock.advance(by: 1_201)
        session.handleWake()
        XCTAssertFalse(session.isLowerCarbonWindow)
    }

    func testFailedConsentDoesNotEnableLookup() {
        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        let session = CarbonSession(preferences: preferences, provider: CarbonTestProvider(),
                                    history: CarbonHistoryStore(), location: CarbonTestLocation(), schedules: false)
        storage.failWrites = true
        XCTAssertFalse(session.enable(region: .greatBritain))
        XCTAssertFalse(session.enabled)
        XCTAssertFalse(session.fetching)
        XCTAssertFalse(session.historyEnabled)
    }

    func testRegionChangesPreserveExplicitRecordingPreference() {
        let session = CarbonSession(preferences: PreferencesStore(), provider: CarbonTestProvider(),
                                    history: CarbonHistoryStore(), location: CarbonTestLocation(), schedules: false)
        XCTAssertTrue(session.enable(region: .nsw))
        XCTAssertTrue(session.historyEnabled)
        XCTAssertTrue(session.setHistoryEnabled(false))
        XCTAssertTrue(session.changeRegion(.greatBritain))
        XCTAssertFalse(session.historyEnabled)
        XCTAssertTrue(session.enable(region: .vic))
        XCTAssertFalse(session.historyEnabled)
        XCTAssertTrue(session.disable())
        XCTAssertTrue(session.enable(region: .nsw))
        XCTAssertTrue(session.historyEnabled)
    }

    func testRecordingEpochRejectsEarlierAcquisitions() {
        let clock = FakeWattClock()
        let history = CarbonHistoryStore()
        let preferences = PreferencesStore()
        let session = CarbonSession(preferences: preferences, provider: CarbonTestProvider(),
                                    history: history, location: CarbonTestLocation(), clock: clock, schedules: false)
        func record(_ date: Date) {
            let reading = PowerReading(
                mode: .chargerInput,
                watts: nil,
                battery: .init(batteryState: .charging),
                telemetry: .init(chargerWatts: 60),
                observation: .init(timestamp: date, capabilities: .init(charger: .available), source: .fixture)
            )
            session.record(reading: reading, at: clock.now)
        }
        let earlier = clock.now
        clock.advance(by: 10)
        XCTAssertTrue(session.enable(region: .nsw))
        XCTAssertTrue(session.setHistoryEnabled(true))
        record(earlier)
        clock.advance(by: 30); record(clock.now)
        XCTAssertTrue(history.buckets.isEmpty)
        clock.advance(by: 60); record(clock.now)
        XCTAssertEqual(history.buckets.map(\.wattHours), [1])
        let beforeSwitch = clock.now
        clock.advance(by: 10)
        XCTAssertTrue(session.changeRegion(.vic))
        record(beforeSwitch)
        clock.advance(by: 30); record(clock.now)
        XCTAssertEqual(history.buckets.map(\.region), [.nsw])
        clock.advance(by: 60); record(clock.now)
        XCTAssertEqual(history.buckets.map(\.region), [.nsw, .vic])
        let beforeClear = clock.now
        clock.advance(by: 10)
        XCTAssertTrue(session.clearHistory())
        record(beforeClear)
        clock.advance(by: 30); record(clock.now)
        XCTAssertTrue(history.buckets.isEmpty)
        let beforeWake = clock.now
        clock.advance(by: 10); session.handleWake()
        record(beforeWake)
        clock.advance(by: 30); record(clock.now)
        XCTAssertTrue(history.buckets.isEmpty)
    }

    func test429CooldownPersistsAcrossToggleRegionAndRelaunch() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.json")
        let clock = FakeWattClock()
        let preferences = PreferencesStore()
        let provider = CarbonTestProvider(error: .retryAfter(172_800))
        let session = CarbonSession(preferences: preferences, provider: provider,
                                    history: CarbonHistoryStore(url: url), location: CarbonTestLocation(), clock: clock, schedules: false)
        XCTAssertTrue(session.enable(region: .nsw))
        session.refreshIfDue()
        for _ in 0..<1_000 where session.fetching { await Task.yield() }
        XCTAssertEqual(session.failure, .network)
        XCTAssertTrue(session.disable())
        XCTAssertTrue(session.enable(region: .vic))
        session.refreshIfDue()
        clock.advance(by: 90_000)
        session.refreshIfDue()
        let firstCount = await provider.count
        XCTAssertEqual(firstCount, 1)
        let reconstructed = CarbonSession(preferences: preferences, provider: provider,
                                          history: CarbonHistoryStore(url: url), location: CarbonTestLocation(),
                                          clock: clock, schedules: false)
        reconstructed.refreshIfDue()
        let secondCount = await provider.count
        XCTAssertEqual(secondCount, 1)
        clock.advance(by: 82_801)
        reconstructed.refreshIfDue()
        for _ in 0..<1_000 where reconstructed.fetching { await Task.yield() }
        let thirdCount = await provider.count
        XCTAssertEqual(thirdCount, 2)
    }

    func testStaleCompletionCannotRepopulateClearedSession() async {
        let clock = FakeWattClock()
        let preferences = PreferencesStore()
        let provider = CarbonPausedProvider()
        let history = CarbonHistoryStore()
        let session = CarbonSession(preferences: preferences, provider: provider,
                                    history: history, location: CarbonTestLocation(), clock: clock, schedules: false)
        XCTAssertTrue(session.enable(region: .greatBritain))
        session.refreshIfDue()
        for _ in 0..<1_000 {
            if await provider.waiting { break }
            await Task.yield()
        }
        XCTAssertTrue(session.clearHistory())
        await provider.complete(.init(region: .greatBritain, actuals: [], forecasts: [],
                                      forecastFetchedAt: clock.now, fetchedAt: clock.now))
        for _ in 0..<100 { await Task.yield() }
        XCTAssertNil(session.snapshot)
        XCTAssertFalse(session.fetching)
        XCTAssertFalse(session.isLowerCarbonWindow)
        XCTAssertNil(history.cachedGrid(for: .greatBritain))
    }

    func testFailedRefreshPreservesValidForecastUntilExpiry() async {
        let start = Date(timeIntervalSince1970: floor(1_700_000_000.0 / 3_600) * 3_600)
        let clock = FakeWattClock(now: start)
        let history = CarbonHistoryStore()
        let forecasts = (0..<48).map { index in
            CarbonIntensityInterval(start: start.addingTimeInterval(Double(index) * 1_800),
                                    end: start.addingTimeInterval(Double(index + 1) * 1_800),
                                    gramsPerKWh: index < 4 ? 50 : 500)
        }
        let cached = CarbonGridSnapshot(region: .greatBritain, actuals: [], forecasts: forecasts,
                                        forecastFetchedAt: start, fetchedAt: start)
        history.applyGrid(cached, at: start, matchHistory: false)
        let session = CarbonSession(preferences: PreferencesStore(), provider: CarbonTestProvider(error: .unavailable),
                                    history: history, location: CarbonTestLocation(), clock: clock, schedules: false)
        XCTAssertTrue(session.enable(region: .greatBritain))
        XCTAssertTrue(session.isLowerCarbonWindow)
        clock.advance(by: 1_800)
        session.refreshIfDue()
        for _ in 0..<1_000 where session.fetching { await Task.yield() }
        XCTAssertEqual(session.failure, .network)
        XCTAssertEqual(session.snapshot, cached)
        XCTAssertTrue(session.isLowerCarbonWindow)
        clock.advance(by: 1_801)
        session.handleWake()
        XCTAssertFalse(session.isLowerCarbonWindow)
        XCTAssertEqual(session.snapshot, cached)
    }

    func testLocationSuggestionsConservativelyFallBack() {
        func suggest(_ lat: Double, _ lon: Double, _ accuracy: Double = 100) -> CarbonRegion? {
            CarbonRegionSuggestion.region(latitude: lat, longitude: lon, accuracy: accuracy)
        }
        XCTAssertEqual(suggest(-33.87, 151.21), .nsw)
        XCTAssertEqual(suggest(-35.30, 149.12), .nsw)
        XCTAssertEqual(suggest(-37.81, 144.96), .vic)
        XCTAssertEqual(suggest(-27.47, 153.03), .qld)
        XCTAssertEqual(suggest(-34.93, 138.60), .sa)
        XCTAssertEqual(suggest(-42.88, 147.33), .tas)
        XCTAssertEqual(suggest(51.51, -0.12), .greatBritain)
        XCTAssertNil(suggest(-31.95, 115.85))
        XCTAssertNil(suggest(53.35, -6.26))
        XCTAssertNil(suggest(-36.25, 146))
        XCTAssertNil(suggest(-33.87, 151.21, 50_000))
    }
}

@MainActor
final class CarbonHistoryTests: XCTestCase {
    private func reading(_ date: Date, watts: Double? = 60) -> PowerReading {
        PowerReading(
            mode: .chargerInput,
            watts: nil,
            battery: .init(batteryState: watts == nil ? .discharging : .charging),
            telemetry: .init(chargerWatts: watts),
            observation: .init(timestamp: date, capabilities: .init(battery: .unknown, charger: watts == nil ? .disconnected : .available), source: .fixture)
        )
    }

    func testMeasuredEnergyAndActualFactorsAcrossBoundary() {
        let store = CarbonHistoryStore()
        let start = CarbonRegion.greatBritain.bucketStart(containing: .init(timeIntervalSince1970: 1_700_000_000))
        let boundary = start.addingTimeInterval(1_800)
        let before = boundary.addingTimeInterval(-30)
        let after = boundary.addingTimeInterval(30)
        store.record(reading: reading(before), region: .greatBritain, at: before)
        store.record(reading: reading(after), region: .greatBritain, at: after)
        XCTAssertEqual(store.buckets.count, 2)
        let factors = [
            CarbonIntensityInterval(start: start, end: boundary, gramsPerKWh: 500),
            CarbonIntensityInterval(start: boundary, end: boundary.addingTimeInterval(1_800), gramsPerKWh: 100)
        ]
        store.applyGrid(.init(region: .greatBritain, actuals: factors, forecasts: [],
                              forecastFetchedAt: nil, fetchedAt: after), at: after, matchHistory: true)
        XCTAssertEqual(store.buckets.map(\.wattHours), [0.5, 0.5])
        XCTAssertEqual(store.buckets.compactMap(\.estimatedGrams), [0.25, 0.05])
    }

    func testResetAndRollbackDoNotBridgeOrDuplicateEnergy() {
        let store = CarbonHistoryStore()
        let first = CarbonRegion.nsw.bucketStart(containing: .init(timeIntervalSince1970: 1_700_000_000))
        func record(_ seconds: Double, watts: Double? = 60) {
            let time = first.addingTimeInterval(seconds)
            store.record(reading: reading(time, watts: watts), region: .nsw, at: time)
        }
        record(0); record(60); record(60); record(30); record(60); record(120)
        XCTAssertEqual(store.buckets.map(\.wattHours), [2])
        record(180, watts: nil)
        record(240); store.resetReading(); record(300); record(600)
        XCTAssertEqual(store.buckets.map(\.wattHours), [2])
        XCTAssertTrue(store.clear(at: first.addingTimeInterval(600)))
        XCTAssertTrue(store.buckets.isEmpty)
    }

    func testClearOrdersAfterBackgroundSaveAndReportsFailure() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.json")
        let store = CarbonHistoryStore(url: url)
        let first = CarbonRegion.nsw.bucketStart(containing: .init(timeIntervalSince1970: 1_700_000_000))
        let last = first.addingTimeInterval(60)
        store.record(reading: reading(first), region: .nsw, at: first)
        store.record(reading: reading(last), region: .nsw, at: last)
        XCTAssertTrue(store.saveIfDue(at: last))
        XCTAssertTrue(store.clear(at: last))
        XCTAssertTrue(CarbonHistoryStore(url: url).buckets.isEmpty)

        let blocked = CarbonHistoryStore(url: url.appendingPathComponent("unwritable.json"))
        blocked.record(reading: reading(first), region: .nsw, at: first)
        blocked.record(reading: reading(last), region: .nsw, at: last)
        XCTAssertFalse(blocked.clear(at: last))
        XCTAssertEqual(blocked.failure, .persistence)
        XCTAssertEqual(blocked.buckets.count, 1)
    }

    func testPersistedHighWaterAndRetention() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("history.json")
        let store = CarbonHistoryStore(url: url)
        let first = CarbonRegion.nsw.bucketStart(containing: .init(timeIntervalSince1970: 1_700_000_000))
        let last = first.addingTimeInterval(60)
        store.record(reading: reading(first), region: .nsw, at: first)
        store.record(reading: reading(last), region: .nsw, at: last)
        XCTAssertTrue(store.flush(at: last))
        let loaded = CarbonHistoryStore(url: url)
        loaded.record(reading: reading(first), region: .nsw, at: first)
        loaded.record(reading: reading(last), region: .nsw, at: last)
        XCTAssertEqual(loaded.buckets.map(\.wattHours), [1])
        let expiry = first.addingTimeInterval(32 * 86_400)
        let session = CarbonSession(preferences: PreferencesStore(), provider: CarbonTestProvider(),
                                    history: loaded, location: CarbonTestLocation(), clock: FakeWattClock(now: expiry),
                                    schedules: false)
        XCTAssertFalse(session.hasHistory)
        let reloaded = CarbonHistoryStore(url: url)
        XCTAssertTrue(reloaded.buckets.isEmpty)
        XCTAssertFalse(reloaded.hasPrivateHistory)
    }
}
