import AppKit
import SwiftUI
import XCTest
@testable import Watt

/// Hosts the production menu-bar fallback, the status-item bridge, and the
/// debug component gallery. Those paths stay idle when tests only construct models.
@MainActor
final class AppSurfaceCoverageTests: XCTestCase {
    func testFallbackStatusItemShowsEachDestinationAndFollowsTheReading() {
        _ = NSApplication.shared
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding.completed = true
        preferences.displayMode = .iconOnly
        preferences.showSymbol = true
        let store = PowerReadingStore(currentReading: .sampleCharging,
                                       clock: FakeWattClock(now: PowerReading.sampleCharging.timestamp))
        let router = AppRouter()
        let fallback = WattFallbackStatusItem(router: router, powerStore: store, preferences: preferences)
        fallback.install()
        assertStatusTitle("", preferences: preferences, store: store)
        fallback.uninstall()

        preferences.displayMode = .delta
        preferences.batteryPercentageStyle = .alone
        preferences.menuBarIcon = .battery
        fallback.install()
        defer { fallback.uninstall() }
        let button = assertStatusTitle("64%", preferences: preferences, store: store)
        XCTAssertNotNil(button?.image)
        XCTAssertEqual(button?.accessibilityIdentifier(), StatusItemAutosave.name)

        router.present(.statusPanel)
        XCTAssertTrue(router.statusPanelPresented)
        router.present(.settings)
        assertWindow(titled: SettingsRootView.title, widerThan: 200)
        preferences.onboarding = OnboardingState(checkpoint: .welcome)
        router.present(.onboarding)
        assertWindow(titled: "Watt? Setup", widerThan: 200)
        preferences.onboarding = OnboardingState(checkpoint: .coachMark, completed: true)
        router.present(.onboarding)
        pump()
        let finishedSetup = NSApp.windows.first { $0.title == "Watt? Setup" && $0.isVisible }
        XCTAssertLessThan(finishedSetup?.contentView?.fittingSize.width ?? 0, 80,
                          "A finished coach mark does not keep the setup window")
        router.present(.update)
        assertWindow(titled: "Watt? Update", widerThan: 100)
        router.showInstalledReleaseNotes()
        assertWindow(titled: "What’s New", widerThan: 100)
    }

