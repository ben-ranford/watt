import AppKit
import SwiftUI
import XCTest
@testable import Watt

@MainActor
final class PowerHistoryTests: XCTestCase {
    func testRetentionConstantsAreCoarserThanLiveSampling() {
        XCTAssertEqual(PowerHistoryRetention.recordingInterval, 60, accuracy: 0.001)
        XCTAssertEqual(PowerHistoryRetention.maximumAge, 7 * 24 * 60 * 60, accuracy: 0.001)
        XCTAssertEqual(PowerHistoryRetention.maximumSamples, 7 * 24 * 60)
        XCTAssertEqual(PowerHistoryRetention.hoursWindow, 6 * 60 * 60, accuracy: 0.001)
        XCTAssertEqual(PowerHistoryRetention.daysWindow, PowerHistoryRetention.maximumAge, accuracy: 0.001)
        XCTAssertEqual(PowerHistoryRetention.daysBucket, 15 * 60, accuracy: 0.001)
        XCTAssertEqual(PowerHistoryRetention.batchSize, 5)
        XCTAssertGreaterThan(PowerHistoryRetention.recordingInterval, 5)
        XCTAssertGreaterThan(PowerHistoryRetention.recordingInterval, PowerReadingStore.samplingDelay(for: 1))
        XCTAssertGreaterThan(PowerHistoryRetention.recordingInterval, PowerReadingStore.samplingDelay(for: 2))
        XCTAssertGreaterThan(PowerHistoryRetention.recordingInterval, PowerReadingStore.samplingDelay(for: 5))
        XCTAssertEqual(PowerReadingStore.samplingDelay(for: 2), 2, accuracy: 0.001)
        XCTAssertEqual(PowerReadingStore.samplingDelay(for: 5), 4.5, accuracy: 0.001)
    }

    func testWritesAndReadsSamples() async throws {
        let clock = FakeWattClock()
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("history.json")
        let recorder = PowerHistoryRecorder(storage: PowerHistoryFileStore(fileURL: url), clock: clock)
        await recorder.waitUntilLoaded()
        recorder.record(reading: reading(at: clock.now, battery: 10, charger: 30, system: 20), estimate: nil, at: clock.now)
        let estimate = estimatePair(at: clock.now)
        recorder.enrichLatest(estimate: estimate, at: clock.now)
        await recorder.flush()
        XCTAssertNil(recorder.failure)
        XCTAssertEqual(recorder.samples.count, 1)
        assertClose(recorder.samples[0].batteryDeltaWatts, 10)
        assertClose(recorder.samples[0].chargerInputWatts, 30)
        assertClose(recorder.samples[0].systemDrawWatts, 20)
        assertClose(recorder.samples[0].cpuEstimateWatts, 4.5)
        assertClose(recorder.samples[0].gpuEstimateWatts, 1.25)
        let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
        XCTAssertEqual(values.isExcludedFromBackup, true)
        let loaded = PowerHistoryRecorder(storage: PowerHistoryFileStore(fileURL: url), clock: clock)
        await loaded.waitUntilLoaded()
        XCTAssertEqual(loaded.samples, recorder.samples)
        XCTAssertNil(loaded.failure)
    }

