import XCTest
#if SWIFT_PACKAGE
import WattHelperShared
#endif
@testable import Watt

/// Components on/off in the menu bar follows the helper while Watt stays open.
/// The same objects stand in for one running process: nothing is rebuilt between the off and on checks.
@MainActor
final class MenuBarComponentsLiveTests: XCTestCase {
    func testInstallCheckMovesWhenTheHelperChangesWhileRunning() async {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        let setup = SettingsHelperSetup()
        setup.unavailableReason = .installationRequired
        let onDisk = PresenceBox(.notInstalled)
        setup.presenceProbe = { onDisk.value }
        setup.installPresence = setup.presenceProbe()
        setup.installHelper = { nil }
        XCTAssertEqual(setup.statusTitle, "Not installed")
        let missing = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertTrue(setup.canInstallHelper, "Settings still offers installation")
        XCTAssertFalse(missing.showsComponents)
        XCTAssertFalse(missing.showsComponentSection)
        XCTAssertFalse(missing.accessibilityRows.contains { $0.label == "Components" })

        onDisk.value = .unfinished
        let failure = await setup.installFromInterface(preferences: preferences)
        XCTAssertNil(failure)
        XCTAssertEqual(setup.installPresence, .unfinished)
        XCTAssertEqual(setup.statusTitle, "Not finished")
        let unfinished = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertTrue(unfinished.showsComponents)
        XCTAssertFalse(unfinished.componentsOff)
        XCTAssertEqual(unfinished.unavailableComponentsSubtitle, HelperInstallPresence.unfinished.componentsSubtitle)
    }

    func testComponentsSayOnWhenTheHelperAnswersAndOffWhenItStops() async {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.componentReadings = false
        preferences.onboarding.completed = true
        let setup = SettingsHelperSetup()
        let service = FakeHelperService()
        service.status = .absent
        service.registrationOutcome = .success(.connected)
        setup.service = service
        await setup.refreshStatus(preferences: preferences)
        XCTAssertEqual(setup.statusTitle, "Off")
        XCTAssertFalse(setup.canEnableAppEnergyImpact)
        XCTAssertEqual(setup.statusSubtitle, SettingsHelperRows.offSubtitle)
        let off = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertFalse(off.showsComponentSection)
        XCTAssertTrue(off.components.isEmpty)
        XCTAssertFalse(off.accessibilityRows.contains { $0.label == "Components" })

        service.status = .connected
        await setup.turnOn(preferences: preferences)
        XCTAssertEqual(setup.statusTitle, "On")
        XCTAssertTrue(setup.canEnableAppEnergyImpact)
        XCTAssertEqual(setup.statusSubtitle, SettingsHelperRows.statusSubtitle)
        XCTAssertTrue(preferences.componentReadings)
        let on = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertTrue(on.helperResponding)
        XCTAssertFalse(on.componentsOff)
        XCTAssertFalse(on.showsHelperOff)
        XCTAssertEqual(on.components.map(\.name), ["CPU", "GPU", "Display", "Other"])

        let waiting = PowerReading(
            mode: .charging,
            watts: 12,
            battery: .init(batteryPercentage: 40, batteryState: .charging),
            telemetry: .init(chargerWatts: 30, systemWatts: 18),
            observation: .init(timestamp: Date(), capabilities: .init(battery: .available, charger: .available, systemDraw: .available), source: .fixture)
        )
        XCTAssertEqual(menuBarPanel(setup: setup, preferences: preferences, reading: waiting).componentsPowerLabel, "Measuring…")

        service.status = .failed(.denied)
        await setup.refreshStatus(preferences: preferences)
        let stopped = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertEqual(setup.statusTitle, "Off")
        XCTAssertEqual(setup.statusSubtitle, SettingsHelperRows.offSubtitle)
        XCTAssertFalse(setup.helperResponding)
        XCTAssertTrue(stopped.showsHelperOff)
        XCTAssertTrue(stopped.components.isEmpty)
        XCTAssertEqual(stopped.accessibilityRows.last?.value, "Off")
    }

