import AppKit
import SwiftUI
import XCTest
#if SWIFT_PACKAGE
import WattFixtures
#endif
@testable import Watt

@MainActor
final class J18LivePanelTests: XCTestCase {
    #if DEBUG || SWIFT_PACKAGE
    func testFixtureIsImplementedAndLaunchable() throws {
        let fixture = try ScenarioRegistry.resolve("J1.8")
        XCTAssertEqual(fixture.story.node, "J1.8")
        XCTAssertEqual(fixture.story.status, "implemented")
        XCTAssertEqual(try FixtureLaunchSelection.story(fixture).smokeLaunchArguments(), ["--watt-fixture", "J1.8/base"])
        XCTAssertThrowsError(try ScenarioRegistry.resolve("J1.8", variant: "unavailable"))
    }
    #endif

    func testExactChargingCopyAndRows() {
        let model = StatusPanelModel(reading: .sampleCharging, chargerDescription: "96 W USB-C charger")
        XCTAssertEqual(model.title, "Charging")
        XCTAssertEqual(model.battery, "+42.1 W")
        XCTAssertEqual(model.subtitle, "64% · full in about 38 min")
        XCTAssertEqual(model.charger, "65.0 W")
        XCTAssertEqual(model.chargerSubtitle, "96 W USB-C charger")
        XCTAssertEqual(model.system, "22.9 W")
        XCTAssertEqual(model.components.map(\.name), ["CPU", "GPU", "Display", "Other"])
        XCTAssertEqual(model.components.map { PowerFormatter.watts($0.watts, signed: false) }, ["9.8 W", "4.1 W", "5.2 W", "3.8 W"])
    }

    func testPanelActionsKeepTheirCallbacksAndNativeSize() {
        let router = AppRouter()
        var destinations: [AppDestination] = []
        router.present = { destinations.append($0) }
        var quitCount = 0
        let panel = StatusPanelView(reading: .sampleCharging, onSettings: { router.showSettings() }, onQuit: { quitCount += 1 })
        panel.onSettings()
        panel.onQuit()
        XCTAssertEqual(destinations, [.settings])
        XCTAssertEqual(quitCount, 1)
        let host = NSHostingView(rootView: panel)
        let withoutComponents = NSHostingView(rootView: StatusPanelView(
            reading: .sampleCharging, componentReadingsEnabled: false, onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore))
        XCTAssertEqual(host.fittingSize.width, 320, accuracy: 1)
        XCTAssertNil(StatusPanelModel(reading: .sampleCharging).panelHeight)
        XCTAssertGreaterThan(host.fittingSize.height, withoutComponents.fittingSize.height)
    }

    func testGotItRoutesToLivePanelWithoutResettingPreferences() {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding = .init(checkpoint: .coachMark, completed: true)
        preferences.displayMode = .charger
        let router = AppRouter()
        var destinations: [AppDestination] = []
        router.present = { destinations.append($0) }
        CoachMarkView.acknowledge(preferences: preferences, router: router)
        CoachMarkView.acknowledge(preferences: preferences, router: router)
        XCTAssertEqual(destinations, [.statusPanel])
        XCTAssertEqual(preferences.onboarding.checkpoint, .livePanel)
        XCTAssertEqual(preferences.displayMode, .charger)
    }

    #if DEBUG || SWIFT_PACKAGE
    func testNativeSelectionTracksPresentationAndDismissal() {
        let item = NSStatusBar.system.statusItem(withLength: 96)
        defer { NSStatusBar.system.removeStatusItem(item) }
        guard let button = item.button else { return XCTFail("Missing native status button") }
        let router = AppRouter()
        let selection = C0410PanelSelection(button: button, router: router,
            preferences: PreferencesStore(storage: InMemoryStorage()), store: .preview)
        XCTAssertTrue(button.target === selection)
        XCTAssertNotNil(button.action)
        selection.applySelection(isPresented: true)
        XCTAssertTrue(router.statusPanelPresented)
        selection.applySelection(isPresented: false)
        XCTAssertFalse(router.statusPanelPresented)
    }
    #endif
}