    func testRetentionDropsTheOldestSamplesFirst() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let extra = 5
        let total = PowerHistoryRetention.maximumSamples + extra
        let samples = (0..<total).map { index in
            PowerHistorySample(timestamp: now.addingTimeInterval(TimeInterval(index)),
                               batteryDeltaWatts: Double(index), systemDrawWatts: 1)
        }
        let end = now.addingTimeInterval(TimeInterval(total - 1))
        let kept = PowerHistoryRetention.applying(samples.reversed(), now: end)
        XCTAssertEqual(kept.count, PowerHistoryRetention.maximumSamples)
        assertClose(kept.first?.batteryDeltaWatts, Double(extra))
        assertClose(kept.last?.batteryDeltaWatts, Double(total - 1))
        XCTAssertLessThan(kept[0].timestamp, kept[1].timestamp)
        let aged = PowerHistoryRetention.applying([
            PowerHistorySample(timestamp: end, batteryDeltaWatts: 2, systemDrawWatts: 1),
            PowerHistorySample(timestamp: end.addingTimeInterval(-PowerHistoryRetention.maximumAge - 1),
                               batteryDeltaWatts: -1, systemDrawWatts: 1)
        ], now: end)
        XCTAssertEqual(aged.count, 1)
        assertClose(aged[0].batteryDeltaWatts, 2)
    }

    func testRecorderDropsSamplesOlderThanTheMaximumAge() async {
        let clock = FakeWattClock()
        let recorder = await recorder(clock: clock)
        recorder.record(reading: reading(at: clock.now, battery: -4, charger: nil, system: 4), estimate: nil, at: clock.now)
        clock.advance(by: PowerHistoryRetention.maximumAge + PowerHistoryRetention.recordingInterval)
        recorder.record(reading: reading(at: clock.now, battery: 8, charger: 12, system: 4), estimate: nil, at: clock.now)
        XCTAssertEqual(recorder.samples.count, 1)
        assertClose(recorder.samples[0].batteryDeltaWatts, 8)
        XCTAssertGreaterThan(recorder.samples[0].timestamp, clock.now.addingTimeInterval(-PowerHistoryRetention.maximumAge))
    }

    func testSamplesInsideTheIntervalAreNotRecordedTwice() async {
        let clock = FakeWattClock()
        let recorder = await recorder(clock: clock)
        recorder.record(reading: reading(at: clock.now, battery: 1, charger: 2, system: 3), estimate: nil, at: clock.now)
        clock.advance(by: 10)
        recorder.record(reading: reading(at: clock.now, battery: 9, charger: 2, system: 3), estimate: nil, at: clock.now)
        XCTAssertEqual(recorder.samples.count, 1)
        assertClose(recorder.samples[0].batteryDeltaWatts, 1)
        clock.advance(by: 50)
        recorder.record(reading: reading(at: clock.now, battery: 6, charger: 2, system: 3), estimate: nil, at: clock.now)
        XCTAssertEqual(recorder.samples.count, 2)
        assertClose(recorder.samples[0].batteryDeltaWatts, 1)
        assertClose(recorder.samples[1].batteryDeltaWatts, 6)
        recorder.record(reading: .unavailable, estimate: nil, at: clock.now)
        XCTAssertEqual(recorder.samples.count, 2)
    }

    func testOptionalCpuAndGpuAreOmittedWithoutAnEstimate() async throws {
        let clock = FakeWattClock()
        let recorder = await recorder(clock: clock)
        recorder.record(reading: reading(at: clock.now, battery: 1, charger: 2, system: 3), estimate: nil, at: clock.now)
        XCTAssertNil(recorder.samples[0].cpuEstimateWatts)
        XCTAssertNil(recorder.samples[0].gpuEstimateWatts)
        let encoded = try JSONEncoder().encode(recorder.samples)
        let json = try XCTUnwrap(String(data: encoded, encoding: .utf8))
        XCTAssertFalse(json.contains("cpu"))
        XCTAssertFalse(json.contains("gpu"))
        clock.advance(by: PowerHistoryRetention.recordingInterval)
        recorder.record(reading: reading(at: clock.now, battery: 1, charger: 2, system: 3),
                        estimate: estimatePair(at: clock.now.addingTimeInterval(-1)), at: clock.now)
        assertClose(recorder.samples[1].cpuEstimateWatts, 4.5)
        assertClose(recorder.samples[1].gpuEstimateWatts, 1.25)
    }

    func testMissingHistoryFileStartsEmpty() async throws {
        let clock = FakeWattClock()
        let url = try temporaryDirectory().appendingPathComponent("missing.json")
        let recorder = PowerHistoryRecorder(storage: PowerHistoryFileStore(fileURL: url), clock: clock)
        await recorder.waitUntilLoaded()
        XCTAssertTrue(recorder.samples.isEmpty)
        XCTAssertNil(recorder.failure)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
    }

    func testCorruptHistoryDoesNotCrashOrWipePreferences() async throws {
        let clock = FakeWattClock()
        let directory = try temporaryDirectory()
        let url = directory.appendingPathComponent("history.json")
        try Data("{".utf8).write(to: url)
        let preferencesStorage = InMemoryStorage()
        let preferences = PreferencesStore(storage: preferencesStorage)
        preferences.displayMode = .charger
        let saved = preferencesStorage.values
        let recorder = PowerHistoryRecorder(storage: PowerHistoryFileStore(fileURL: url), clock: clock)
        await recorder.waitUntilLoaded()
        XCTAssertEqual(recorder.failure, .invalidData)
        XCTAssertTrue(recorder.samples.isEmpty)
        XCTAssertEqual(preferences.displayMode, .charger)
        XCTAssertNil(preferences.persistenceFailure)
        XCTAssertEqual(preferencesStorage.values, saved)

        let store = PowerReadingStore(currentReading: .unavailable, clock: clock)
        store.attachHistory(recorder)
        let next = reading(at: clock.now, battery: 3, charger: 4, system: 5)
        XCTAssertTrue(store.accept(next, generation: store.generation))
        XCTAssertEqual(store.currentReading, next)
        XCTAssertNil(store.failure)
        await recorder.flush()
        XCTAssertNil(recorder.failure)
        XCTAssertEqual(preferences.displayMode, .charger)
        XCTAssertEqual(preferencesStorage.values, saved)
        let recovered = PowerHistoryRecorder(storage: PowerHistoryFileStore(fileURL: url), clock: clock)
        await recovered.waitUntilLoaded()
        XCTAssertEqual(recovered.samples.count, 1)
        XCTAssertNil(recovered.failure)
        assertClose(recovered.samples[0].systemDrawWatts, 5)
    }

    func testInvalidSampleIsDroppedAndAValidSiblingIsKept() async throws {
        let clock = FakeWattClock()
        let url = try temporaryDirectory().appendingPathComponent("history.json")
        let valid = PowerHistorySample(timestamp: clock.now, batteryDeltaWatts: 2, systemDrawWatts: 8)
        let invalid = PowerHistorySample(timestamp: clock.now.addingTimeInterval(60), chargerInputWatts: -5, systemDrawWatts: 1)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .secondsSince1970
        try encoder.encode([valid, invalid]).write(to: url)
        let recorder = PowerHistoryRecorder(storage: PowerHistoryFileStore(fileURL: url), clock: clock)
        await recorder.waitUntilLoaded()
        XCTAssertEqual(recorder.samples, [valid])
        XCTAssertNil(recorder.failure)
    }

    func testLiveReadingUpdatesWhenHistorySaveFails() async {
        let clock = FakeWattClock()
        let storage = MemoryHistoryStorage()
        storage.failSaves = true
        let recorder = PowerHistoryRecorder(storage: storage, clock: clock)
        await recorder.waitUntilLoaded()
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.displayMode = .draw
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock)
        store.attachHistory(recorder)
        for index in 0..<PowerHistoryRetention.batchSize {
            let sample = reading(at: clock.now, battery: Double(index), charger: 10, system: 11)
            XCTAssertTrue(store.accept(sample, generation: store.generation))
            clock.advance(by: PowerHistoryRetention.recordingInterval)
        }
        await recorder.flush()
        XCTAssertEqual(recorder.failure, .persistence)
        XCTAssertNil(store.failure)
        assertClose(store.currentReading.watts ?? -1, Double(PowerHistoryRetention.batchSize - 1))
        let later = reading(at: clock.now, battery: 40, charger: 10, system: 11)
        XCTAssertTrue(store.accept(later, generation: store.generation))
        XCTAssertEqual(store.currentReading, later)
        XCTAssertNil(store.failure)
        XCTAssertEqual(preferences.displayMode, .draw)
        XCTAssertNil(preferences.persistenceFailure)
        XCTAssertEqual(recorder.samples.count, PowerHistoryRetention.batchSize + 1)
    }

    func testHistoryRecordingCannotRaiseTheRefreshCadence() async {
        let clock = FakeWattClock()
        let storage = MemoryHistoryStorage()
        storage.blockSaves = true
        let recorder = PowerHistoryRecorder(storage: storage, clock: clock)
        await recorder.waitUntilLoaded()
        let scheduler = HistoryScriptedScheduler()
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock,
                                      telemetry: HistoryClockTelemetry(clock: clock), scheduler: scheduler)
        store.attachHistory(recorder)
        store.setComponentSamplingPolicy { false }
        let task = Task { await store.runSampling(interval: { 2 }) }
        defer { task.cancel() }

        let cycles = PowerHistoryRetention.batchSize
        let sawFirstPause = await wait { scheduler.pauses.count == 1 }
        XCTAssertTrue(sawFirstPause)
        for _ in 1..<cycles {
            let count = scheduler.pauses.count
            clock.advance(by: PowerHistoryRetention.recordingInterval)
            scheduler.resumeNext()
            let advanced = await wait { scheduler.pauses.count > count }
            XCTAssertTrue(advanced)
        }
        let delay = PowerReadingStore.samplingDelay(for: 2)
        let tolerance = PowerReadingStore.samplingTolerance(for: delay)
        XCTAssertEqual(scheduler.pauses.count, cycles)
        XCTAssertTrue(scheduler.pauses.allSatisfy {
            abs($0.delay - delay) < 0.001 && abs($0.tolerance - tolerance) < 0.001
        })
        XCTAssertFalse(scheduler.pauses.contains { abs($0.delay - PowerHistoryRetention.recordingInterval) < 0.001 })
        let saveStarted = await wait { storage.startedSaves >= 1 }
        XCTAssertTrue(saveStarted)
        XCTAssertEqual(storage.startedSaves, 1)
        XCTAssertEqual(storage.completedSaves, 0)
        XCTAssertNil(store.failure)
        XCTAssertEqual(recorder.samples.count, cycles)
        XCTAssertEqual(store.currentReading.timestamp, clock.now)
        storage.releaseSaves()
        let saveFinished = await wait { storage.completedSaves >= 1 }
        XCTAssertTrue(saveFinished)
        XCTAssertNil(store.failure)
    }

    func testSamplerSourceDoesNotAddAHistoryTimer() throws {
        let store = try source("Services/PowerReadingStore.swift")
        XCTAssertEqual(store.components(separatedBy: "scheduler.pause").count - 1, 2)
        XCTAssertTrue(store.contains("history?.record(reading: reading, estimate: freshComponentEstimate, at: clock.now)"))
        XCTAssertFalse(store.contains("await history"))
        let history = try source("Services/PowerHistoryStore.swift")
        XCTAssertTrue(history.contains(".userDomainMask"))
        XCTAssertTrue(history.contains("isExcludedFromBackup"))
        XCTAssertTrue(history.contains("history.json"))
        XCTAssertFalse(history.contains(".localDomainMask"))
        for forbidden in ["NSUbiquitous", "ubiquity", "URLSession", "ProductionHelper", "HelperIPC", "Timer(", "scheduledTimer"] {
            XCTAssertFalse(history.contains(forbidden), forbidden)
            XCTAssertFalse(store.contains("history.\(forbidden)"), forbidden)
        }
        let chart = try source("Features/Settings/Views/PowerHistoryChartView.swift")
        XCTAssertTrue(chart.contains("import Charts"))
        XCTAssertTrue(chart.contains("WattColors"))
        XCTAssertTrue(chart.contains("WattTypography"))
        XCTAssertTrue(chart.contains("disablesAnimations = true"))
        XCTAssertTrue(chart.contains("LineMark"))
        XCTAssertFalse(chart.contains("Timer("))
        XCTAssertFalse(chart.contains("TimelineView"))
        let settings = try source("Features/Settings/Views/SettingsRootView.swift")
        XCTAssertTrue(settings.contains("PowerHistoryControls("))
        XCTAssertTrue(settings.contains("PowerHistoryCopy.footer"))
        XCTAssertTrue(settings.contains("historySection"))
        let app = try source("App/WattApp.swift")
        XCTAssertTrue(app.contains("attachHistory"))
        XCTAssertTrue(app.contains("PowerHistoryFileStore.productionURL()"))
        let panel = try source("Features/MenuBar/Views/StatusPanelView.swift")
        XCTAssertTrue(panel.contains("Button(\"Settings…\", action: onSettings)"))
        XCTAssertTrue(panel.contains("Button(\"Quit Watt?\", action: onQuit)"))
    }

    func testHistoryFileIsInTheUserApplicationSupportDirectory() {
        let support = URL(fileURLWithPath: FixtureLocations.path("tmp", "watt-user-support"), isDirectory: true)
        let url = PowerHistoryFileStore.fileURL(in: support)
        XCTAssertEqual(url.lastPathComponent, "history.json")
        XCTAssertEqual(url.deletingLastPathComponent().lastPathComponent, "Watt")
        XCTAssertFalse(url.path.hasPrefix(FixtureLocations.path("Library", "")))
    }

    func testStoreForwardsAFreshCpuAndGpuEstimate() async {
        let clock = FakeWattClock()
        let recorder = await recorder(clock: clock)
        let pair = estimatePair(at: clock.now.addingTimeInterval(-1))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock,
                                      componentTelemetry: HistoryComponentTelemetry(pair: pair))
        store.attachHistory(recorder)
        await store.refreshComponents()
        let sample = reading(at: clock.now, battery: 7, charger: 8, system: 9)
        XCTAssertTrue(store.accept(sample, generation: store.generation))
        XCTAssertEqual(recorder.samples.count, 1)
        assertClose(recorder.samples[0].cpuEstimateWatts, 4.5)
        assertClose(recorder.samples[0].gpuEstimateWatts, 1.25)
        XCTAssertNil(store.failure)
    }

    func testHoursAndDaysWindowsUseTheRecordedChannels() {
        let bucket = PowerHistoryRetention.daysBucket
        let start = Date(timeIntervalSince1970: (1_700_000_000 / bucket).rounded(.down) * bucket)
        let count = 30
        let samples = (0..<count).map { index in
            PowerHistorySample(timestamp: start.addingTimeInterval(TimeInterval(index * 60)),
                               batteryDeltaWatts: Double(index), chargerInputWatts: 15, systemDrawWatts: Double(index))
        }
        let now = start.addingTimeInterval(TimeInterval((count - 1) * 60))
        let older = PowerHistorySample(timestamp: now.addingTimeInterval(-12 * 60 * 60), systemDrawWatts: 100)
        let ancient = PowerHistorySample(timestamp: now.addingTimeInterval(-PowerHistoryRetention.maximumAge - 60),
                                         systemDrawWatts: 999)
        let all = samples + [older, ancient]
        let hours = PowerHistoryChartModel.points(samples: all, window: .hours, now: now)
        let days = PowerHistoryChartModel.points(samples: all, window: .days, now: now)
        let hourSystem = hours.filter { $0.channel == "System" }
        let daySystem = days.filter { $0.channel == "System" }
        XCTAssertEqual(hourSystem.count, count)
        XCTAssertFalse(hourSystem.contains { abs($0.watts - 100) < 0.001 })
        XCTAssertFalse(hourSystem.contains { abs($0.watts - 999) < 0.001 })
        XCTAssertEqual(daySystem.count, 3)
        XCTAssertEqual(daySystem[0].watts, 100, accuracy: 0.001)
        XCTAssertEqual(daySystem[1].watts, 7, accuracy: 0.001)
        XCTAssertEqual(daySystem[2].watts, 22, accuracy: 0.001)
        XCTAssertFalse(days.contains { abs($0.watts - 999) < 0.001 })
        XCTAssertFalse(hours.contains { $0.channel == "CPU" || $0.channel == "GPU" })
        XCTAssertTrue(hours.contains { $0.channel == "Battery" })
        XCTAssertTrue(hours.contains { $0.channel == "Charger" })
        let summary = PowerHistoryChartModel.accessibilitySummary(samples: all, window: .hours, now: now)
        XCTAssertTrue(summary.hasPrefix("6 hour history"))
        XCTAssertTrue(summary.contains("System"))
        XCTAssertTrue(summary.contains("Charger"))
        XCTAssertTrue(summary.contains("Battery"))
        XCTAssertFalse(summary.contains("CPU"))
        let empty = PowerHistoryChartModel.accessibilitySummary(samples: [], window: .days, now: now)
        XCTAssertEqual(empty, "7 day history. No samples yet.")
    }

    func testHistoryChartBuildsForBothWindows() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let samples = [
            PowerHistorySample(timestamp: now.addingTimeInterval(-120), batteryDeltaWatts: -2, chargerInputWatts: 20, systemDrawWatts: 18),
            PowerHistorySample(timestamp: now, batteryDeltaWatts: 4, chargerInputWatts: 30, systemDrawWatts: 22,
                               cpuEstimateWatts: 3, gpuEstimateWatts: 1)
        ]
        for window in PowerHistoryWindow.allCases {
            let host = NSHostingView(rootView: PowerHistoryChartView(samples: samples, window: window, now: now)
                .frame(width: 320, height: 220))
            let windowFrame = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 320, height: 220),
                                       styleMask: [.titled], backing: .buffered, defer: false)
            windowFrame.isReleasedWhenClosed = false
            defer { windowFrame.close() }
            windowFrame.contentView = host
            host.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(host.fittingSize.width, 0)
            XCTAssertGreaterThan(host.fittingSize.height, 0)
        }
    }

    func testPanelHistoryFitsPopulatedRangesAndHealthInBothThemes() throws {
        let now = Date()
        let clock = FakeWattClock(now: now)
        let reading = PowerReading(
            mode: .charging,
            watts: 10,
            battery: .init(batteryState: .charging, batteryHealth: BatteryHealth(cycleCount: 120, designCapacity: 6000, fullChargeCapacity: 5800)),
            observation: .init(timestamp: now, capabilities: .init(battery: .available), source: .system)
        )
        let store = PowerReadingStore(currentReading: reading, clock: clock)
        let url = try temporaryDirectory().appendingPathComponent("health.json")
        let history = BatteryHealthHistory(fileURL: url, now: now)
        store.attachBatteryHealthHistory(history)
        history.record(reading: reading, now: now)
        let health = try XCTUnwrap(BatteryHealthView(powerStore: store, inPanel: true))
        XCTAssertEqual(health.current, reading.batteryHealth)
        XCTAssertEqual(health.samples, history.samples)
        let samples = (0..<24).map { index in
            PowerHistorySample(timestamp: now.addingTimeInterval(Double(index - 24) * 900),
                               batteryDeltaWatts: Double(index - 12), chargerInputWatts: 24, systemDrawWatts: 16,
                               cpuEstimateWatts: 4, gpuEstimateWatts: 1)
        }
        let export = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("site-screenshots/battery-history", isDirectory: true)
        try FileManager.default.createDirectory(at: export, withIntermediateDirectories: true)
        for theme in WattTheme.allCases {
            for (appearance, scheme, mode) in [
                ("light", ColorScheme.light, PlatinumMode.blueLight),
                ("dark", ColorScheme.dark, PlatinumMode.blueDark)
            ] {
                let tokens = theme == .platinum ? PlatinumTokens.resolve(mode: mode, increaseContrast: false) : nil
                func fitted(_ range: PowerHistoryWindow, showHealth: Bool = false,
                            hasHealth: Bool = true) throws -> CGSize {
                    let section = BatteryHistoryPanelSection(samples: samples, failure: nil,
                                                             health: hasHealth ? health : nil,
                                                             window: .constant(range),
                                                             showingHealth: .constant(showHealth))
                    let panel = StatusPanelView(reading: .sampleCharging, includesComponents: false,
                                                batteryHistory: section, onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore)
                        .environment(\.wattTheme, theme)
                        .environment(\.platinumTokens, tokens)
                        .environment(\.colorScheme, scheme)
                    let host = NSHostingController(rootView: panel)
                    let size = try XCTUnwrap(StatusPanelMetrics.fittedContentSize(of: host))
                    XCTAssertEqual(size.width, WattSpacing.panelWidth, accuracy: 1)

                    if hasHealth {
                        let imageHost = NSHostingView(rootView: panel.background(Color(nsColor: .windowBackgroundColor)))
                        imageHost.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                        imageHost.frame = NSRect(origin: .zero, size: size)
                        imageHost.layoutSubtreeIfNeeded()
                        let bitmap = try XCTUnwrap(imageHost.bitmapImageRepForCachingDisplay(in: imageHost.bounds))
                        imageHost.cacheDisplay(in: imageHost.bounds, to: bitmap)
                        let png = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                        let page = if showHealth {
                            "health"
                        } else if range == .hours {
                            "hours"
                        } else {
                            "days"
                        }
                        try png.write(to: export.appendingPathComponent("\(theme)-\(appearance)-\(page).png"))
                    }
                    return size
                }
                let power = try fitted(.hours)
                XCTAssertEqual(try fitted(.days).height, power.height, accuracy: 1)
                XCTAssertGreaterThan(try fitted(.hours, showHealth: true).height, power.height)
                // Saved selection must still render Charge History if health data disappears.
                XCTAssertEqual(try fitted(.hours, showHealth: true, hasHealth: false),
                               try fitted(.hours, hasHealth: false))
            }
        }
    }

    private func recorder(clock: FakeWattClock, storage: MemoryHistoryStorage = MemoryHistoryStorage()) async -> PowerHistoryRecorder {
        let recorder = PowerHistoryRecorder(storage: storage, clock: clock)
        await recorder.waitUntilLoaded()
        return recorder
    }

    private func assertClose(_ value: Double?, _ expected: Double, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(value ?? .infinity, expected, accuracy: 0.001, file: file, line: line)
    }

    private func reading(at date: Date, battery: Double, charger: Double?, system: Double) -> PowerReading {
        PowerReading(
            mode: battery < 0 ? .onBattery : .charging,
            watts: battery,
            battery: .init(batteryPercentage: 50, batteryState: battery < 0 ? .discharging : .charging),
            telemetry: .init(chargerWatts: charger, systemWatts: system),
            observation: .init(timestamp: date, capabilities: .init(battery: .available, charger: charger == nil ? .disconnected : .available,
                                         systemDraw: .available), freshness: .fresh, source: .fixture)
        )
    }

    private func estimatePair(at date: Date) -> ComponentEstimatePair {
        ComponentEstimatePair(acquisitionID: UUID(), startedAt: date, duration: 1,
                              cpuWatts: 4.5, gpuWatts: 1.25, provenance: "History test")
    }

    private func temporaryDirectory() throws -> URL {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("watt-history-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    private func source(_ relative: String) throws -> String {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        return try String(contentsOf: root.appendingPathComponent(relative), encoding: .utf8)
    }

    private func wait(timeout: TimeInterval = 2, until condition: @escaping @MainActor () -> Bool) async -> Bool {
        let start = Date()
        while !condition() {
            if Date().timeIntervalSince(start) > timeout { return false }
            await Task.yield()
        }
        return true
    }
}

