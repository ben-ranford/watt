import AppKit
import SwiftUI
import XCTest
#if SWIFT_PACKAGE
import WattFixtures
#endif
#if canImport(WattMaintenanceShared)
import WattMaintenanceShared
#endif
@testable import Watt

@MainActor
final class J17CoachMarkTests: XCTestCase {
    #if DEBUG || SWIFT_PACKAGE
    func testExactCopyAndFixture() throws {
        XCTAssertEqual(CoachMarkView.title, "Watt? is up here")
        XCTAssertEqual(CoachMarkView.message, "Click it to see more, or right-click to change the number.")
        let fixture = try ScenarioRegistry.resolve("J1.7")
        XCTAssertEqual(fixture.story.node, "J1.7")
        XCTAssertEqual(fixture.story.status, "implemented")
        XCTAssertEqual(try FixtureLaunchSelection.story(fixture).smokeLaunchArguments(), ["--watt-fixture", "J1.7/base"])
        XCTAssertThrowsError(try ScenarioRegistry.resolve("J1.7", variant: "unavailable"))
    }
    #endif

    func testDoneThenGotItPersistsAndRoutesExactlyOnce() {
        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        preferences.onboarding = .init(checkpoint: .allSet, helperOptIn: true)
        preferences.displayMode = .charger
        preferences.openAtLogin = false
        let router = AppRouter()
        var destinations: [AppDestination] = []
        router.present = { destinations.append($0) }
        AllSetView.finish(preferences: preferences, router: router) { () }
        XCTAssertEqual(destinations, [.coachMark])
        CoachMarkView.acknowledge(preferences: preferences, router: router)
        CoachMarkView.acknowledge(preferences: preferences, router: router)
        XCTAssertEqual(destinations, [.coachMark, .statusPanel])
        let restored = PreferencesStore(storage: storage)
        XCTAssertEqual(restored.onboarding.checkpoint, .livePanel)
        XCTAssertTrue(restored.onboarding.completed)
        XCTAssertTrue(restored.onboarding.helperOptIn)
        XCTAssertEqual(restored.displayMode, .charger)
        XCTAssertFalse(restored.openAtLogin)
    }

    func testFailedPersistenceRetainsCoachMarkAndAllowsRetry() {
        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        preferences.onboarding = .init(checkpoint: .coachMark, completed: true)
        let router = AppRouter()
        var count = 0
        router.present = { _ in count += 1 }
        storage.failWrites = true
        CoachMarkView.acknowledge(preferences: preferences, router: router)
        XCTAssertEqual(count, 0)
        XCTAssertEqual(preferences.onboarding.checkpoint, .coachMark)
        XCTAssertEqual(preferences.persistenceFailure, .persistence)
        storage.failWrites = false
        CoachMarkView.acknowledge(preferences: preferences, router: router)
        XCTAssertEqual(count, 1)
        XCTAssertNil(preferences.persistenceFailure)
    }

    func testWrongCheckpointOrIncompleteSetupDoesNotRoute() {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        let router = AppRouter()
        router.present = { _ in XCTFail("Unexpected navigation") }
        for state in [OnboardingState(checkpoint: .coachMark), .init(checkpoint: .allSet, completed: true), .init(checkpoint: .livePanel, completed: true)] {
            preferences.onboarding = state
            CoachMarkView.acknowledge(preferences: preferences, router: router)
            XCTAssertEqual(preferences.onboarding, state)
        }
    }

    func testNativePopoverContractAndDismissalDoesNotAcknowledge() {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding = .init(checkpoint: .coachMark, completed: true)
        let router = AppRouter()
        router.present = { _ in XCTFail("Close is not acknowledgement") }
        let popover = CoachMarkView.makePopover(preferences: preferences, router: router)
        XCTAssertEqual(popover.behavior, .transient)
        XCTAssertNil(popover.appearance, "Production popover inherits system appearance")
        XCTAssertEqual(popover.contentSize, NSSize(width: 260, height: 136))
        XCTAssertNotNil(popover.contentViewController)
        popover.close()
        XCTAssertEqual(preferences.onboarding.checkpoint, .coachMark)
    }

