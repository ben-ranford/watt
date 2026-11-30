import XCTest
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
        XCTAssertFalse(missing.componentsOff)
        XCTAssertEqual(missing.unavailableComponentsSubtitle, HelperInstallPresence.notInstalled.componentsSubtitle)

        onDisk.value = .unfinished
        let failure = await setup.installFromInterface(preferences: preferences)
        XCTAssertNil(failure)
        XCTAssertEqual(setup.installPresence, .unfinished)
        XCTAssertEqual(setup.statusTitle, "Not finished")
        let unfinished = menuBarPanel(setup: setup, preferences: preferences)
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
        XCTAssertEqual(setup.statusSubtitle, SettingsHelperRows.offSubtitle)
        let off = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertFalse(off.showsComponentSection)
        XCTAssertTrue(off.components.isEmpty)
        XCTAssertFalse(off.accessibilityRows.contains { $0.label == "Components" })

        service.status = .connected
        await setup.turnOn(preferences: preferences)
        XCTAssertEqual(setup.statusTitle, "On")
        XCTAssertEqual(setup.statusSubtitle, SettingsHelperRows.statusSubtitle)
        XCTAssertTrue(preferences.componentReadings)
        let on = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertTrue(on.helperResponding)
        XCTAssertFalse(on.componentsOff)
        XCTAssertFalse(on.showsHelperOff)
        XCTAssertEqual(on.components.map(\.name), ["CPU", "GPU", "Display", "Other"])

        let waiting = PowerReading(mode: .charging, watts: 12, batteryPercentage: 40,
                                   timestamp: Date(), batteryState: .charging,
                                   capabilities: .init(battery: .available, charger: .available, systemDraw: .available),
                                   source: .fixture, chargerWatts: 30, systemWatts: 18)
        XCTAssertEqual(menuBarPanel(setup: setup, preferences: preferences, reading: waiting).componentsPowerLabel, "On")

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
        XCTAssertFalse(preferences.componentReadings, "A passive status check does not rewrite the saved preference")
        XCTAssertTrue(setup.helperOn)
        let answering = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertTrue(answering.showsComponentSection)
        XCTAssertEqual(answering.components.map(\.name), ["CPU", "GPU", "Display", "Other"])

        setup.noteHelperResponding(true)
        let pinged = menuBarPanel(setup: setup, preferences: preferences)
        XCTAssertFalse(preferences.componentReadings)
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
        let app = try String(contentsOf: root.appendingPathComponent("App/WattApp.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains("onResponsiveness"))
        XCTAssertTrue(app.contains("noteHelperResponding"))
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
                         componentsNeedInstall: setup.canInstallHelper,
                         componentsInstallSubtitle: setup.componentsInstallSubtitle)
    }
}