@MainActor
private final class HistoryClockTelemetry: TelemetryService {
    let clock: FakeWattClock
    init(clock: FakeWattClock) { self.clock = clock }
    func sample() async -> ServiceOutcome<PowerReading> {
        PowerReading(
            mode: .charging,
            watts: 10,
            battery: .init(batteryPercentage: 50, batteryState: .charging),
            telemetry: .init(chargerWatts: 30, systemWatts: 20),
            observation: .init(timestamp: clock.now, capabilities: .init(battery: .available, charger: .available, systemDraw: .available), freshness: .fresh, source: .fixture)
        )
            .historyOutcome
    }
}

private extension PowerReading {
    var historyOutcome: ServiceOutcome<PowerReading> { .success(self) }
}

@MainActor
private final class HistoryComponentTelemetry: ComponentTelemetryService {
    let pair: ComponentEstimatePair
    init(pair: ComponentEstimatePair) { self.pair = pair }
    func sampleComponents() async -> ServiceOutcome<ComponentEstimatePair> { .success(pair) }
}

private final class MemoryHistoryStorage: PowerHistoryFileStoring, @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [PowerHistorySample]?
    private var started = 0
    private var completed = 0
    var failSaves = false
    var blockSaves = false
    private var waiters: [CheckedContinuation<Void, Never>] = []

    var startedSaves: Int { lock.lock(); defer { lock.unlock() }; return started }
    var completedSaves: Int { lock.lock(); defer { lock.unlock() }; return completed }

    func load() async -> PowerHistoryLoad {
        if let value = storedSamples() { return .samples(value) }
        return .missing
    }

    func save(_ samples: [PowerHistorySample]) async -> ServiceFailure? {
        if beginSave() {
            await withCheckedContinuation { continuation in
                park(continuation)
            }
        }
        return write(samples)
    }

    private func storedSamples() -> [PowerHistorySample]? {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    private func beginSave() -> Bool {
        lock.lock()
        started += 1
        let blocked = blockSaves
        lock.unlock()
        return blocked
    }

    private func park(_ continuation: CheckedContinuation<Void, Never>) {
        lock.lock()
        if blockSaves {
            waiters.append(continuation)
            lock.unlock()
        } else {
            lock.unlock()
            continuation.resume()
        }
    }

    func saveSynchronously(_ samples: [PowerHistorySample]) -> ServiceFailure? { write(samples) }

    func releaseSaves() {
        lock.lock()
        blockSaves = false
        let pending = waiters
        waiters.removeAll()
        lock.unlock()
        pending.forEach { $0.resume() }
    }

    private func write(_ samples: [PowerHistorySample]) -> ServiceFailure? {
        lock.lock()
        defer { lock.unlock() }
        completed += 1
        if failSaves { return .persistence }
        stored = samples
        return nil
    }
}