@MainActor
final class J22ComponentsOffTests: XCTestCase {
    #if DEBUG || SWIFT_PACKAGE
    func testExactFixtureAndUnsupportedVariantsFailClosed() throws {
        let fixture = try ScenarioRegistry.resolve("J2.2")
        XCTAssertEqual(fixture.story.node, "J2.2")
        XCTAssertEqual(fixture.story.status, "implemented")
        XCTAssertEqual(try FixtureLaunchSelection.story(fixture).smokeLaunchArguments(),
                       ["--watt-fixture", "J2.2/base"])
        for variant in ["dark", "unavailable", "helper-on", "alternate"] {
            XCTAssertThrowsError(try FixtureLaunchSelection.parse(["--watt-fixture", "J2.2/" + variant])?.smokeLaunchArguments())
        }
    }
    #endif

    func testOffHidesPreviouslyAvailableComponentsButPreservesPowerRows() {
        let model = StatusPanelModel(reading: .sampleCharging, componentReadingsEnabled: false)
        XCTAssertTrue(model.componentsOff)
        XCTAssertTrue(model.components.isEmpty)
        XCTAssertEqual(model.title, "Charging")
        XCTAssertEqual(model.subtitle, "64% · full in about 38 min")
        XCTAssertEqual(model.charger, "65.0 W")
        XCTAssertNil(model.chargerSubtitle)
        XCTAssertEqual(model.system, "22.9 W")
        XCTAssertEqual(model.battery, "+42.1 W")
        XCTAssertFalse(model.showsComponentSection)
        XCTAssertNil(model.panelHeight)
        XCTAssertTrue(model.usesIntrinsicPowerTableHeight)
        XCTAssertFalse(model.accessibilityRows.contains { ["Components", "CPU", "GPU", "Display", "Other", "Off"].contains($0.label) })
    }

    func testUnavailableIsNotOffAndEnablingCannotFabricateReadings() {
        let reading = PowerReading(
            mode: .charging,
            watts: 42.1,
            telemetry: .init(components: PowerReading.sampleCharging.components),
            observation: .init(capabilities: .init(components: .permissionRequired), source: .fixture)
        )
        let unavailable = StatusPanelModel(reading: reading, componentReadingsEnabled: true)
        XCTAssertFalse(unavailable.componentsOff)
        XCTAssertTrue(unavailable.components.isEmpty)
        XCTAssertEqual(unavailable.state, .noReading)
        XCTAssertNil(unavailable.panelHeight)
        XCTAssertEqual(StatusPanelModel(reading: .sampleCharging).components.count, 4)
    }

    func testSetupAndFooterCallbacksDoNotEnableHelperOrResetDisplayChoice() {
        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        preferences.componentReadings = false
        preferences.displayMode = .charger
        let router = AppRouter()
        var destinations: [AppDestination] = []
        router.present = { destinations.append($0) }
        var quits = 0
        let panel = StatusPanelView(reading: .sampleCharging, componentReadingsEnabled: false,
            onSettings: { router.showSettings() }, onQuit: { quits += 1 })
        panel.onSettings() // Settings… stays available when the Components section is hidden.
        panel.onQuit()
        XCTAssertEqual(destinations, [.settings])
        XCTAssertEqual(quits, 1)
        XCTAssertFalse(PreferencesStore(storage: storage).componentReadings)
        XCTAssertEqual(preferences.displayMode, .charger)
        let hidden = NSHostingView(rootView: StatusPanelView(
            reading: .sampleCharging, includesComponents: false, onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore))
        XCTAssertEqual(NSHostingView(rootView: panel).fittingSize.height, hidden.fittingSize.height, accuracy: 1)
    }

