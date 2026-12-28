import XCTest
#if SWIFT_PACKAGE
import WattHelperShared
#endif
@testable import Watt

@MainActor
final class ComponentTelemetryTests: XCTestCase {
    private final class Source: ComponentTelemetryService {
        var outcome: ServiceOutcome<ComponentEstimatePair> = .failure(.unknownStatus)
        func sampleComponents() async -> ServiceOutcome<ComponentEstimatePair> { outcome }
    }
    private final class SuspendedSource: ComponentTelemetryService {
        var pending: CheckedContinuation<ServiceOutcome<ComponentEstimatePair>, Never>?
        func sampleComponents() async -> ServiceOutcome<ComponentEstimatePair> {
            await withCheckedContinuation { pending = $0 }
        }
    }
    private final class FailingSystem: TelemetryService {
        func sample() async -> ServiceOutcome<PowerReading> { .failure(.disconnected) }
    }
    private final class Transport: ComponentHelperTransport {
        var events: [String] = []
        var connectionFailure: ServiceFailure?
        var capture: HelperCapture?
        func connect() async throws -> HelperPeer {
            events.append("connect")
            if let connectionFailure { throw connectionFailure }
            return HelperPeer(identifier: "test", team: "test", protocolVersion: 1)
        }
        func request(_ request: HelperRequest) async throws -> HelperReply {
            events.append(request.command.rawValue)
            let capture = request.command == .sample ? capture : nil
            let status: HelperReplyStatus = capture == nil && request.command == .sample ? .busy : .sourceUnvalidated
            return HelperReply(request: request, build: "test", daemonInstance: UUID(), status: status, capture: capture)
        }
    }
    private func pair(_ clock: FakeWattClock, cpu: Double = 2, gpu: Double = 1) -> ComponentEstimatePair {
        .init(acquisitionID: UUID(), startedAt: clock.now.addingTimeInterval(-1), duration: 1,
              cpuWatts: cpu, gpuWatts: gpu, provenance: "Test source with established units")
    }
    func testComponentFailurePreservesSystemAndNoIDs() async {
        let clock = FakeWattClock()
        let source = Source()
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: clock, componentTelemetry: source)
        await store.refreshComponents()
        XCTAssertEqual(store.statusReading.value(for: .delta), 42.1)
        XCTAssertTrue(store.statusReading.components.isEmpty)
        XCTAssertTrue(store.availableComponentIDs.isEmpty)
    }
    func testFreshPairSurvivesMissingSystemAndExpires() async {
        let clock = FakeWattClock()
        let source = Source()
        source.outcome = .success(pair(clock))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, componentTelemetry: source)
        await store.refreshComponents()
        XCTAssertEqual(store.statusReading.mode, .perComponent)
        XCTAssertEqual(store.availableComponentIDs, ["cpu", "gpu"])
        XCTAssertNil(store.statusReading.value(for: .delta))
        XCTAssertEqual(store.statusReading.components.map(\.name), ["CPU estimate", "GPU estimate"])
        clock.advance(by: 4.1)
        XCTAssertTrue(store.availableComponentIDs.isEmpty)
        XCTAssertTrue(store.statusReading.components.isEmpty)
    }
    func testInvalidSiblingSuppressesWholePair() async {
        let clock = FakeWattClock()
        let source = Source()
        source.outcome = .success(pair(clock, gpu: .nan))
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: clock, componentTelemetry: source)
        await store.refreshComponents()
        XCTAssertEqual(store.componentFailure, .invalidData)
        XCTAssertTrue(store.availableComponentIDs.isEmpty)
        XCTAssertTrue(store.statusReading.components.isEmpty)
        XCTAssertEqual(store.statusReading.value(for: .delta), 42.1)
    }
    func testReplayAndWakeDoNotResurrectPair() async {
        let clock = FakeWattClock()
        let source = Source()
        source.outcome = .success(pair(clock))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, componentTelemetry: source)
        await store.refreshComponents()
        store.handleWake()
        XCTAssertTrue(store.availableComponentIDs.isEmpty)
        clock.advance(by: 3)
        await store.refreshComponents()
        XCTAssertEqual(store.componentFailure, .invalidData)
        XCTAssertTrue(store.statusReading.components.isEmpty)
    }
    func testNewCompletePairRecoversFromUnavailable() async {
        let clock = FakeWattClock()
        let source = Source()
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, componentTelemetry: source)
        await store.refreshComponents()
        clock.advance(by: 3)
        source.outcome = .success(pair(clock, cpu: 0, gpu: 0))
        await store.refreshComponents()
        XCTAssertEqual(store.statusReading.components.map(\.watts), [0, 0])
        XCTAssertNil(store.componentFailure)
    }
    func testMergedComponentsDoNotRefreshSystemTimestamp() async {
        let clock = FakeWattClock()
        let source = Source()
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: clock, componentTelemetry: source)
        clock.advance(by: 4)
        source.outcome = .success(pair(clock))
        await store.refreshComponents()
        XCTAssertEqual(store.statusReading.timestamp, PowerReading.sampleCharging.timestamp)
        clock.advance(by: 2)
        XCTAssertNil(store.statusReading.value(for: .delta))
        XCTAssertEqual(store.availableComponentIDs, ["cpu", "gpu"])
    }
    func testDefaultSelectionAnnouncesBothAsEstimates() async {
        let clock = FakeWattClock()
        let source = Source()
        source.outcome = .success(pair(clock))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, componentTelemetry: source)
        await store.refreshComponents()
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.displayMode = .components
        preferences.componentReadings = true
        let label = MenuBarStatusLabel(reading: store.statusReading, preferences: preferences)
        XCTAssertTrue(label.text?.contains("CPU estimate 2.0") == true)
        XCTAssertTrue(label.accessibilityReading.contains("GPU estimate 1.0 watts"))
    }

    func testWakeRejectsLateInflightReply() async {
        let clock = FakeWattClock()
        let source = SuspendedSource()
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, componentTelemetry: source)
        let request = Task { await store.refreshComponents() }
        while source.pending == nil { await Task.yield() }
        store.handleWake()
        source.pending?.resume(returning: .success(pair(clock)))
        await request.value
        XCTAssertNil(store.freshComponentEstimate)
        XCTAssertTrue(store.availableComponentIDs.isEmpty)
    }
    func testWallClockRollbackCannotExtendFreshness() async {
        let clock = FakeWattClock()
        let source = Source()
        source.outcome = .success(pair(clock))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, componentTelemetry: source)
        await store.refreshComponents()
        let wall = clock.now
        clock.advance(by: 6)
        clock.now = wall
        XCTAssertNil(store.freshComponentEstimate)
        XCTAssertTrue(store.statusReading.components.isEmpty)
    }

    func testProductionTelemetryDecodesAuthenticatedMilliwattSample() async throws {
        let transport = Transport()
        transport.capture = PowerMetricsFixture.capture(stdout: PowerMetricsFixture.oneSecondRails())
        let outcome = await ProductionHelperTelemetry(transport: transport).sampleComponents()
        XCTAssertEqual(transport.events, ["connect", "sample"])
        guard case .success(let pair) = outcome else { return XCTFail("Expected a decoded pair, got \(outcome)") }
        XCTAssertEqual(pair.cpuWatts, 2.34, accuracy: 0.000_000_1)
        XCTAssertEqual(pair.gpuWatts, 0.86, accuracy: 0.000_000_1)
        XCTAssertEqual(pair.provenance, PowerMetricsComponentDecoder.provenance)
        XCTAssertEqual(pair.acquisitionID, transport.capture?.acquisitionID)
        try pair.validate()
    }
    func testProductionTelemetryKeepsABusySamplePendingWithoutAWattReading() async {
        let transport = Transport()
        let outcome = await ProductionHelperTelemetry(transport: transport).sampleComponents()
        XCTAssertEqual(transport.events, ["connect", "sample"])
        guard case .failure(.busy) = outcome else { return XCTFail("A busy sample must stay pending without fabricating watts") }
    }
    func testProductionTelemetryRejectsGarbageAfterAuthentication() async {
        let transport = Transport()
        transport.capture = PowerMetricsFixture.capture(stdout: Data("not a plist".utf8))
        let outcome = await ProductionHelperTelemetry(transport: transport).sampleComponents()
        XCTAssertEqual(transport.events, ["connect", "sample"])
        guard case .failure(.invalidData) = outcome else { return XCTFail("Garbage must fail closed") }
    }
    func testProductionTelemetryDoesNotSampleAfterAuthenticationFailure() async {
        let transport = Transport()
        transport.connectionFailure = .untrustedIdentity
        let outcome = await ProductionHelperTelemetry(transport: transport).sampleComponents()
        XCTAssertEqual(transport.events, ["connect"])
        guard case .failure = outcome else { return XCTFail("Connection failure must fail closed") }
    }

    func testSystemFailureStillPresentsFreshPairWithoutCachedBatteryValues() async {
        let clock = FakeWattClock()
        let source = Source()
        source.outcome = .success(pair(clock))
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: clock,
            telemetry: FailingSystem(), componentTelemetry: source)
        await store.refreshComponents()
        await store.refresh()
        XCTAssertEqual(store.failure, .disconnected)
        let presentation = store.statusReading
        XCTAssertEqual(presentation.mode, .perComponent)
        XCTAssertNil(presentation.value(for: .delta))
        XCTAssertNil(presentation.value(for: .charger))
        XCTAssertNil(presentation.value(for: .draw))
        XCTAssertNil(presentation.batteryPercentage)
        let panel = StatusPanelModel(reading: presentation)
        XCTAssertTrue(panel.showsComponents)
        XCTAssertEqual(panel.components.map(\.id), ["cpu", "gpu"])
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.displayMode = .components
        preferences.componentReadings = true
        XCTAssertTrue(MenuBarStatusLabel(reading: presentation, preferences: preferences)
            .accessibilityReading.contains("GPU estimate"))
    }

}