    func testRemovingTheHelperTurnsComponentsOffWithoutRelaunching() async {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        let setup = SettingsHelperSetup()
        let service = FakeHelperService()
        service.status = .connected
        service.registrationOutcome = .success(.connected)
        setup.service = service
        await setup.turnOn(preferences: preferences)
        XCTAssertFalse(menuBarPanel(setup: setup, preferences: preferences).components.isEmpty)

        preferences.componentReadings = false
        setup.resetAfterVerifiedRemoval()
        let removed = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertEqual(setup.statusTitle, "Off")
        XCTAssertFalse(setup.helperResponding)
        XCTAssertFalse(removed.showsComponents)
        XCTAssertFalse(removed.showsComponentSection)
        XCTAssertTrue(removed.components.isEmpty)
        XCTAssertFalse(removed.accessibilityRows.contains { $0.label == "Components" })
    }

    func testSavedOffPreferenceStillShowsReadingsOnceTheHelperAnswers() async {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.componentReadings = false
        let setup = SettingsHelperSetup()
        let service = FakeHelperService()
        service.status = .connected
        service.registrationOutcome = .success(.connected)
        setup.service = service
        await setup.refreshStatus(preferences: preferences)
        XCTAssertTrue(preferences.componentReadings, "An answering helper stores Components on")
        XCTAssertTrue(setup.helperOn)
        let answering = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertTrue(answering.showsComponentSection)
        XCTAssertEqual(answering.components.map(\.name), ["CPU", "GPU", "Display", "Other"])

        setup.noteHelperResponding(true)
        let pinged = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertTrue(preferences.componentReadings)
        XCTAssertFalse(pinged.components.isEmpty)

        preferences.componentReadings = false
        setup.resetAfterVerifiedRemoval()
        let removed = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertFalse(setup.helperResponding)
        XCTAssertFalse(removed.showsComponentSection)
        XCTAssertTrue(removed.components.isEmpty)
    }

    func testAnsweringHelperIsSampledAgainAfterComponentsWereHeldOff() {
        XCTAssertFalse(WattFallbackStatusItem.componentSamplingNeeded(
            componentReadings: true, helperHeldOff: true, panelPresented: true, showsComponentsInMenuBar: false))
        XCTAssertTrue(WattFallbackStatusItem.componentSamplingNeeded(
            componentReadings: true, helperHeldOff: false, panelPresented: true, showsComponentsInMenuBar: false))
        XCTAssertFalse(WattFallbackStatusItem.componentSamplingNeeded(
            componentReadings: true, helperHeldOff: false, panelPresented: false, showsComponentsInMenuBar: false))
        XCTAssertTrue(WattFallbackStatusItem.componentSamplingNeeded(
            componentReadings: true, helperHeldOff: false, panelPresented: false, showsComponentsInMenuBar: true))
        XCTAssertTrue(WattFallbackStatusItem.componentSamplingNeeded(
            componentReadings: false, helperResponding: true, helperHeldOff: false,
            panelPresented: true, showsComponentsInMenuBar: false))
    }