    func testNativeOffControlsAndProductionPreferenceWiring() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Features/MenuBar/Views/StatusPanelView.swift"), encoding: .utf8)
        for token in [".buttonStyle(.bordered)", ".buttonStyle(.borderless)", "LabeledContent",
                      "WattTypography.subheadline", "showsComponentSection"] {
            XCTAssertTrue(source.contains(token), token)
        }
        XCTAssertFalse(source.contains("Approve the helper to see CPU/GPU estimates."))
        XCTAssertFalse(source.contains("Button(\"Turn On…\", action: onSettings)"))
        for token in ["Text(\"Off\")", "J2.2.turnOn"] {
            XCTAssertFalse(source.contains(token), token)
        }
        // Ordinary panels retain the original unscrolled body.
        XCTAssertEqual(source.components(separatedBy: "ScrollView").count, 2)
        XCTAssertTrue(source.contains("ViewThatFits(in: .vertical)"))
        XCTAssertTrue(source.contains("ScrollView { panelContents }"))
        for token in ["RoundedRectangle", "LinearGradient", ".shadow(", ".tint("] {
            XCTAssertFalse(source.contains(token), token)
        }
        let composition = try String(contentsOf: root.appendingPathComponent("Features/MenuBar/Views/MenuBarRootView.swift"), encoding: .utf8)
        XCTAssertTrue(composition.contains("componentReadingsEnabled: preferences.componentReadings"))
        let app = try String(contentsOf: root.appendingPathComponent("App/WattApp.swift"), encoding: .utf8)
            + String(contentsOf: root.appendingPathComponent("App/Fixtures/J2FixtureLaunches.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains("if J22FixtureLaunch.requested"))
        XCTAssertTrue(app.contains("temporary native AppKit anchor"))
    }
}

@MainActor
final class StatusPanelComponentsLayoutTests: XCTestCase {
    func testSectionIsHiddenWhenOffAndPresentWhenOn() {
        let on = StatusPanelModel(reading: .sampleCharging, chargerDescription: "96 W USB-C charger")
        XCTAssertTrue(on.showsComponentSection)
        XCTAssertEqual(on.components.map(\.name), ["CPU", "GPU", "Display", "Other"])
        XCTAssertEqual(
            on.accessibilityRows.map(\.label).filter { ["CPU", "GPU", "Display", "Other"].contains($0) },
            ["CPU", "GPU", "Display", "Other"])
        XCTAssertNil(on.panelHeight)
        XCTAssertTrue(on.usesIntrinsicPowerTableHeight)

        let off = StatusPanelModel(reading: .sampleCharging, chargerDescription: "96 W USB-C charger",
                                   componentReadingsEnabled: false)
        XCTAssertFalse(off.showsComponentSection)
        XCTAssertTrue(off.components.isEmpty)
        XCTAssertFalse(off.accessibilityRows.contains {
            $0.label == "Components" || $0.label == "Off" || $0.value == "Off"
        })
        XCTAssertNil(off.panelHeight)
        XCTAssertTrue(off.usesIntrinsicPowerTableHeight)

        let onHost = panelHost(componentReadingsEnabled: true)
        let offHost = panelHost(componentReadingsEnabled: false)
        let omitted = panelHost(includesComponents: false)
        XCTAssertEqual(onHost.fittingSize.width, WattSpacing.panelWidth, accuracy: 1)
        XCTAssertEqual(offHost.fittingSize.height, omitted.fittingSize.height, accuracy: 1)
        XCTAssertGreaterThan(onHost.fittingSize.height, offHost.fittingSize.height)
        let desktopOn = panelHost(reading: desktopReading)
        let desktopOff = panelHost(componentReadingsEnabled: false, reading: desktopReading)
        XCTAssertGreaterThan(desktopOn.fittingSize.height, desktopOff.fittingSize.height)
        XCTAssertNil(StatusPanelModel(reading: desktopReading).panelHeight)
        print("STATUS_PANEL_LAYOUT chargingOn=\(onHost.fittingSize.height) chargingOff=\(offHost.fittingSize.height) desktopOn=\(desktopOn.fittingSize.height) desktopOff=\(desktopOff.fittingSize.height)")
        assertDoesNotScroll(onHost)
        assertDoesNotScroll(offHost)
        assertDoesNotScroll(desktopOn)
    }

    func testBatteryHistoryRespectsPreferenceAndBatteryInBothThemes() {
        let originalTheme = WattThemeCenter.theme
        let originalAccent = WattThemeCenter.accent
        defer { WattThemeCenter.apply(theme: originalTheme, accent: originalAccent) }
        for theme in WattTheme.allCases {
            let preferences = PreferencesStore()
            preferences.onboarding.completed = true
            preferences.theme = theme
            let router = AppRouter()
            let laptop = PowerReadingStore.preview
            let desktop = PowerReadingStore(currentReading: desktopReading, clock: FakeWattClock())

            func fitted(_ store: PowerReadingStore, height: CGFloat = 8_000) -> CGSize {
                let host = NSHostingController(rootView: menu(preferences: preferences, store: store, router: router))
                return host.sizeThatFits(in: CGSize(width: WattSpacing.panelWidth, height: height))
            }

            let compact = fitted(laptop)
            let withoutBattery = fitted(desktop)
            preferences.showBatteryHistoryInPanel = true
            let expanded = fitted(laptop)
            XCTAssertEqual(expanded.width, WattSpacing.panelWidth, accuracy: 1)
            XCTAssertGreaterThan(expanded.height, compact.height + 100)
            XCTAssertLessThanOrEqual(fitted(laptop, height: 300).height, 300)
            XCTAssertEqual(fitted(desktop), withoutBattery)
            preferences.showBatteryHistoryInPanel = false
            XCTAssertEqual(fitted(laptop), compact)
        }
    }