    func testExistingPersistedCoachMarkDecodes() throws {
        let data = Data(#"{"checkpoint":"coachMark","completed":true,"helperOptIn":false}"#.utf8)
        XCTAssertEqual(try JSONDecoder().decode(OnboardingState.self, from: data).checkpoint, .coachMark)
    }

    func testEveryCheckpointIsAPageOrRoutedAway() {
        XCTAssertEqual(OnboardingCheckpoint.allCases.count, 10)
        for checkpoint in OnboardingCheckpoint.allCases {
            let incomplete = OnboardingState(checkpoint: checkpoint)
            let completed = OnboardingState(checkpoint: checkpoint, completed: true)
            switch checkpoint {
            case .welcome, .picker, .helperOffer, .approval, .preview, .allSet:
                XCTAssertNil(OnboardingWindowRouting.route(for: incomplete), "\(checkpoint) stays a setup page")
                XCTAssertEqual(OnboardingWindowRouting.route(for: completed), .completedSetup)
            case .coachMark:
                XCTAssertEqual(OnboardingWindowRouting.route(for: incomplete), .coachMark)
                XCTAssertEqual(OnboardingWindowRouting.route(for: completed), .coachMark)
            case .livePanel:
                XCTAssertEqual(OnboardingWindowRouting.route(for: incomplete), .livePanel)
                XCTAssertEqual(OnboardingWindowRouting.route(for: completed), .livePanel)
            case .welcomeClosed, .runningDefaults:
                XCTAssertEqual(OnboardingWindowRouting.route(for: incomplete), .deferredSetup)
                XCTAssertEqual(OnboardingWindowRouting.route(for: completed), .deferredSetup)
            }
        }
    }

    func testCompletedSetupNeverPresentsTheUnavailableStep() throws {
        let flow = try String(contentsOf: sourceURL("Features/Onboarding/Views/OnboardingFlowView.swift"), encoding: .utf8)
        XCTAssertFalse(flow.contains("This step"))
        XCTAssertFalse(flow.contains("isn’t available"))
        XCTAssertFalse(flow.contains("isn't available"))
        for checkpoint in OnboardingCheckpoint.allCases {
            let preferences = PreferencesStore(storage: InMemoryStorage())
            preferences.onboarding = .init(checkpoint: checkpoint, completed: true)
            let router = AppRouter()
            var destinations: [AppDestination] = []
            router.present = { destinations.append($0) }
            let window = host(preferences: preferences, router: router)
            defer { window.close() }
            flush()
            XCTAssertFalse(window.isVisible, "\(checkpoint) setup window stays up after setup is complete")
            XCTAssertFalse(window.isRestorable)
            XCTAssertFalse(destinations.contains(.onboarding))
            XCTAssertFalse(visibleTreeContains("This step"))
            switch checkpoint {
            case .coachMark:
                XCTAssertEqual(destinations, [.coachMark])
            case .livePanel:
                XCTAssertEqual(destinations, [.statusPanel])
            case .welcomeClosed, .runningDefaults:
                XCTAssertEqual(destinations, [.settings])
            case .welcome, .picker, .helperOffer, .approval, .preview, .allSet:
                XCTAssertEqual(destinations, [.settings])
            }
            XCTAssertEqual(preferences.onboarding.checkpoint, checkpoint)
            XCTAssertTrue(preferences.onboarding.completed)
        }
    }

    func testPlatinumLivePanelClosesTheSetupWindow() throws {
        let originalTheme = WattThemeCenter.theme
        let originalAccent = WattThemeCenter.accent
        defer { WattThemeCenter.apply(theme: originalTheme, accent: originalAccent) }

        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.theme = .platinum
        let savedState = OnboardingState(checkpoint: .livePanel, completed: true)
        preferences.onboarding = savedState
        let router = AppRouter()
        var destinations: [AppDestination] = []
        router.present = { destinations.append($0) }
        let window = host(preferences: preferences, router: router, origin: NSPoint(x: -10_000, y: -10_000))
        defer { window.close() }

        flush()
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isRestorable)
        XCTAssertEqual(destinations, [.statusPanel])
        XCTAssertEqual(preferences.onboarding, savedState)
        XCTAssertNil(OnboardingWindowRouting.page(for: savedState, finishStrikePlaying: false))
        XCTAssertEqual(OnboardingWindowRouting.page(for: savedState, finishStrikePlaying: true), .allSet)

        let platinum = try String(contentsOf: sourceURL("Features/Onboarding/Views/PlatinumOnboardingFlow.swift"), encoding: .utf8)
        XCTAssertFalse(platinum.contains("This step"))
    }