    func testMenuBarPassesTheLiveHelperAnswerIntoThePanel() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let menu = try String(contentsOf: root.appendingPathComponent("Features/MenuBar/Views/MenuBarRootView.swift"), encoding: .utf8)
        XCTAssertTrue(menu.contains("helperSwitchedOff: router.settingsHelperSetup.componentsHeldOff"))
        XCTAssertTrue(menu.contains("helperResponding: router.settingsHelperSetup.helperResponding"))
        XCTAssertTrue(menu.contains("probeForMenuBar"))
        let app = try String(contentsOf: root.appendingPathComponent("App/WattApp.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains("onResponsiveness"))
        XCTAssertTrue(app.contains("noteHelperResponding"))
        XCTAssertTrue(app.contains("LaunchComponentsReconcile.reconcile"))
        XCTAssertTrue(app.contains("armComponentsOptIn"))
    }

    func testLaunchAndUpgradeStoreComponentsWhenTheHelperAnswers() async {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.componentReadings = false
        let setup = SettingsHelperSetup()
        let service = FakeHelperService()
        service.status = .connected
        setup.service = service
        let stayed = await LaunchHelperStartup.continuation(plan: .stay, update: {
            XCTFail("a normal launch does not install the helper")
            return nil
        }, protectedCopyAfterUpdate: { nil })
        guard case .stay(let helperUpdated, _) = stayed else {
            return XCTFail("a normal launch stays with the helper that is already installed")
        }
        XCTAssertFalse(helperUpdated)
        await LaunchComponentsReconcile.reconcile(setup: setup, preferences: preferences)
        XCTAssertTrue(preferences.componentReadings)
        XCTAssertTrue(setup.helperOn)
        XCTAssertTrue(menuBarPanel(setup: setup, preferences: preferences).showsComponentSection)

        let upgraded = PreferencesStore(storage: InMemoryStorage())
        upgraded.componentReadings = false
        let relaunch = SettingsHelperSetup()
        let installed = FakeHelperService()
        installed.status = .absent
        relaunch.service = installed
        let updated = await LaunchHelperStartup.continuation(plan: .updateInstalledHelper, update: { nil },
                                                             protectedCopyAfterUpdate: { nil })
        guard case .stay(let didUpdate, let failure) = updated else {
            return XCTFail("an upgrade that stays in this process should be reported")
        }
        XCTAssertTrue(didUpdate)
        XCTAssertNil(failure)
        relaunch.armComponentsOptIn(upgraded, retry: false)
        await relaunch.refreshStatus(preferences: upgraded)
        XCTAssertFalse(upgraded.componentReadings, "The upgrade can return before the helper answers")
        installed.status = .connected
        await LaunchComponentsReconcile.reconcile(setup: relaunch, preferences: upgraded)
        XCTAssertTrue(upgraded.componentReadings)
        XCTAssertTrue(relaunch.helperOn)

        upgraded.componentReadings = false
        installed.status = .absent
        relaunch.resetAfterVerifiedRemoval()
        relaunch.noteHelperResponding(true)
        await LaunchComponentsReconcile.reconcile(setup: relaunch, preferences: upgraded)
        XCTAssertFalse(upgraded.componentReadings)
        XCTAssertFalse(relaunch.helperResponding)
    }

    func testDelayedHelperAnswerPersistsTheComponentsPreference() async {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.componentReadings = false
        let setup = SettingsHelperSetup()
        setup.unavailableReason = .installationRequired
        setup.installHelper = { nil }
        let failure = await setup.installFromInterface(preferences: preferences)
        XCTAssertNil(failure)
        XCTAssertFalse(preferences.componentReadings, "Install can return before the helper answers")
        setup.noteHelperResponding(true)
        XCTAssertTrue(preferences.componentReadings)
        XCTAssertTrue(setup.helperResponding)

        let later = PreferencesStore(storage: InMemoryStorage())
        later.componentReadings = false
        let service = FakeHelperService()
        service.status = .absent
        let slow = SettingsHelperSetup()
        slow.service = service
        slow.armComponentsOptIn(later, retry: false)
        await slow.refreshStatus(preferences: later)
        XCTAssertFalse(later.componentReadings)
        XCTAssertFalse(slow.helperResponding)
        service.status = .connected
        await slow.refreshStatus(preferences: later)
        XCTAssertTrue(slow.helperOn)
        XCTAssertTrue(later.componentReadings)

        let removed = PreferencesStore(storage: InMemoryStorage())
        removed.componentReadings = false
        let gone = SettingsHelperSetup()
        gone.armComponentsOptIn(removed, retry: false)
        gone.resetAfterVerifiedRemoval()
        gone.noteHelperResponding(true)
        XCTAssertFalse(removed.componentReadings)
    }

    func testFirstOptInProbePersistsComponentsAndStopsRetrying() async throws {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.componentReadings = false
        let service = FakeHelperService()
        service.status = .connected
        let setup = SettingsHelperSetup(service: service)
        var sleeps = 0

        setup.armComponentsOptIn(preferences, pause: { sleeps += 1 })
        let probe = try XCTUnwrap(setup.componentsOptInProbe)
        await probe.value
        XCTAssertTrue(preferences.componentReadings)
        XCTAssertTrue(setup.helperResponding)
        XCTAssertEqual(sleeps, 1)
        XCTAssertTrue(probe.isCancelled)
        XCTAssertNil(setup.componentsOptInProbe)

        preferences.componentReadings = false
        setup.armComponentsOptIn(preferences, pause: { sleeps += 1 })
        XCTAssertTrue(preferences.componentReadings, "An already-answering helper needs no probe")
        XCTAssertEqual(sleeps, 1)
        XCTAssertNil(setup.componentsOptInProbe)
    }

    func testLateAnswerOrRemovalCancelsAnActiveOptInSleepWithoutPollingAgain() async throws {
        for removed in [false, true] {
            let preferences = PreferencesStore(storage: InMemoryStorage())
            preferences.componentReadings = false
            let setup = SettingsHelperSetup()
            var sleeps = 0
            var presenceChecks = 0
            var sleeping: CheckedContinuation<Void, Never>?
            let secondSleep = expectation(description: "one unsuccessful probe followed by a sleep")
            setup.presenceProbe = {
                presenceChecks += 1
                return .notInstalled
            }

            setup.armComponentsOptIn(preferences, pause: {
                sleeps += 1
                guard sleeps == 2 else { return }
                await withCheckedContinuation { continuation in
                    sleeping = continuation
                    secondSleep.fulfill()
                }
                try Task.checkCancellation()
            })
            let probe = try XCTUnwrap(setup.componentsOptInProbe)
            defer { probe.cancel() }
            await fulfillment(of: [secondSleep], timeout: 2)
            let suspended = try XCTUnwrap(sleeping)
            XCTAssertEqual(presenceChecks, 1)
            XCTAssertFalse(preferences.componentReadings)

            if removed { setup.resetAfterVerifiedRemoval() }
            setup.noteHelperResponding(true)
            let checksAfterResponse = presenceChecks
            XCTAssertEqual(preferences.componentReadings, !removed)
            XCTAssertTrue(probe.isCancelled)
            XCTAssertNil(setup.componentsOptInProbe)

            suspended.resume()
            await probe.value
            XCTAssertEqual(sleeps, 2, "The cancelled sleep must be the last one")
            XCTAssertEqual(presenceChecks, checksAfterResponse, "No further helper status probe after the answer or removal")
            XCTAssertEqual(preferences.componentReadings, !removed)
        }
    }

    func testDropdownProbeShowsComponentsWithoutASettingsPing() async {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.componentReadings = false
        let setup = SettingsHelperSetup()
        let service = FakeHelperService()
        service.status = .connected
        setup.service = service
        let hidden = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertFalse(setup.helperOn)
        XCTAssertFalse(hidden.showsComponentSection)

        await setup.probeForMenuBar(preferences: preferences)
        XCTAssertTrue(preferences.componentReadings)
        XCTAssertTrue(setup.helperOn)
        XCTAssertEqual(setup.statusTitle, "On")
        let shown = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertTrue(shown.showsComponentSection)
        XCTAssertEqual(shown.components.map(\.name), ["CPU", "GPU", "Display", "Other"])
        XCTAssertFalse(shown.accessibilityRows.contains { $0.label == "Components" && $0.value == "Off" })
    }

    func testComponentRowsStayAcrossTheHelpersRealReplies() async {
        let clock = FakeWattClock()
        let transport = ScriptedHelperReplies()
        let firstCapture = railsCapture(clock, cpu: 1900, gpu: 500)
        transport.samples = [
            helperSampleReply(status: .sourceUnvalidated, capture: firstCapture),
            helperSampleReply(status: .busy, capture: nil),
            helperSampleReply(status: .sourceUnvalidated, capture: firstCapture),
            helperSampleReply(status: .sourceUnvalidated, capture: HelperCapture(
                acquisitionID: UUID(),
                startedAt: clock.now,
                duration: 1,
                stdout: Data(),
                stderr: Data(),
                termination: .init(exitStatus: nil, status: .timedOut, terminationConfirmed: true)
            )),
            helperSampleReply(status: .unavailable, capture: nil)
        ]
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: clock,
                                      componentTelemetry: ProductionHelperTelemetry(transport: transport))
        await store.refreshComponents()
        let first = componentPanel(store)
        XCTAssertEqual(first.components.map(\.name), ["CPU estimate", "GPU estimate"])
        XCTAssertEqual(first.components.map(\.watts), [1.9, 0.5])
        XCTAssertNil(first.componentsPowerLabel)
        // With the fitted dropdown the panel hugs its rows, so the row structure is what must hold.
        XCTAssertTrue(first.usesIntrinsicPowerTableHeight)

        for _ in 0..<4 {
            clock.advance(by: 6)
            if transport.samples.count == 1 {
                transport.samples[0] = helperSampleReply(status: .unavailable, capture: nil)
            }
            await store.refreshComponents()
            let held = componentPanel(store)
            XCTAssertNil(store.componentFailure)
            XCTAssertEqual(held.components.map(\.id), first.components.map(\.id))
            XCTAssertEqual(held.components.map(\.watts), [1.9, 0.5])
            XCTAssertNil(held.componentsPowerLabel)
            XCTAssertEqual(held.panelHeight, first.panelHeight)
            XCTAssertEqual(held.structure.componentIDs, first.structure.componentIDs)
            XCTAssertFalse(held.accessibilityRows.contains { $0.label == "Components" && $0.value == "On" })
        }

        clock.advance(by: 6)
        transport.samples = [helperSampleReply(status: .sourceUnvalidated, capture: railsCapture(clock, cpu: 2100, gpu: 700))]
        await store.refreshComponents()
        let next = componentPanel(store)
        XCTAssertEqual(next.components.map(\.id), first.components.map(\.id))
        XCTAssertEqual(next.components.map(\.watts), [2.1, 0.7])
        XCTAssertNil(next.componentsPowerLabel)
        XCTAssertEqual(next.panelHeight, first.panelHeight)
    }