@MainActor
final class AppEnergyImpactTests: XCTestCase {
    private let start = Date(timeIntervalSince1970: 10_000)

    private func reply(coalitions: [[String: Any]], tasks: [[String: Any]]? = nil,
                       status: HelperCaptureStatus = .completed,
                       stderr: String = "", isDelta: Any? = true,
                       format: PropertyListSerialization.PropertyListFormat = .xml,
                       transform: (Data) -> Data = { $0 + Data([0]) }) throws -> HelperReply {
        var root: [String: Any] = ["elapsed_ns": 5_000_000_000, "coalitions": coalitions]
        if let isDelta { root["is_delta"] = isDelta }
        if let tasks { root["tasks"] = tasks }
        let bytes = try PropertyListSerialization.data(fromPropertyList: root, format: format, options: 0)
        let capture = HelperCapture(
            startedAt: start,
            duration: 5.2,
            stdout: transform(bytes),
            stderr: Data(stderr.utf8),
            termination: .init(exitStatus: 0, status: status, terminationConfirmed: true)
        )
        return .init(request: .init(command: .appEnergySample, generation: UUID()), build: "1006000",
                     daemonInstance: UUID(), status: .sourceUnvalidated, capture: capture)
    }

    private func running(_ id: String, pid: pid_t) -> AppEnergyDecoder.Application {
        .init(bundleID: id, name: id, pid: pid, launchedAt: start.addingTimeInterval(-60))
    }