    func testSetupPageStaysAndPostSetupCheckpointsLeave() {
        let welcome = PreferencesStore(storage: InMemoryStorage())
        let welcomeRouter = AppRouter()
        var welcomeRoutes: [AppDestination] = []
        welcomeRouter.present = { welcomeRoutes.append($0) }
        let welcomeWindow = host(preferences: welcome, router: welcomeRouter)
        defer { welcomeWindow.close() }
        flush()
        XCTAssertTrue(welcomeWindow.isVisible)
        XCTAssertFalse(welcomeWindow.isRestorable)
        XCTAssertTrue(welcomeRoutes.isEmpty)
        XCTAssertEqual(welcome.onboarding.checkpoint, .welcome)

        let running = PreferencesStore(storage: InMemoryStorage())
        running.onboarding = .init(checkpoint: .runningDefaults)
        let runningRouter = AppRouter()
        var runningRoutes: [AppDestination] = []
        runningRouter.present = { runningRoutes.append($0) }
        let runningWindow = host(preferences: running, router: runningRouter)
        defer { runningWindow.close() }
        flush()
        XCTAssertFalse(runningWindow.isVisible)
        XCTAssertTrue(runningRoutes.isEmpty)
        XCTAssertEqual(running.onboarding.checkpoint, .runningDefaults)

        let deferred = PreferencesStore(storage: InMemoryStorage())
        deferred.onboarding = .init(checkpoint: .welcomeClosed, deferredSetupID: UUID())
        let deferredRouter = AppRouter()
        var deferredRoutes: [AppDestination] = []
        deferredRouter.present = { deferredRoutes.append($0) }
        let deferredWindow = host(preferences: deferred, router: deferredRouter)
        defer { deferredWindow.close() }
        flush()
        XCTAssertFalse(deferredWindow.isVisible)
        XCTAssertEqual(deferredRoutes, [.coachMark])
        XCTAssertEqual(deferred.onboarding.checkpoint, .welcomeClosed)
        XCTAssertNotNil(deferred.onboarding.deferredSetupID)
    }

    func testDeferredRouteMatchesLaunchAndDoesNotResumeThePages() {
        let pending = PreferencesStore(storage: InMemoryStorage())
        pending.onboarding = .init(checkpoint: .welcomeClosed, deferredSetupID: UUID())
        let pendingRouter = AppRouter()
        var pendingRoutes: [AppDestination] = []
        pendingRouter.present = { pendingRoutes.append($0) }
        OnboardingWindowRouting.perform(.deferredSetup, preferences: pending, router: pendingRouter)
        XCTAssertEqual(pendingRoutes, [.coachMark])
        XCTAssertEqual(pending.onboarding.checkpoint, .welcomeClosed)

        let quiet = PreferencesStore(storage: InMemoryStorage())
        quiet.onboarding = .init(checkpoint: .runningDefaults)
        let quietRouter = AppRouter()
        quietRouter.present = { _ in XCTFail("Running defaults stays quiet") }
        OnboardingWindowRouting.perform(.deferredSetup, preferences: quiet, router: quietRouter)
        XCTAssertEqual(quiet.onboarding.checkpoint, .runningDefaults)

        let done = PreferencesStore(storage: InMemoryStorage())
        done.onboarding = .init(checkpoint: .runningDefaults, completed: true)
        let doneRouter = AppRouter()
        var doneRoutes: [AppDestination] = []
        doneRouter.present = { doneRoutes.append($0) }
        OnboardingWindowRouting.perform(.deferredSetup, preferences: done, router: doneRouter)
        XCTAssertEqual(doneRoutes, [.settings])
        XCTAssertEqual(done.onboarding.checkpoint, .runningDefaults)
    }