@MainActor
private final class HistoryScriptedScheduler: RefreshScheduling {
    struct Pause: Equatable {
        var delay: TimeInterval
        var tolerance: TimeInterval
    }

    private let state = HistoryPauseState()
    var pauses: [Pause] { state.pauses }

    func pause(for delay: TimeInterval, tolerance: TimeInterval) async throws {
        if Task.isCancelled { throw CancellationError() }
        let id = UUID()
        let state = self.state
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                state.begin(id: id, delay: delay, tolerance: tolerance, continuation: continuation)
                if Task.isCancelled { state.finish(id, CancellationError()) }
            }
        } onCancel: {
            state.finish(id, CancellationError())
        }
    }

    func resumeNext() { state.resumeNext() }
}

private final class HistoryPauseState: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [HistoryScriptedScheduler.Pause] = []
    private var waiters: [UUID: CheckedContinuation<Void, Error>] = [:]
    private var order: [UUID] = []

    var pauses: [HistoryScriptedScheduler.Pause] {
        lock.lock()
        defer { lock.unlock() }
        return stored
    }

    func begin(id: UUID, delay: TimeInterval, tolerance: TimeInterval,
               continuation: CheckedContinuation<Void, Error>) {
        lock.lock()
        stored.append(.init(delay: delay, tolerance: tolerance))
        waiters[id] = continuation
        order.append(id)
        lock.unlock()
    }

    func finish(_ id: UUID, _ error: Error?) {
        lock.lock()
        let continuation = waiters.removeValue(forKey: id)
        order.removeAll { $0 == id }
        lock.unlock()
        guard let continuation else { return }
        if let error { continuation.resume(throwing: error) }
        else { continuation.resume() }
    }

    func resumeNext() {
        lock.lock()
        let id = order.first { waiters[$0] != nil }
        lock.unlock()
        if let id { finish(id, nil) }
    }
}