    func testRanksMatchingStableCoalitionsAndOmitsUnattributedProcesses() throws {
        let apps = [running("com.test.low", pid: 11), running("com.test.high", pid: 22)]
        let sample = try reply(coalitions: [
            ["name": "com.test.low", "energy_impact": 2, "tasks": [["pid": 11]]],
            ["name": "com.test.high", "energy_impact": 10, "tasks": [["pid": 22], ["pid": 44]]],
            ["name": "kernel_task", "energy_impact": 8, "tasks": [["pid": 0]]]
        ])
        guard case .ranked(let rows, coverage: .appCoalitions) = AppEnergyDecoder.decode(sample, before: apps, after: apps) else {
            return XCTFail("Expected PID-attributed coalition ranking")
        }
        XCTAssertEqual(rows.map(\.id), ["com.test.high", "com.test.low"])
        XCTAssertEqual(rows.map(\.score), [10, 2])
        let changed = [apps[0], running("com.test.high", pid: 23)]
        guard case .ranked(let stable, coverage: .appCoalitions) = AppEnergyDecoder.decode(sample, before: apps, after: changed) else {
            return XCTFail("Expected stable app only")
        }
        XCTAssertEqual(stable.map(\.id), ["com.test.low"])
    }

    func testObservedSchemaUsesPerSecondMetricAndOnlyIgnoresUnrelatedPathDiagnostics() throws {
        // Structure confirmed by disposable root powermetrics on macOS 27.0.1
        // in GH Actions 50247701163, 50248039480, 50248279568. Synthetic IDs
        // and scores avoid persisting the actual process list.
        let apps = [running("com.test.busy", pid: 11), running("com.test.idle", pid: 22)]
        let coalitions: [[String: Any]] = [
            ["name": "com.test.busy", "energy_impact": 500, "energy_impact_per_s": 100,
             "tasks": [["pid": 11, "responsible_pid": 11], ["pid": 44, "responsible_pid": 11]]],
            ["name": "com.test.idle", "energy_impact": 0.5, "energy_impact_per_s": 0.1,
             "tasks": [["pid": 22, "responsible_pid": 22]]]
        ]
        let unrelated = try reply(coalitions: coalitions, stderr: "proc_pidpath 1001 failed(0)\nproc_pidpath 1002 failed(0)\n")
        XCTAssertEqual(AppEnergyDecoder.decode(unrelated, before: apps, after: apps),
                       .ranked([.init(id: "com.test.busy", name: "com.test.busy", score: 100),
                                .init(id: "com.test.idle", name: "com.test.idle", score: 0.1)], coverage: .appCoalitions))
        let warnedMain = try reply(coalitions: coalitions, stderr: "proc_pidpath 11 failed(0)\n")
        let warnedMember = try reply(coalitions: coalitions, stderr: "proc_pidpath 44 failed(0)\n")
        for sample in [warnedMain, warnedMember] {
            XCTAssertEqual(AppEnergyDecoder.decode(sample, before: apps, after: apps),
                           .ranked([.init(id: "com.test.idle", name: "com.test.idle", score: 0.1)], coverage: .appCoalitions))
        }
        for sample in [try reply(coalitions: coalitions, stderr: "unrelated sampler failure\n"),
                       try reply(coalitions: coalitions, stderr: "proc_pidpath 11 failed(3)\n"),
                       try reply(coalitions: coalitions, isDelta: false),
                       try reply(coalitions: coalitions, isDelta: nil),
                       try reply(coalitions: coalitions, isDelta: 1)] {
            XCTAssertEqual(AppEnergyDecoder.decode(sample, before: apps, after: apps), .unavailable)
        }
    }