    func testUpdateRelaunchPresentsTheCoachMarkNotTheSetupWindow() throws {
        let arguments = ["Watt", UpdateInstallRelaunch.argument, RelaunchPredecessor.argument, "5150"]
        XCTAssertFalse(LaunchMode.isHarness(arguments))
        XCTAssertEqual(MenuBarItemLaunch.plan(isHarnessLaunch: LaunchMode.isHarness(arguments)), .appKit)

        let app = try String(contentsOf: sourceURL("App/WattApp.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains(".defaultLaunchBehavior(.suppressed)"))
        XCTAssertTrue(app.contains(".restorationBehavior(.disabled)"))
        XCTAssertTrue(app.contains("#available(macOS 15, *)"))
        let flow = try String(contentsOf: sourceURL("Features/Onboarding/Views/OnboardingFlowView.swift"), encoding: .utf8)
        XCTAssertTrue(flow.contains("isRestorable = false"))

        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        preferences.onboarding = .init(checkpoint: .coachMark, completed: true)
        let router = AppRouter()
        var destinations: [AppDestination] = []
        router.present = { destinations.append($0) }
        router.launch(preferences: preferences)
        router.launch(preferences: preferences)
        XCTAssertEqual(destinations, [.coachMark])
        XCTAssertEqual(OnboardingWindowRouting.route(for: preferences.onboarding), .coachMark)

        let window = host(preferences: preferences, router: router)
        defer { window.close() }
        flush()
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(window.isRestorable)
        XCTAssertEqual(destinations, [.coachMark, .coachMark])
        XCTAssertFalse(visibleTreeContains("This step"))
        XCTAssertEqual(preferences.onboarding.checkpoint, .coachMark)
        XCTAssertEqual(PreferencesStore(storage: storage).onboarding.checkpoint, .coachMark)
    }

    func testAnchoredCoachMarkShowsGotItAndPersistsLivePanel() {
        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        preferences.onboarding = .init(checkpoint: .coachMark, completed: true)
        let router = AppRouter()
        var destinations: [AppDestination] = []
        router.present = { destinations.append($0) }
        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 240, height: 48),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let button = NSButton(frame: NSRect(x: 180, y: 8, width: 40, height: 24))
        let host = NSView(frame: window.contentView?.bounds ?? .zero)
        host.addSubview(button)
        window.contentView = host
        defer { window.close() }
        window.orderFrontRegardless()

        let popover = CoachMarkPlacement.show(preferences: preferences, router: router,
                                              button: button, existing: nil)
        defer { popover?.close() }
        XCTAssertNotNil(popover)
        XCTAssertEqual(popover?.isShown, true)
        XCTAssertEqual(popover?.contentSize, NSSize(width: WattSpacing.coachMarkWidth, height: WattSpacing.coachMarkHeight))
        XCTAssertEqual(preferences.onboarding.checkpoint, .coachMark)
        XCTAssertTrue(destinations.isEmpty)

        CoachMarkView.acknowledge(preferences: preferences, router: router)
        CoachMarkView.acknowledge(preferences: preferences, router: router)
        XCTAssertEqual(destinations, [.statusPanel])
        let restored = PreferencesStore(storage: storage)
        XCTAssertEqual(restored.onboarding.checkpoint, .livePanel)
        XCTAssertTrue(restored.onboarding.completed)
    }

    func testCoachMarkThatCannotBeShownStaysPending() {
        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        preferences.onboarding = .init(checkpoint: .coachMark, completed: true)
        let router = AppRouter()
        var destinations: [AppDestination] = []
        router.present = { destinations.append($0) }

        XCTAssertNil(CoachMarkPlacement.show(preferences: preferences, router: router,
                                             button: nil, existing: nil))
        XCTAssertTrue(destinations.isEmpty)
        XCTAssertEqual(PreferencesStore(storage: storage).onboarding.checkpoint, .coachMark)

        let loose = NSButton(frame: NSRect(x: 0, y: 0, width: 24, height: 24))
        XCTAssertNil(CoachMarkPlacement.show(preferences: preferences, router: router,
                                             button: loose, existing: nil))
        XCTAssertTrue(destinations.isEmpty)
        XCTAssertEqual(PreferencesStore(storage: storage).onboarding.checkpoint, .coachMark)

        let deferred = PreferencesStore(storage: InMemoryStorage())
        deferred.onboarding = .init(checkpoint: .welcomeClosed, deferredSetupID: UUID())
        let deferredRouter = AppRouter()
        deferredRouter.present = { _ in XCTFail("A deferred prompt is not Got It") }
        XCTAssertNil(CoachMarkPlacement.show(preferences: deferred, router: deferredRouter,
                                             button: nil, existing: nil))
        XCTAssertEqual(deferred.onboarding.checkpoint, .welcomeClosed)
        XCTAssertNotNil(deferred.onboarding.deferredSetupID)
    }

    func testCoachMarkWaitsUntilTheStatusButtonHasAWindow() async {
        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        preferences.onboarding = .init(checkpoint: .coachMark, completed: true)
        let router = AppRouter()
        router.present = { _ in XCTFail("Waiting for the menu bar is not Got It") }
        let button = NSButton(frame: NSRect(x: 0, y: 0, width: 28, height: 22))
        let attempt = CoachMarkShowAttempt()
        defer { attempt.cancel() }
        let retriedWithoutWindow = expectation(description: "retried while the button had no window")
        let presented = expectation(description: "presented after the button reached a window")
        var lookups = 0
        var shown: NSPopover?
        attempt.start(preferences: preferences, router: router,
                      button: {
                          lookups += 1
                          if lookups == 2 { retriedWithoutWindow.fulfill() }
                          return button
                      },
                      existing: { shown },
                      assign: { popover in
                          shown = popover
                          if popover?.isShown == true { presented.fulfill() }
                      })
        await fulfillment(of: [retriedWithoutWindow], timeout: 5)
        XCTAssertNil(shown)
        XCTAssertEqual(preferences.onboarding.checkpoint, .coachMark)

        let window = NSWindow(contentRect: NSRect(x: 40, y: 40, width: 120, height: 40),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let host = NSView(frame: window.contentView?.bounds ?? .zero)
        host.addSubview(button)
        window.contentView = host
        defer { shown?.close(); window.close() }
        window.orderFrontRegardless()
        await fulfillment(of: [presented], timeout: 5)
        XCTAssertEqual(shown?.isShown, true)
        XCTAssertEqual(preferences.onboarding.checkpoint, .coachMark)
        XCTAssertEqual(PreferencesStore(storage: storage).onboarding.checkpoint, .coachMark)
    }

    func testPlatinumCoachMarkWithoutAnchorStaysPendingAfterRetry() {
        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        preferences.theme = .platinum
        preferences.onboarding = .init(checkpoint: .coachMark, completed: true)
        let router = AppRouter()
        router.present = { _ in XCTFail("An unavailable anchor must not acknowledge onboarding") }

        let attempt = CoachMarkShowAttempt()
        defer { attempt.cancel() }
        var completedAttempt = false
        attempt.start(preferences: preferences, router: router, button: { nil },
                      existing: { nil }, assign: { XCTAssertNil($0) },
                      platinum: {
                          XCTAssertNil($0)
                          completedAttempt = true
                      })
        let deadline = Date(timeIntervalSinceNow: 5)
        while !completedAttempt, Date() < deadline {
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }

        XCTAssertTrue(completedAttempt)
        XCTAssertEqual(PreferencesStore(storage: storage).onboarding.checkpoint, .coachMark)
    }

    func testProductionStatusItemKeepsCoachMarkPendingOnUpdateRelaunch() {
        let arguments = ["Watt", UpdateInstallRelaunch.argument, RelaunchPredecessor.argument, "4242"]
        XCTAssertFalse(LaunchMode.isHarness(arguments))
        let storage = InMemoryStorage()
        let preferences = PreferencesStore(storage: storage)
        preferences.onboarding = .init(checkpoint: .coachMark, completed: true)
        let router = AppRouter()
        let existingSetup = Set(NSApplication.shared.windows.filter {
            $0.isVisible && $0.title == "Watt? Setup"
        }.map(ObjectIdentifier.init))
        let delegate = WattApplicationDelegate()
        defer { delegate.applicationWillTerminate(Notification(name: NSApplication.willTerminateNotification)) }
        delegate.installFallbackStatusItem(router: router, powerStore: .preview, preferences: preferences)
        let deadline = Date(timeIntervalSinceNow: 4)
        while Date() < deadline {
            if preferences.onboarding.checkpoint != .coachMark || coachMarkIsVisible() { break }
            RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.05))
        }

        let newSetup = NSApplication.shared.windows.filter {
            $0.isVisible && $0.title == "Watt? Setup" && !existingSetup.contains(ObjectIdentifier($0))
        }
        XCTAssertTrue(newSetup.isEmpty)
        XCTAssertFalse(visibleTreeContains("This step"))
        XCTAssertEqual(preferences.onboarding.checkpoint, .coachMark)
        let restored = PreferencesStore(storage: storage)
        XCTAssertEqual(restored.onboarding.checkpoint, .coachMark)
        XCTAssertTrue(restored.onboarding.completed)
    }