    @MainActor
    func testComponentSamplesContinueWhileEventsAreTracking() {
        let components = RepeatingComponentSamples(clock: SystemWattClock())
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: SystemWattClock(),
                                      telemetry: IdleSystemTelemetry(),
                                      componentTelemetry: components,
                                      scheduler: TolerantRefreshScheduler())
        store.retainComponentRowsWhileHelperAnswers(true)
        store.setComponentSamplingPolicy { true }
        let task = Task { await store.runSampling(interval: { 0.2 }) }
        defer { task.cancel() }
        spinEventTrackingRunLoop(until: Date().addingTimeInterval(6)) { components.calls < 2 }
        XCTAssertGreaterThanOrEqual(components.calls, 2)
        let shown = componentPanel(store)
        XCTAssertEqual(shown.components.map(\.id), ["cpu", "gpu"])
        XCTAssertEqual(shown.components.map(\.watts), [1.9, 0.5])
        XCTAssertNil(shown.componentsPowerLabel)
        XCTAssertTrue(shown.usesIntrinsicPowerTableHeight)
        task.cancel()
        spinEventTrackingRunLoop(until: Date().addingTimeInterval(6)) { true }
        let held = componentPanel(store)
        XCTAssertEqual(held.components.map(\.id), shown.components.map(\.id))
        XCTAssertEqual(held.components.map(\.watts), shown.components.map(\.watts))
        XCTAssertNil(held.componentsPowerLabel)
        XCTAssertEqual(held.panelHeight, shown.panelHeight)
    }

    #if DEBUG || SWIFT_PACKAGE
    func testReconnectingDoesNotLeaveTheDropdownOnTheOldOffState() async {
        let session = J25FixtureSession()
        await session.connect()
        session.helper.disconnect()
        let setup = session.router.settingsHelperSetup
        XCTAssertTrue(setup.helperSwitchedOff)
        await session.connect()
        XCTAssertTrue(setup.helperSwitchedOff, "A fresh component sample still owns clearing the loss flag")
        XCTAssertTrue(setup.helperOn)
        let on = menuBarPanel(setup: setup, preferences: session.preferences)
        XCTAssertTrue(on.helperResponding)
        XCTAssertFalse(on.showsHelperOff)
        XCTAssertFalse(on.components.isEmpty)

        session.driver.statusValue = .disabled
        await setup.refreshStatus()
        let off = menuBarPanel(setup: setup, preferences: session.preferences)
        XCTAssertFalse(setup.helperResponding)
        XCTAssertTrue(off.showsHelperOff)
        XCTAssertTrue(off.components.isEmpty)
    }
    #endif

    private final class PresenceBox {
        var value: HelperInstallPresence
        init(_ value: HelperInstallPresence) { self.value = value }
    }

    private func menuBarPanel(setup: SettingsHelperSetup, preferences: PreferencesStore,
                              reading: PowerReading = .sampleCharging) -> StatusPanelModel {
        StatusPanelModel(reading: reading,
                         helperSwitchedOff: setup.componentsHeldOff,
                         componentReadingsEnabled: preferences.componentReadings,
                         helperResponding: setup.helperResponding,
                         includesComponents: setup.hasHelperForComponents,
                         componentsNeedInstall: setup.canInstallHelper,
                         componentsInstallSubtitle: setup.componentsInstallSubtitle)
    }

    private func componentPanel(_ store: PowerReadingStore) -> StatusPanelModel {
        StatusPanelModel(reading: PowerReading.sampleCharging.presenting(store.freshComponentEstimate),
                         componentReadingsEnabled: false,
                         helperResponding: true)
    }
}