    func testNameOnlyOrWrongPIDCannotAttributeCoalition() throws {
        let apps = [running("com.test.app", pid: 11)]
        for sample in [
            try reply(coalitions: [["name": "com.test.app", "energy_impact": 2]]),
            try reply(coalitions: [["name": "com.test.app", "energy_impact": 2, "tasks": [["pid": 99]]]]),
            try reply(coalitions: [["name": "com.test.app", "energy_impact": 2, "tasks": [["pid": 11]]],
                                   ["name": "other", "energy_impact": 4, "tasks": [["pid": 11]]]])
        ] {
            XCTAssertEqual(AppEnergyDecoder.decode(sample, before: apps, after: apps), .unavailable)
        }
    }

    func testDirectPIDFallbackLabelsMainProcessCoverageAndDoesNotUseCoalitionScore() throws {
        let apps = [running("com.test.app", pid: 11)]
        let sample = try reply(coalitions: [["name": "com.test.app", "energy_impact": 90]],
                               tasks: [["pid": 11, "energy_impact_per_s": 3], ["pid": 44, "energy_impact_per_s": 50]],
                               format: .binary)
        XCTAssertEqual(AppEnergyDecoder.decode(sample, before: apps, after: apps),
                       .ranked([.init(id: "com.test.app", name: "com.test.app", score: 3)], coverage: .mainProcesses))
    }