    private func sourceURL(_ path: String) -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent(path)
    }

    private func host(preferences: PreferencesStore, router: AppRouter,
                      origin: NSPoint = NSPoint(x: 60, y: 60)) -> NSWindow {
        let root = OnboardingFlowView()
            .environmentObject(router)
            .environmentObject(preferences)
            .environmentObject(PowerReadingStore.preview)
        let hosting = NSHostingView(rootView: root)
        let window = NSWindow(contentRect: NSRect(origin: origin, size: NSSize(width: 480, height: 320)),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isRestorable = true
        window.contentView = hosting
        window.orderFrontRegardless()
        hosting.layoutSubtreeIfNeeded()
        return window
    }

    private func flush() {
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.25))
    }

    private func coachMarkIsVisible() -> Bool {
        NSApplication.shared.windows.contains { window in
            guard window.isVisible else { return false }
            if String(describing: type(of: window)).contains("Popover") { return true }
            return viewTreeContains("onboarding.coachMark.gotIt", in: window.contentView)
                || viewTreeContains("Watt? is up here", in: window.contentView)
        }
    }

    private func visibleTreeContains(_ needle: String) -> Bool {
        NSApplication.shared.windows.contains { window in
            window.isVisible && viewTreeContains(needle, in: window.contentView)
        }
    }

    private func viewTreeContains(_ needle: String, in view: NSView?) -> Bool {
        guard let view else { return false }
        if let text = view as? NSTextField, text.stringValue.contains(needle) { return true }
        if let button = view as? NSButton, button.title.contains(needle) { return true }
        if view.accessibilityLabel()?.contains(needle) == true { return true }
        if view.accessibilityIdentifier().contains(needle) { return true }
        return view.subviews.contains { viewTreeContains(needle, in: $0) }
    }
}