    func testNativeCarbonOfferClosesAndRestoresOwnedSettingsOnce() async throws {
        _ = NSApplication.shared
        let originalTheme = WattThemeCenter.theme
        let originalAccent = WattThemeCenter.accent
        defer { WattThemeCenter.apply(theme: originalTheme, accent: originalAccent) }
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding = OnboardingState(checkpoint: .livePanel, completed: true)
        preferences.theme = .platinum
        let store = PowerReadingStore(currentReading: .unavailable, clock: FakeWattClock())
        let location = NativeCloseTestLocation()
        let session = CarbonSession(preferences: preferences, history: CarbonHistoryStore(),
                                    location: location, schedules: false)
        store.attachCarbonSession(session)
        let router = AppRouter()
        router.configureCarbonOffers(preferences: preferences)
        router.pendingUpdateInterface = UpdateInterfaceSnapshot(panelOpen: false, settingsOpen: true)
        let fallback = WattFallbackStatusItem(router: router, powerStore: store,
                                              preferences: preferences, openedAtLogin: true)
        fallback.install()
        defer { fallback.uninstall() }

        XCTAssertTrue(router.presentPendingCarbonOffer())
        for _ in 0..<8 { await Task.yield() }
        let offer = try XCTUnwrap(NSApp.windows.first { $0.title == "What’s New" && $0.isVisible })
        offer.contentView?.layoutSubtreeIfNeeded()
        for _ in 0..<8 { await Task.yield() }
        XCTAssertEqual(offer.titleVisibility, .hidden, "Native Platinum host applies document theme")
        await session.detectRegion()
        XCTAssertEqual(session.locationState, .suggested(.nsw))

        let unrelated = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: false)
        unrelated.isReleasedWhenClosed = false
        fallback.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: unrelated))
        XCTAssertTrue(router.whatsNewCarbonOffer)
        XCTAssertEqual(session.locationState, .suggested(.nsw))

        offer.close()
        XCTAssertFalse(router.whatsNewCarbonOffer)
        XCTAssertEqual(session.locationState, .idle)
        for _ in 0..<8 { await Task.yield() }
        let settings = try XCTUnwrap(NSApp.windows.first { $0.title == SettingsRootView.title && $0.isVisible })
        settings.contentView?.layoutSubtreeIfNeeded()
        for _ in 0..<8 { await Task.yield() }
        XCTAssertEqual(settings.titleVisibility, .hidden)
        XCTAssertFalse(router.presentPendingCarbonOffer())
        XCTAssertFalse(offer.isVisible)

        await session.detectRegion()
        // A late notification from the retired offer cannot cancel this location flow.
        fallback.windowWillClose(Notification(name: NSWindow.willCloseNotification, object: offer))
        XCTAssertEqual(session.locationState, .suggested(.nsw))
        settings.close()
        XCTAssertEqual(session.locationState, .idle)
    }

    func testPlatinumPainterPreservesSpecializedPopupCell() throws {
        let popup = NSPopUpButton(frame: .zero, pullsDown: false)
        popup.addItems(withTitles: ["Default", "Platinum"])
        popup.selectItem(at: 1)
        let original = try XCTUnwrap(popup.cell as? NSPopUpButtonCell)
        let tokens = PlatinumTokens.resolve(accent: .blue, colorScheme: .light, increaseContrast: false)
        PlatinumButtonPainter.apply(popup, tokens: tokens)
        XCTAssertTrue(popup.cell === original)
        XCTAssertEqual(popup.titleOfSelectedItem, "Platinum")

        let push = NSButton(title: "OK", target: nil, action: nil)
        PlatinumButtonPainter.apply(push, tokens: tokens)
        XCTAssertTrue(push.cell is PlatinumButtonCell)
    }

    func testUpdateHandoffKeepsTheNamedStatusItemUntilProcessExit() throws {
        _ = NSApplication.shared
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding.completed = true
        let store = PowerReadingStore(currentReading: .sampleCharging,
                                       clock: FakeWattClock(now: PowerReading.sampleCharging.timestamp))
        let router = AppRouter()
        let fallback = WattFallbackStatusItem(router: router, powerStore: store, preferences: preferences)
        fallback.install()
        defer { fallback.uninstall() }
        let announcement = MenuBarStatusLabel(reading: store.statusReading, preferences: preferences).accessibilityAnnouncement
        let button = try XCTUnwrap(statusButton(withTooltip: announcement))
        XCTAssertEqual(button.accessibilityIdentifier(), StatusItemAutosave.name)
        fallback.uninstall(preservingStatusItem: true)
        XCTAssertTrue(statusButton(withTooltip: announcement) === button)
        XCTAssertNil(WattIntentSession.statusPanelPresenter)
    }

    func testStatusAnchorInstallsTheProductionPathAndOpensSettings() {
        _ = NSApplication.shared
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding.completed = true
        let store = PowerReadingStore(currentReading: .unavailable, clock: FakeWattClock())
        let router = AppRouter()
        let delegate = WattApplicationDelegate()
        let host = NSHostingView(rootView: StatusAnchorHost(
            router: router, preferences: preferences, store: store, delegate: delegate,
            settingsOpened: FixtureCallbacks.ignore))
        host.frame = NSRect(x: 0, y: 0, width: 80, height: 24)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        let anchor = findAnchor(in: host)
        XCTAssertNotNil(anchor, "The status anchor is installed in the window")
        anchor?.install?()
        delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification))
        XCTAssertTrue(delegate.isTerminating)
        window.orderOut(nil)
    }

    func testGallerySpecimensAndPanelStatesLayOut() {
        _ = NSApplication.shared
        for scheme in [ColorScheme.light, ColorScheme.dark] {
            let gallery = layout(WattComponentGallery(colorScheme: scheme))
            XCTAssertGreaterThan(gallery.width, 200)
            XCTAssertGreaterThan(gallery.height, 200)
            for kind in WattReferenceSpecimen.Kind.allCases {
                let specimen = layout(WattReferenceSpecimen(kind: kind, colorScheme: scheme))
                XCTAssertGreaterThan(specimen.width, 120, "\(kind) \(scheme)")
                XCTAssertGreaterThan(specimen.height, 40, "\(kind) \(scheme)")
            }
        }

        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding.completed = true
        let router = AppRouter()
        let readings: [(String, PowerReading)] = [
            ("charging", .sampleCharging),
            ("desktop", .sampleDesktopSystemDraw),
            ("insufficient", .sampleInsufficientCharger),
            ("full", .sampleFullOnAdapter),
            ("hold", .sampleChargingHold),
            ("battery", .sampleOnBattery),
            ("none", .unavailable),
            ("components", .samplePerComponent)
        ]
        for (name, reading) in readings {
            let store = PowerReadingStore(currentReading: reading, clock: FakeWattClock(now: reading.timestamp))
            let size = layout(MenuBarRootView()
                .environmentObject(router)
                .environmentObject(store)
                .environmentObject(preferences))
            XCTAssertGreaterThan(size.width, 100, name)
            XCTAssertGreaterThan(size.height, 40, name)
        }

        preferences.onboarding = OnboardingState(checkpoint: .welcomeClosed, completed: false)
        let store = PowerReadingStore(currentReading: .sampleCharging,
                                       clock: FakeWattClock(now: PowerReading.sampleCharging.timestamp))
        let host = NSHostingView(rootView: MenuBarRootView()
            .environmentObject(router)
            .environmentObject(store)
            .environmentObject(preferences))
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 360, height: 420),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        pump()
        XCTAssertTrue(router.statusPanelPresented, "An unfinished setup still opens the live panel")
        window.close()

        for reason in [HelperUnavailableReason.missingBundle, .signingRequired, .verificationFailed,
                       .configurationFailed, .installationRequired] {
            router.settingsHelperSetup.unavailableReason = reason
            let size = layout(SettingsRootView()
                .environmentObject(preferences)
                .environmentObject(router)
                .environmentObject(store))
            XCTAssertGreaterThan(size.height, 40, "\(reason)")
        }
    }

    func testLivePanelHidesComponentsWithoutAHelperInBothThemes() {
        _ = NSApplication.shared
        let originalTheme = WattThemeCenter.theme
        let originalAccent = WattThemeCenter.accent
        defer { WattThemeCenter.apply(theme: originalTheme, accent: originalAccent) }
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding.completed = true
        preferences.componentReadings = true
        let router = AppRouter()
        let setup = router.settingsHelperSetup
        setup.unavailableReason = .installationRequired
        setup.installHelper = { nil }
        let reading = PowerReading.sampleCharging
        let store = PowerReadingStore(currentReading: reading, clock: FakeWattClock(now: reading.timestamp))
        let panel = MenuBarRootView()
            .environmentObject(router)
            .environmentObject(store)
            .environmentObject(preferences)

        for theme in WattTheme.allCases {
            preferences.theme = theme
            setup.installPresence = .notInstalled
            let absent = layout(panel)
            setup.installPresence = .unfinished
            let unfinished = layout(panel)
            XCTAssertGreaterThan(unfinished.height, absent.height, theme.rawValue)
        }
    }

    func testReviewedFixtureWindowsUseTheirSceneTitles() {
        _ = NSApplication.shared
        let windows: [(NSWindow, String)] = [
            (J31FixtureLaunch.makeWindow(), SettingsRootView.title),
            (J33FixtureLaunch.makeWindow(), "Watt? Update"),
            (J103FixtureLaunch.makeWindow(), "Software Update"),
            (J105FixtureLaunch.makeWindow(), "Software Update"),
            (J106FixtureLaunch.makeWindow(), "Software Update"),
            (J107FixtureLaunch.makeWindow(), "Software Update")
        ]
        pump(0.2)
        for (window, title) in windows {
            defer { window.close() }
            XCTAssertEqual(window.title, title)
            window.contentView?.layoutSubtreeIfNeeded()
            XCTAssertGreaterThan(window.contentView?.fittingSize.width ?? 0, 40, title)
        }
        let notes = UpdateReleaseNotes.blocks("# \tTitle\n\n+ kept\n1) first\n2.\tsecond\nnot a heading ######\n")
        XCTAssertEqual(notes.map(\.kind), [.heading(1), .bullet, .bullet, .bullet, .paragraph])
        XCTAssertEqual(notes[1].marker, "•")
        XCTAssertEqual(notes[2].marker, "1)")
        XCTAssertEqual(notes[2].spoken, "1) first")
        XCTAssertFalse(UpdateReleaseNotes.isAcceptable(String(repeating: "a", count: UpdateReleaseNotes.maximumUTF8Length + 1)))
    }

    func testDeferredSetupAndNotificationPromptStaySingleUse() async {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding = OnboardingState(checkpoint: .welcomeClosed, completed: false)
        let router = AppRouter()
        var opened: [AppDestination] = []
        router.present = { opened.append($0) }
        XCTAssertTrue(router.resumeDeferredSetup(preferences: preferences))
        XCTAssertEqual(preferences.onboarding.checkpoint, .helperOffer)
        XCTAssertEqual(opened, [.onboarding])
        XCTAssertFalse(router.resumeDeferredSetup(preferences: preferences))

        let presentation = router.beginUninstallPresentation()
        XCTAssertTrue(router.canRequestUninstall(presentation: presentation, removing: false))
        XCTAssertFalse(router.canRequestUninstall(presentation: UUID(), removing: false))
        XCTAssertTrue(router.requestUninstall(presentation: presentation, removing: false))
        XCTAssertFalse(router.canRequestUninstall(presentation: presentation, removing: false))

        let bridge = ScriptedNotificationBridge(current: .notDetermined, granted: .denied)
        router.notificationBridge = bridge
        await router.authorizeNotifications(automatic: true)
        await router.authorizeNotifications(automatic: true)
        XCTAssertEqual(bridge.requests, 1)
        XCTAssertEqual(router.notificationAuthorization, .denied)
        await router.authorizeNotifications(automatic: false)
        XCTAssertEqual(bridge.requests, 2)
    }

    private func assertWindow(titled title: String, widerThan width: CGFloat) {
        pump()
        let window = NSApp.windows.first { $0.title == title && $0.isVisible }
        XCTAssertNotNil(window, title)
        window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(window?.contentView?.fittingSize.width ?? 0, width, title)
    }

    private func layout<V: View>(_ view: V) -> NSSize {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 720, height: 1100)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    private func pump(_ seconds: TimeInterval = 0.05) {
        // The status button is written on the main queue's common modes.
        // Waiting on an expectation here stalls the SwiftPM test process.
        let spins = max(4, Int(seconds / 0.01))
        for _ in 0..<spins {
            RunLoop.main.run(mode: .common, before: Date().addingTimeInterval(0.01))
        }
    }

    @discardableResult
    private func assertStatusTitle(_ title: String, preferences: PreferencesStore, store: PowerReadingStore) -> NSStatusBarButton? {
        let announcement = MenuBarStatusLabel(reading: store.statusReading, preferences: preferences).accessibilityAnnouncement
        let button = statusButton(withTooltip: announcement)
        XCTAssertNotNil(button, "The fallback installs a status button")
        XCTAssertEqual(button?.title, title)
        return button
    }

    private func findAnchor(in view: NSView) -> StatusAnchorView? {
        if let anchor = view as? StatusAnchorView { return anchor }
        for subview in view.subviews {
            if let anchor = findAnchor(in: subview) { return anchor }
        }
        return nil
    }

    private func statusButton(withTooltip tooltip: String) -> NSStatusBarButton? {
        for window in NSApp.windows {
            if let button = findStatusButton(in: window.contentView), button.toolTip == tooltip {
                return button
            }
        }
        return nil
    }

    private func findStatusButton(in view: NSView?) -> NSStatusBarButton? {
        guard let view else { return nil }
        if let button = view as? NSStatusBarButton { return button }
        for subview in view.subviews {
            if let button = findStatusButton(in: subview) { return button }
        }
        return nil
    }
}