/// Drives the main run loop in event-tracking mode only. `RunLoop.run` returns
/// after one input, and it is not available from an async test, so the spin
/// stays in this synchronous helper.
@MainActor
private func spinEventTrackingRunLoop(until limit: Date, while waiting: () -> Bool) {
    while Date() < limit && waiting() {
        RunLoop.main.run(mode: .eventTracking, before: Date().addingTimeInterval(0.05))
    }
}

@MainActor
private final class IdleSystemTelemetry: TelemetryService {
    func sample() async -> ServiceOutcome<PowerReading> { .success(.unavailable) }
}

@MainActor
private final class RepeatingComponentSamples: ComponentTelemetryService {
    let clock: any WattClock
    private(set) var calls = 0
    init(clock: any WattClock) { self.clock = clock }
    func sampleComponents() async -> ServiceOutcome<ComponentEstimatePair> {
        calls += 1
        return .success(ComponentEstimatePair(acquisitionID: UUID(), startedAt: clock.now.addingTimeInterval(-1),
                                              duration: 1, cpuWatts: 1.9, gpuWatts: 0.5,
                                              provenance: "Test source with established units"))
    }
}

@MainActor
private final class ScriptedHelperReplies: ComponentHelperTransport {
    var samples: [HelperReply] = []
    func connect() async throws -> HelperPeer {
        HelperPeer(identifier: "test", team: "test", protocolVersion: 1)
    }
    func request(_ request: HelperRequest) async throws -> HelperReply {
        guard request.command == .sample, !samples.isEmpty else {
            return HelperReply(request: request, build: "test", daemonInstance: UUID(), status: .busy, capture: nil)
        }
        return samples.removeFirst()
    }
}

@MainActor
private func railsCapture(_ clock: FakeWattClock, cpu: Int, gpu: Int) -> HelperCapture {
    HelperCapture(
        acquisitionID: UUID(),
        startedAt: clock.now.addingTimeInterval(-1),
        duration: 1,
        stdout: PowerMetricsFixture.oneSecondRails(cpu: cpu, gpu: gpu),
        stderr: Data(),
        termination: .init(exitStatus: 0, status: .completed, terminationConfirmed: true)
    )
}

private func helperSampleReply(status: HelperReplyStatus, capture: HelperCapture?) -> HelperReply {
    HelperReply(request: HelperRequest(command: .sample, generation: UUID()), build: "test",
                daemonInstance: UUID(), status: status, capture: capture)
}