    func testHistoryPickerFillsTheChartWidthAndSwitchesPages() throws {
        let store = historyPickerStore()
        let preferences = PreferencesStore()
        preferences.onboarding.completed = true
        preferences.showBatteryHistoryInPanel = true
        let host = NSHostingController(rootView: menu(preferences: preferences, store: store, router: AppRouter()))
        let initial = try XCTUnwrap(StatusPanelMetrics.fittedContentSize(of: host))
        host.view.frame = NSRect(origin: .zero, size: initial)
        host.view.layoutSubtreeIfNeeded()

        func picker(in view: NSView) -> NSSegmentedControl? {
            if let control = view as? NSSegmentedControl { return control }
            return view.subviews.lazy.compactMap { picker(in: $0) }.first
        }
        let control = try XCTUnwrap(picker(in: host.view))
        XCTAssertEqual(control.frame.width, WattSpacing.panelWidth - 2 * WattSpacing.xl, accuracy: 1)
        XCTAssertEqual(control.selectedSegmentBezelColor, .systemGray)
        XCTAssertEqual(control.segmentDistribution, .fillEqually)
        XCTAssertEqual(control.selectedSegment, 0)
        control.selectedSegment = 1
        XCTAssertTrue(control.sendAction(control.action, to: control.target))
        flushLayout()
        let expanded = try XCTUnwrap(StatusPanelMetrics.fittedContentSize(of: host))
        XCTAssertGreaterThan(expanded.height, initial.height)
    }

    func testPlatinumHistoryPickerFillsTheChartWidthAndSwitchesPages() throws {
        let store = historyPickerStore()
        let originalTheme = WattThemeCenter.theme
        let originalAccent = WattThemeCenter.accent
        defer { WattThemeCenter.apply(theme: originalTheme, accent: originalAccent) }
        let preferences = PreferencesStore()
        preferences.onboarding.completed = true
        preferences.showBatteryHistoryInPanel = true
        preferences.theme = .platinum
        let host = NSHostingController(rootView: menu(preferences: preferences, store: store, router: AppRouter()))
        let initial = try XCTUnwrap(StatusPanelMetrics.fittedContentSize(of: host))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: initial),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host.view
        window.orderFrontRegardless()
        flushLayout()
        host.view.layoutSubtreeIfNeeded()

        func option(_ title: String) throws -> any NSAccessibilityProtocol {
            var seen = Set<ObjectIdentifier>()
            func collect(_ object: Any) -> [any NSAccessibilityProtocol] {
                guard let element = object as? any NSAccessibilityProtocol,
                      seen.insert(ObjectIdentifier(element as AnyObject)).inserted else { return [] }
                return [element] + (element.accessibilityChildren() ?? []).flatMap(collect)
                    + ((object as? NSView)?.subviews ?? []).flatMap(collect)
            }
            let elements = collect(host.view)
            try XCTSkipIf(!elements.contains { $0.accessibilityLabel() != nil },
                          "Test host did not expose native accessibility labels.")
            return try XCTUnwrap(elements.first {
                $0.accessibilityLabel() == title && $0.accessibilityRole() == .button
            })
        }