    func testPartialInvalidOrZeroCaptureDoesNotShowAppDrain() throws {
        let apps = [running("com.test.app", pid: 11)]
        let valid: [[String: Any]] = [["name": "com.test.app", "energy_impact": 2, "tasks": [["pid": 11]]]]
        for sample in [
            try reply(coalitions: []),
            try reply(coalitions: [["name": "com.test.app", "tasks": [["pid": 11]]]]),
            try reply(coalitions: [["name": "com.test.app", "energy_impact": true, "tasks": [["pid": 11]]]]),
            try reply(coalitions: [["name": "com.test.app", "energy_impact": 0, "tasks": [["pid": 11]]]]),
            try reply(coalitions: valid, status: .timedOut),
            try reply(coalitions: valid, status: .outputLimit),
            try reply(coalitions: valid, transform: { Data($0.dropLast(10)) }),
            try reply(coalitions: valid, transform: { $0 + Data([0]) + $0 + Data([0]) }),
            try reply(coalitions: valid, format: .binary, transform: { $0 + $0 }),
            try reply(coalitions: valid, format: .binary, transform: { Data($0.dropLast(10)) })
        ] {
            XCTAssertEqual(AppEnergyDecoder.decode(sample, before: apps, after: apps), .unavailable)
        }
    }