private struct StatusAnchorHost: View {
    @Environment(\.openWindow) private var openWindow
    let router: AppRouter
    let preferences: PreferencesStore
    let store: PowerReadingStore
    let delegate: WattApplicationDelegate
    let settingsOpened: () -> Void

    var body: some View {
        StatusItemAdapter(router: router, preferences: preferences, powerStore: store,
                          applicationDelegate: delegate, openWindow: openWindow, openSettings: settingsOpened)
            .frame(width: 20, height: 20)
    }
}

@MainActor
private final class ScriptedNotificationBridge: NotificationBridge {
    var current: NotificationAuthorization
    var granted: NotificationAuthorization
    private(set) var requests = 0

    init(current: NotificationAuthorization, granted: NotificationAuthorization) {
        self.current = current
        self.granted = granted
    }

    func authorization() async -> NotificationAuthorization { current }

    func requestAuthorization() async -> ServiceOutcome<NotificationAuthorization> {
        requests += 1
        current = granted
        return .success(granted)
    }

    func deliver(identifier _: String, title _: String, body _: String) async -> ServiceOutcome<Bool> {
        .success(false)
    }
}


@MainActor
private final class NativeCloseTestLocation: CarbonLocationDetecting {
    func detect() async -> CarbonRegion? { .nsw }
    func cancel() { () }
}