        let charge = try option("Charge History")
        let health = try option("Battery Health")
        XCTAssertTrue(charge.isAccessibilitySelected())
        XCTAssertFalse(health.isAccessibilitySelected())
        XCTAssertEqual(charge.accessibilityFrame().width, 147, accuracy: 1)
        XCTAssertEqual(health.accessibilityFrame().width, 147, accuracy: 1)
        XCTAssertEqual(charge.accessibilityFrame().maxX, health.accessibilityFrame().minX, accuracy: 1)
        XCTAssertTrue(health.accessibilityPerformPress())
        flushLayout()
        XCTAssertTrue(try option("Battery Health").isAccessibilitySelected())
        XCTAssertGreaterThan(try XCTUnwrap(StatusPanelMetrics.fittedContentSize(of: host)).height, initial.height)
        XCTAssertTrue(try option("Charge History").accessibilityPerformPress())
        flushLayout()
        XCTAssertTrue(try option("Charge History").isAccessibilitySelected())
        XCTAssertEqual(try XCTUnwrap(StatusPanelMetrics.fittedContentSize(of: host)).height, initial.height, accuracy: 1)
    }

    private func historyPickerStore() -> PowerReadingStore {
        let store = PowerReadingStore.preview
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let now = Date()
        let history = BatteryHealthHistory(fileURL: url, now: now)
        history.record(reading: PowerReading(
            mode: .charging,
            watts: 10,
            battery: .init(batteryState: .charging, batteryHealth: .init(cycleCount: 120, designCapacity: 6000, fullChargeCapacity: 5800)),
            observation: .init(timestamp: now, source: .system)
        ),
                       now: now)
        store.attachBatteryHealthHistory(history)
        return store
    }

    func testPlatinumHistoryPickerRespondsToClicks() throws {
        var showingHealth = false
        let binding = Binding(get: { showingHealth }, set: { showingHealth = $0 })
        let view = PlatinumSegmentedControl(selection: binding, options: [false, true]) {
            $0 ? "Battery Health" : "Charge History"
        }
        .frame(width: 296)
        let host = NSHostingView(rootView: view)
        XCTAssertEqual(host.fittingSize, CGSize(width: 296, height: 24))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 296, height: 24),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.orderFrontRegardless()
        flushLayout()
        host.layoutSubtreeIfNeeded()