    func testUnavailableHelperDoesNotShowSyntheticZero() async {
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: FakeWattClock())
        let result = await store.sampleAppEnergy()
        XCTAssertEqual(result, .helperUnavailable)
    }

    func testPreferenceDefaultsOffAndPersistsExplicitOptIn() {
        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        XCTAssertFalse(preferences.appEnergyImpactEnabled)
        preferences.appEnergyImpactEnabled = true
        XCTAssertTrue(PreferencesStore(storage: storage).appEnergyImpactEnabled)
    }

    private final class SuspendedEnergySource: AppEnergyTelemetryService {
        var energyCalls = 0
        var componentCalls = 0
        var pending: CheckedContinuation<AppEnergyImpact, Never>?
        var componentOutcome: ServiceOutcome<ComponentEstimatePair> = .failure(.unknownStatus)
        func sampleComponents() async -> ServiceOutcome<ComponentEstimatePair> {
            componentCalls += 1
            return componentOutcome
        }
        func sampleAppEnergy() async -> AppEnergyImpact {
            energyCalls += 1
            return await withCheckedContinuation { pending = $0 }
        }
    }

    func testEnergyReservationPreventsHeldComponentPairFromAppearingFresh() async {
        let clock = FakeWattClock()
        let source = SuspendedEnergySource()
        let pair = ComponentEstimatePair(acquisitionID: UUID(), startedAt: clock.now.addingTimeInterval(-1), duration: 1,
                                         cpuWatts: 2, gpuWatts: 1, provenance: "Test source with established units")
        source.componentOutcome = .success(pair)
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: clock, componentTelemetry: source)
        await store.refreshComponents()
        XCTAssertEqual(store.freshComponentEstimate, pair)
        store.retainComponentRowsWhileHelperAnswers(true)
        clock.advance(by: PowerReadingStore.componentsStatusMaximumAge + 1)
        XCTAssertEqual(store.freshComponentEstimate, pair)
        let request = Task { await store.sampleAppEnergy() }
        while source.pending == nil { await Task.yield() }
        XCTAssertNil(store.freshComponentEstimate)
        XCTAssertEqual(store.previousComponentEstimateForAppEnergy, pair)
        let panel = StatusPanelModel(reading: PowerReading.sampleCharging.presenting(nil), helperResponding: true,
                                     previousComponentEstimate: store.previousComponentEstimateForAppEnergy)
        XCTAssertEqual(panel.displayedComponents, pair.components)
        XCTAssertNotNil(panel.previousComponentsLabel)
        XCTAssertNil(panel.componentsPowerLabel)
        XCTAssertEqual(panel.accessibilityRows.filter { $0.subtitle == panel.previousComponentsLabel }.map(\.label), pair.components.map(\.name))
        let unavailablePanel = StatusPanelModel(reading: PowerReading.sampleCharging.presenting(nil),
                                     helperSwitchedOff: true, previousComponentEstimate: pair)
        XCTAssertTrue(unavailablePanel.displayedComponents.isEmpty)
        clock.advance(by: PowerReadingStore.previousComponentSampleMaximumAge)
        XCTAssertNil(store.previousComponentEstimateForAppEnergy)
        request.cancel()
        source.pending?.resume(returning: .busy)
        _ = await request.value
        XCTAssertNil(store.freshComponentEstimate)
        let refreshed = ComponentEstimatePair(acquisitionID: UUID(), startedAt: clock.now.addingTimeInterval(-1), duration: 1,
                                              cpuWatts: 3, gpuWatts: 2, provenance: "Test source with established units")
        source.componentOutcome = .success(refreshed)
        await store.refreshComponents()
        XCTAssertEqual(store.freshComponentEstimate, refreshed)
        XCTAssertNil(store.previousComponentEstimateForAppEnergy)
    }

    func testFailedComponentSampleAfterEnergyIsUnavailableUntilRecovery() async {
        let clock = FakeWattClock()
        let source = SuspendedEnergySource()
        let original = ComponentEstimatePair(acquisitionID: UUID(), startedAt: clock.now.addingTimeInterval(-1), duration: 1,
                                             cpuWatts: 2, gpuWatts: 1, provenance: "Test source with established units")
        source.componentOutcome = .success(original)
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: clock, componentTelemetry: source)
        await store.refreshComponents()
        clock.advance(by: PowerReadingStore.componentsStatusMaximumAge)
        let request = Task { await store.sampleAppEnergy() }
        while source.pending == nil { await Task.yield() }
        XCTAssertEqual(store.previousComponentEstimateForAppEnergy, original)
        request.cancel()
        source.pending?.resume(returning: .busy)
        _ = await request.value

        func panel() -> StatusPanelModel {
            StatusPanelModel(reading: PowerReading.sampleCharging.presenting(store.freshComponentEstimate),
                             helperResponding: true, previousComponentEstimate: store.previousComponentEstimateForAppEnergy,
                             componentSampleFailure: store.componentFailure)
        }
        source.componentOutcome = .failure(.invalidData)
        await store.refreshComponents()
        XCTAssertEqual(store.componentFailure, .invalidData)
        XCTAssertNil(store.previousComponentEstimateForAppEnergy)
        XCTAssertTrue(panel().displayedComponents.isEmpty)
        XCTAssertNil(panel().componentsPowerLabel)
        XCTAssertTrue(panel().accessibilityRows.contains {
            $0.label == "Components" && $0.value == "—" && $0.subtitle == "Unavailable"
        })
        // Both native and Platinum panels consume this same model.
        clock.advance(by: PowerReadingStore.retryInterval)
        source.componentOutcome = .failure(.busy)
        await store.refreshComponents()
        XCTAssertEqual(panel().componentsPowerLabel, "Measuring…")

        clock.advance(by: PowerReadingStore.retryInterval)
        let refreshed = ComponentEstimatePair(acquisitionID: UUID(), startedAt: clock.now.addingTimeInterval(-1), duration: 1,
                                              cpuWatts: 3, gpuWatts: 2, provenance: "Test source with established units")
        source.componentOutcome = .success(refreshed)
        await store.refreshComponents()
        XCTAssertNil(store.componentFailure)
        XCTAssertEqual(panel().displayedComponents, refreshed.components)
        XCTAssertNil(panel().previousComponentsLabel)
    }

    func testCancelledSamplingDropsResultAndReleasesComponentAdmission() async {
        let source = SuspendedEnergySource()
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: FakeWattClock(), componentTelemetry: source)
        let request = Task { await store.sampleAppEnergy() }
        while source.pending == nil { await Task.yield() }
        await store.refreshComponents()
        XCTAssertEqual(source.componentCalls, 0)
        request.cancel()
        source.pending?.resume(returning: .busy)
        let result = await request.value
        XCTAssertEqual(result, .unavailable)
        XCTAssertEqual(source.energyCalls, 1)
        await store.refreshComponents()
        XCTAssertEqual(source.componentCalls, 1)
    }

    func testRemovedHelperLateResultCannotReplaceNewHelperSampling() async {
        let clock = FakeWattClock()
        let old = SuspendedEnergySource()
        let replacement = SuspendedEnergySource()
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: clock, componentTelemetry: old)
        store.setComponentSamplingPolicy { false }
        let oldRequest = Task { await store.sampleAppEnergy() }
        while old.pending == nil { await Task.yield() }
        store.detachComponentTelemetry()
        let absent = await store.sampleAppEnergy()
        XCTAssertEqual(absent, .helperUnavailable)
        store.attachComponentTelemetry(replacement)
        let request = Task { await store.sampleAppEnergy() }
        while replacement.pending == nil { await Task.yield() }
        old.pending?.resume(returning: .ranked([], coverage: .appCoalitions))
        let obsolete = await oldRequest.value
        XCTAssertEqual(obsolete, .unavailable)
        let busy = await store.sampleAppEnergy()
        XCTAssertEqual(busy, .busy, "Old completion must not release the new helper reservation")
        replacement.pending?.resume(returning: .unavailable)
        _ = await request.value
        let pair = ComponentEstimatePair(acquisitionID: UUID(), startedAt: clock.now.addingTimeInterval(-1),
                                         duration: 1, cpuWatts: 3, gpuWatts: 2, provenance: "Test source with established units")
        replacement.componentOutcome = .success(pair)
        await store.refreshComponents()
        XCTAssertEqual(store.freshComponentEstimate, pair)
        XCTAssertEqual(old.componentCalls, 0)
        XCTAssertEqual(replacement.componentCalls, 1)
        store.detachComponentTelemetry()
    }

    private final class OldHelper: ComponentHelperTransport {
        var commands: [HelperCommand] = []
        func connect() async throws -> HelperPeer { .init(identifier: "test", team: "test", protocolVersion: 1) }
        func request(_ request: HelperRequest) async throws -> HelperReply {
            commands.append(request.command)
            return .init(request: request, build: "1005002", daemonInstance: UUID(), status: .ready)
        }
    }

    private final class UnavailableHelper: ComponentHelperTransport {
        func connect() async throws -> HelperPeer { throw ServiceFailure.disconnected }
        func request(_ _: HelperRequest) async throws -> HelperReply {
            throw ServiceFailure.disconnected
        }
    }

    func testUnavailableTransportReturnsUnavailable() async {
        let result = await ProductionHelperTelemetry(transport: UnavailableHelper()).sampleAppEnergy()
        XCTAssertEqual(result, .unavailable)
    }

    func testOldHelperNeverReceivesNewCommand() async {
        let transport = OldHelper()
        let result = await ProductionHelperTelemetry(transport: transport).sampleAppEnergy()
        XCTAssertEqual(result, .helperUpdateRequired)
        XCTAssertEqual(transport.commands, [.ping])
    }
}