@MainActor
final class BatteryHealthHistoryTests: XCTestCase {
    func testCurrentHealthExpiresAndIsHiddenAfterRefreshFailure() async {
        let clock = FakeWattClock()
        let health = BatteryHealth(cycleCount: 12, designCapacity: 6000, fullChargeCapacity: 5900)
        let reading = PowerReading(
            mode: .charging,
            watts: 10,
            battery: .init(batteryState: .charging, batteryHealth: health),
            observation: .init(timestamp: clock.now, capabilities: .init(battery: .available), source: .system)
        )
        let telemetry = FakeTelemetryService(outcome: .failure(.disconnected))
        let store = PowerReadingStore(currentReading: reading, clock: clock, telemetry: telemetry)
        XCTAssertEqual(store.currentBatteryHealth, health)
        await store.refresh()
        XCTAssertEqual(store.currentReading.batteryHealth, health)
        XCTAssertNil(store.currentBatteryHealth)

        let agingStore = PowerReadingStore(currentReading: reading, clock: clock)
        XCTAssertEqual(agingStore.currentBatteryHealth, health)
        clock.advance(by: PowerReadingStore.statusMaximumAge + 1)
        XCTAssertNil(agingStore.currentBatteryHealth)
    }

    func testFailedDailySaveRetriesWithoutAnotherDailyPoint() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try Data().write(to: directory)
        let url = directory.appendingPathComponent("health.json")
        let now = Date(timeIntervalSince1970: 40_000 * 86_400 + 3600)
        let health = BatteryHealth(cycleCount: 12, designCapacity: 6000, fullChargeCapacity: 5900)
        let reading = PowerReading(
            mode: .charging,
            watts: nil,
            battery: .init(batteryState: .charging, batteryHealth: health),
            observation: .init(timestamp: now, source: .system)
        )
        let history = BatteryHealthHistory(fileURL: url, now: now)
        history.record(reading: reading, now: now)
        XCTAssertTrue(history.failed)
        XCTAssertEqual(history.samples.count, 1)
        try FileManager.default.removeItem(at: directory)
        history.record(reading: reading, now: now.addingTimeInterval(299))
        XCTAssertTrue(history.failed)
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        history.record(reading: reading, now: now.addingTimeInterval(300))
        XCTAssertFalse(history.failed)
        XCTAssertEqual(BatteryHealthHistory(fileURL: url, now: now.addingTimeInterval(300)).samples, history.samples)
    }

    func testDailyRetentionAndRestart() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("health.json")
        let now = Date(timeIntervalSince1970: 40_000 * 86_400 + 3600)
        let health = BatteryHealth(cycleCount: 10, designCapacity: 6000, fullChargeCapacity: 5800)
        let history = BatteryHealthHistory(fileURL: url, now: now)
        func reading(at time: Date, state: BatteryState = .charging, health: BatteryHealth? = health) -> PowerReading {
            PowerReading(
                mode: .charging,
                watts: nil,
                battery: .init(batteryState: state, batteryHealth: health),
                observation: .init(timestamp: time, source: .system)
            )
        }
        history.record(reading: reading(at: now.addingTimeInterval(-366 * 86_400)), now: now)
        history.record(reading: reading(at: now.addingTimeInterval(-30 * 86_400)), now: now)
        history.record(reading: reading(at: now.addingTimeInterval(-7 * 86_400)), now: now)
        history.record(reading: reading(at: now), now: now)
        history.record(reading: reading(at: now.addingTimeInterval(30)), now: now.addingTimeInterval(30))
        XCTAssertEqual(history.samples.count, 3)
        XCTAssertEqual(history.samples.map(\.values), [health, health, health])
        XCTAssertFalse(history.failed)
        let restarted = BatteryHealthHistory(fileURL: url, now: now)
        XCTAssertEqual(restarted.samples, history.samples)
        restarted.record(reading: reading(at: now.addingTimeInterval(86_400), state: .noBattery), now: now.addingTimeInterval(86_400))
        XCTAssertEqual(restarted.samples, history.samples)
        restarted.record(reading: reading(at: now.addingTimeInterval(86_400), health: nil), now: now.addingTimeInterval(86_400))
        XCTAssertEqual(restarted.samples, history.samples)
        let later = BatteryHealthHistory(fileURL: url, now: now.addingTimeInterval(350 * 86_400))
        XCTAssertEqual(later.samples.count, 2)
    }

    func testRetainedChronologicalAndBounded() {
        let now = Date(timeIntervalSince1970: 40_000 * 86_400)
        let values = BatteryHealth(cycleCount: 1, designCapacity: nil, fullChargeCapacity: nil)
        let points = (0..<400).map { BatteryHealthPoint(timestamp: now.addingTimeInterval(-Double($0) * 86_400), values: values) }
        let retained = BatteryHealthHistory.retained(points, now: now)
        XCTAssertEqual(retained.count, 365)
        XCTAssertEqual(retained.last?.timestamp, now)
        XCTAssertEqual(retained, retained.sorted { $0.timestamp < $1.timestamp })
    }
}