        func click(_ x: CGFloat) throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(
                    with: type, location: NSPoint(x: x, y: 12), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                    context: nil, eventNumber: 1, clickCount: 1, pressure: 1
                ))
                window.sendEvent(event)
            }
            flushLayout()
        }
        try click(222)
        XCTAssertTrue(showingHealth)
        try click(74)
        XCTAssertFalse(showingHealth)
    }

    func testAppEnergyRankingGrowsThePanelInBothThemes() {
        let rows = [AppEnergyRow(id: "com.example.one", name: "One", score: 5),
                    AppEnergyRow(id: "com.example.two", name: "Two", score: 2)]
        for theme in WattTheme.allCases {
            func fitted(_ impact: AppEnergyImpact?) -> CGSize {
                let view = StatusPanelView(reading: .sampleCharging, chargerDescription: "96 W USB-C charger",
                                           componentReadingsEnabled: false, appEnergyImpact: impact,
                                           onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore)
                    .environment(\.wattTheme, theme)
                let host = NSHostingController(rootView: view)
                return host.sizeThatFits(in: CGSize(width: WattSpacing.panelWidth, height: 8_000))
            }
            let baseline = fitted(nil)
            let measured = fitted(.ranked(rows, coverage: .appCoalitions))
            XCTAssertEqual(measured.width, baseline.width, accuracy: 1)
            XCTAssertGreaterThan(measured.height, baseline.height)
            XCTAssertLessThan(measured.height - baseline.height, 400)
        }
    }

    func testFailedComponentSampleReplacesPreviousRowsInBothThemes() {
        let pair = ComponentEstimatePair(acquisitionID: UUID(), startedAt: Date(), duration: 1,
                                         cpuWatts: 2, gpuWatts: 1, provenance: "Test")
        for theme in WattTheme.allCases {
            func fitted(_ failure: ServiceFailure?) -> CGSize {
                let view = StatusPanelView(reading: PowerReading.sampleCharging.presenting(nil),
                                           helperResponding: true, previousComponentEstimate: pair,
                                           componentSampleFailure: failure, onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore)
                    .environment(\.wattTheme, theme)
                let host = NSHostingController(rootView: view)
                return host.sizeThatFits(in: CGSize(width: WattSpacing.panelWidth, height: 8_000))
            }
            let previous = fitted(nil)
            let unavailable = fitted(.invalidData)
            XCTAssertEqual(unavailable.width, previous.width, accuracy: 1)
            XCTAssertLessThan(unavailable.height, previous.height,
                              "The failure row replaces the old two watt rows and stale label in \(theme)")
        }
    }

    func testMoreComponentRowsGrowTheDropdownInsteadOfScrolling() {
        let four = panelHost(reading: reading(count: 4))
        let eight = panelHost(reading: reading(count: 8))
        XCTAssertNil(StatusPanelModel(reading: reading(count: 8)).panelHeight)
        XCTAssertTrue(StatusPanelModel(reading: reading(count: 8)).showsComponentSection)
        XCTAssertGreaterThan(eight.fittingSize.height, four.fittingSize.height)
        assertDoesNotScroll(eight)
        print("STATUS_PANEL_LAYOUT rows4=\(four.fittingSize.height) rows8=\(eight.fittingSize.height)")
    }

    func testContentSizeMatchesThePanelUnlessTheScreenIsShorter() {
        let fitted = CGSize(width: 300, height: 640)
        XCTAssertEqual(StatusPanelMetrics.contentSize(fitting: fitted, visibleHeight: 900),
                       NSSize(width: WattSpacing.panelWidth, height: 640))
        XCTAssertFalse(StatusPanelMetrics.clampsToVisibleScreen(fitting: fitted, visibleHeight: 900))
        XCTAssertEqual(StatusPanelMetrics.contentSize(fitting: fitted, visibleHeight: 480),
                       NSSize(width: WattSpacing.panelWidth, height: 480))
        XCTAssertTrue(StatusPanelMetrics.clampsToVisibleScreen(fitting: fitted, visibleHeight: 480))
        XCTAssertEqual(StatusPanelMetrics.contentSize(fitting: fitted, visibleHeight: 0).height, 640)
        XCTAssertFalse(StatusPanelMetrics.clampsToVisibleScreen(fitting: fitted, visibleHeight: 0))
    }

    func testOpenDropdownResizesWhenComponentsToggles() {
        for theme in WattTheme.allCases {
            assertOpenDropdownResizesWhenComponentsToggles(theme: theme)
        }
    }

    private func assertOpenDropdownResizesWhenComponentsToggles(theme: WattTheme) {
        let originalTheme = WattThemeCenter.theme
        let originalAccent = WattThemeCenter.accent
        defer { WattThemeCenter.apply(theme: originalTheme, accent: originalAccent) }
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding.completed = true
        preferences.componentReadings = true
        preferences.theme = theme
        let store = PowerReadingStore.preview
        let router = AppRouter()
        router.settingsHelperSetup.service = FakeHelperService()
        let windowHost = NSHostingView(rootView: menu(preferences: preferences, store: store, router: router))
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 320, height: 200),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = windowHost
        defer { window.close() }
        window.orderFrontRegardless()
        windowHost.layoutSubtreeIfNeeded()
        StatusPanelMetrics.fit(windowHost)
        let visible = StatusPanelMetrics.visibleHeight(for: windowHost)
        let onFitted = windowHost.fittingSize
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).height,
                       StatusPanelMetrics.contentSize(fitting: onFitted, visibleHeight: visible).height,
                       accuracy: 1)

        preferences.componentReadings = false
        flushLayout()
        windowHost.layoutSubtreeIfNeeded()
        StatusPanelMetrics.fit(windowHost)
        let offFitted = windowHost.fittingSize
        XCTAssertGreaterThan(onFitted.height, offFitted.height)
        XCTAssertEqual(window.contentRect(forFrameRect: window.frame).height,
                       StatusPanelMetrics.contentSize(fitting: offFitted, visibleHeight: visible).height,
                       accuracy: 1)
        assertDoesNotScroll(windowHost)

        preferences.componentReadings = true
        flushLayout()
        let popover = NSPopover()
        popover.behavior = .transient
        popover.animates = false
        let controller = NSHostingController(rootView: menu(preferences: preferences, store: store, router: router))
        popover.contentViewController = controller
        StatusPanelAnchor.register(popover)
        let anchorWindow = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 320, height: 40),
                                    styleMask: [.borderless], backing: .buffered, defer: false)
        anchorWindow.isReleasedWhenClosed = false
        let anchor = NSView(frame: NSRect(x: 280, y: 8, width: 24, height: 24))
        anchorWindow.contentView = anchor
        defer { popover.performClose(nil); anchorWindow.close() }
        anchorWindow.orderFrontRegardless()
        popover.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .minY)
        controller.view.layoutSubtreeIfNeeded()
        StatusPanelMetrics.fit(controller.view)
        let popoverVisible = StatusPanelMetrics.visibleHeight(for: controller.view)
        let popoverOn = StatusPanelMetrics.fittedContentSize(of: controller) ?? controller.view.fittingSize
        XCTAssertEqual(popover.contentSize.height,
                       StatusPanelMetrics.contentSize(fitting: popoverOn, visibleHeight: popoverVisible).height,
                       accuracy: 1)
        preferences.componentReadings = false
        flushLayout()
        controller.view.layoutSubtreeIfNeeded()
        StatusPanelMetrics.fit(controller.view)
        let popoverOff = StatusPanelMetrics.fittedContentSize(of: controller) ?? controller.view.fittingSize
        XCTAssertGreaterThan(popoverOn.height, popoverOff.height)
        XCTAssertEqual(popover.contentSize.height,
                       StatusPanelMetrics.contentSize(fitting: popoverOff, visibleHeight: popoverVisible).height,
                       accuracy: 1)

        // An already-open popover must grow again, and measuring unchanged
        // content must keep the same host and content size.
        preferences.componentReadings = true
        flushLayout()
        controller.view.layoutSubtreeIfNeeded()
        StatusPanelMetrics.fit(controller.view)
        let grown = StatusPanelMetrics.fittedContentSize(of: controller) ?? controller.view.fittingSize
        XCTAssertGreaterThan(grown.height, popoverOff.height, theme.rawValue)
        XCTAssertEqual(grown.height, popoverOn.height, accuracy: 1, theme.rawValue)
        let live = controller.view
        let stableSize = popover.contentSize
        for _ in 0..<5 {
            StatusPanelMetrics.fit(live)
            XCTAssertTrue(controller.view === live)
            XCTAssertEqual(popover.contentSize, stableSize)
        }
    }

    func testPlatinumPanelWindowResizesWithItsLiveController() {
        let originalTheme = WattThemeCenter.theme
        let originalAccent = WattThemeCenter.accent
        defer { WattThemeCenter.apply(theme: originalTheme, accent: originalAccent) }
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.theme = .platinum
        preferences.onboarding.completed = true
        preferences.componentReadings = false
        let store = PowerReadingStore.preview
        let router = AppRouter()
        router.settingsHelperSetup.service = FakeHelperService()
        let controller = NSHostingController(rootView: menu(preferences: preferences, store: store, router: router))
        let panel = PlatinumStatusPanelWindow.orderFront(content: controller, anchoredTo: nil)
        defer { panel.dismiss(); panel.close() }
        flushLayout()
        StatusPanelMetrics.fit(controller.view)
        let compactSize = panel.frame.size

        preferences.componentReadings = true
        flushLayout()
        StatusPanelMetrics.fit(controller.view)
        XCTAssertGreaterThan(panel.frame.height, compactSize.height)

        preferences.componentReadings = false
        flushLayout()
        StatusPanelMetrics.fit(controller.view)
        XCTAssertEqual(panel.frame.height, compactSize.height, accuracy: 1)
    }

    func testLiveControllerMeasurementMatchesStandalonePanelContent() throws {
        let readings: [PowerReading] = [
            .sampleCharging, .sampleOnBattery, .sampleFullOnAdapter,
            .sampleChargingHold, .sampleInsufficientCharger, .sampleDesktopSystemDraw,
            .unavailable
        ]
        let states = readings.map {
            StatusPanelView(reading: $0, onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore)
        } + [
            StatusPanelView(reading: .sampleCharging, includesComponents: false, onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore),
            StatusPanelView(reading: .sampleCharging, setupIncomplete: true, onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore),
            StatusPanelView(reading: .sampleCharging, setupIncomplete: true, setupSaveFailed: true,
                            onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore),
            StatusPanelView(reading: .sampleCharging, lowPowerMode: .init(active: .low, control: .ready),
                            onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore),
            StatusPanelView(reading: .sampleCharging, lowPowerMode: .init(active: .low, control: .helperUpdateRequired,
                                                                      showsSetup: true, requestedEnabled: false),
                            onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore)
        ]
        for theme in WattTheme.allCases {
            for (index, state) in states.enumerated() {
                let tokens = theme == .platinum ? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false) : nil
                let panel = state
                    .environment(\.wattTheme, theme)
                    .environment(\.platinumTokens, tokens)
                let standalone = NSHostingView(rootView: panel)
                standalone.frame = NSRect(x: 0, y: 0, width: WattSpacing.panelWidth, height: 1)
                standalone.layoutSubtreeIfNeeded()
                let controller = NSHostingController(rootView: panel)
                let size = try XCTUnwrap(StatusPanelMetrics.fittedContentSize(of: controller))
                XCTAssertEqual(size.width, standalone.fittingSize.width, accuracy: 1, theme.rawValue)
                XCTAssertEqual(size.height, standalone.fittingSize.height, accuracy: 1, "\(theme.rawValue) state \(index)")
            }
        }
    }

    func testPanelMeasurementReusesItsHostingController() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("Features/MenuBar/Views/MenuBarRootView.swift"),
                                encoding: .utf8)
        let start = try XCTUnwrap(source.range(of: "extension NSHostingController: StatusPanelContentMeasuring"))
        let end = try XCTUnwrap(source.range(of: "private final class StatusPanelPopoverBox",
                                            range: start.upperBound..<source.endIndex))
        let measurement = source[start.lowerBound..<end.lowerBound]
        XCTAssertTrue(measurement.contains("sizeThatFits(in:"))
        XCTAssertFalse(measurement.contains("NSHostingView(rootView:"))
    }

    private func menu(preferences: PreferencesStore, store: PowerReadingStore, router: AppRouter) -> some View {
        MenuBarRootView()
            .environmentObject(router)
            .environmentObject(store)
            .environmentObject(preferences)
    }

    private func panelHost(componentReadingsEnabled: Bool = true,
                           includesComponents: Bool = true,
                           reading: PowerReading = .sampleCharging) -> NSHostingView<StatusPanelView> {
        let view = StatusPanelView(reading: reading, chargerDescription: "96 W USB-C charger",
                                   componentReadingsEnabled: componentReadingsEnabled,
                                   includesComponents: includesComponents,
                                   onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore)
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        return host
    }

    private func reading(count: Int) -> PowerReading {
        PowerReading(
            mode: .charging,
            watts: 42.1,
            battery: .init(batteryPercentage: 64, batteryState: .charging),
            telemetry: .init(components: (0..<count).map { PowerComponent(name: "Part \($0)", watts: Double($0) + 1) }, chargerWatts: 65, systemWatts: 22.9),
            observation: .init(detail: "full in about 38 min", timestamp: Date(timeIntervalSince1970: 1_700_000_000), capabilities: .init(battery: .available, charger: .available,
                                         systemDraw: .available, components: .available), source: .fixture)
        )
    }

    private var desktopReading: PowerReading {
        PowerReading(
            mode: .systemDraw,
            watts: nil,
            battery: .init(batteryState: .noBattery),
            telemetry: .init(components: [PowerComponent(id: "cpu", name: "CPU", watts: 14.6),
                                  PowerComponent(id: "gpu", name: "GPU", watts: 11.2),
                                  PowerComponent(id: "ssd", name: "SSD", watts: 1.9),
                                  PowerComponent(id: "other", name: "Other", watts: 10.5)], systemWatts: 38.2),
            observation: .init(detail: "No battery, so it’s all draw", timestamp: Date(timeIntervalSince1970: 1_700_000_000), capabilities: .init(battery: .unsupported, charger: .unsupported,
                                         systemDraw: .available, components: .available), source: .fixture)
        )
    }

    private func assertDoesNotScroll(_ host: NSView) {
        let fitted = host.fittingSize
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: fitted),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        host.frame = window.contentView?.bounds ?? .zero
        window.orderFrontRegardless()
        defer { window.orderOut(nil); window.close() }
        host.layoutSubtreeIfNeeded()
        func walk(_ candidate: NSView) {
            if let scroll = candidate as? NSScrollView {
                let content = scroll.documentView?.frame.height ?? 0
                let visible = scroll.contentView.bounds.height
                XCTAssertLessThanOrEqual(content, visible + 1,
                                        "dropdown content scrolls by \(content - visible)")
            }
            candidate.subviews.forEach(walk)
        }
        walk(host)
    }

    private func flushLayout() {
        RunLoop.current.run(until: Date().addingTimeInterval(0.2))
    }
}
