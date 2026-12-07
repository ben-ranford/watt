import AppKit
import SwiftUI
import XCTest
@testable import Watt

@MainActor
final class WhatsNewTests: XCTestCase {
    private let notes = "### Changes\n\n* staged rollout\n* what’s new"

    func testFreshInstallAndSameVersionStayQuiet() throws {
        let store = WhatsNewStore(storage: InMemoryStorage())
        XCTAssertEqual(try store.launch("1.2.0"), .suppress)
        XCTAssertEqual(store.record()?.launchedVersion, "1.2.0")
        XCTAssertNil(store.record()?.presentedVersion)
        XCTAssertEqual(try store.launch("1.2.0"), .suppress)
    }

    func testUpdateShowsOnceAndASecondLaunchStaysQuietWithoutDismiss() throws {
        let store = WhatsNewStore(storage: InMemoryStorage())
        XCTAssertEqual(try store.launch("1.2.0"), .suppress)
        XCTAssertEqual(try store.launch("1.3.0"), .show)
        XCTAssertEqual(try store.launch("1.3.0"), .show, "a crash before the window appears can show it next time")
        try store.markAppeared(current: "1.3.0")
        XCTAssertEqual(store.record()?.presentedVersion, "1.3.0")
        XCTAssertEqual(try store.launch("1.3.0"), .suppress)
        XCTAssertEqual(try store.launch("1.4.0"), .show)
    }

    func testRouterShowsWhatsNewOnceAfterAnUpdateEvenIfItWasNotDismissed() {
        let router = AppRouter(whatsNewStorage: InMemoryStorage())
        var routes: [AppDestination] = []
        router.present = { routes.append($0) }

        router.considerWhatsNew(version: "1.2.0", notes: notes, onboardingComplete: true)
        router.considerWhatsNew(version: "1.2.0", notes: notes, onboardingComplete: true)
        XCTAssertEqual(routes, [])

        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: true)
        XCTAssertEqual(routes, [.whatsNew])
        XCTAssertEqual(router.whatsNewPresentation?.version, "1.3.0")
        XCTAssertEqual(router.whatsNewPresentation?.notes, notes)
        router.whatsNewDidAppear()
        routes.removeAll()

        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: true)
        XCTAssertEqual(routes, [], "the second launch must stay quiet when the first one was not dismissed")

        router.showInstalledReleaseNotes()
        XCTAssertEqual(routes, [.whatsNew])
    }

    func testAFreshInstallDoesNotShowAndAnIncompleteSetupWaits() {
        let router = AppRouter(whatsNewStorage: InMemoryStorage())
        var routes: [AppDestination] = []
        router.present = { routes.append($0) }
        router.considerWhatsNew(version: "1.2.0", notes: notes, onboardingComplete: false)
        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: false)
        XCTAssertEqual(routes, [])
        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: true)
        XCTAssertEqual(routes, [.whatsNew])
    }

    func testAnUpdateWithoutNotesDoesNotKeepAsking() {
        let router = AppRouter(whatsNewStorage: InMemoryStorage())
        var routes: [AppDestination] = []
        router.present = { routes.append($0) }
        router.considerWhatsNew(version: "1.2.0", notes: nil, onboardingComplete: true)
        router.considerWhatsNew(version: "1.3.0", notes: "   ", onboardingComplete: true)
        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: true)
        XCTAssertEqual(routes, [])
    }


    func testBlankCurrentAndAPresentedVersionStayQuiet() throws {
        XCTAssertEqual(WhatsNewCenter.evaluate(current: "  ", record: nil).action, .suppress)
        XCTAssertNil(WhatsNewCenter.evaluate(current: "", record: nil).persist)
        let presented = WhatsNewRecord(launchedVersion: "1.2.0", presentedVersion: "1.4.0")
        let evaluation = WhatsNewCenter.evaluate(current: "1.4.0", record: presented)
        XCTAssertEqual(evaluation.action, .suppress)
        XCTAssertEqual(evaluation.persist?.launchedVersion, "1.4.0")
        XCTAssertEqual(evaluation.persist?.presentedVersion, "1.4.0")
        let storage = InMemoryStorage()
        try storage.write(Data("not-json".utf8), key: WhatsNewStore.storageKey)
        let store = WhatsNewStore(storage: storage)
        XCTAssertNil(store.record())
        XCTAssertEqual(try store.launch("1.5.0"), .suppress)
        storage.failWrites = true
        XCTAssertThrowsError(try store.markAppeared(current: "1.5.0")) { error in
            XCTAssertEqual(error as? ServiceFailure, .persistence)
        }
    }

    func testVersionChangePlaysTheBoltOnceWhenWhatsNewFinishesAndARelaunchDoesNot() {
        let storage = seededStorage()
        let strike = WhatsNewRecordingStrike()
        let log = DestinationLog()
        let router = makeRouter(storage: storage, strike: strike, log: log)

        router.showSettings()
        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: true)
        XCTAssertEqual(strike.plays, 0, "What's New appearing does not play the bolt")
        router.whatsNewDidAppear()
        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: true)
        XCTAssertEqual(log.routes, [.settings, .whatsNew])
        XCTAssertEqual(strike.plays, 0, "Recording the appearance does not play the bolt")

        var dismissals = 0
        WhatsNewView.finish(router: router, strike: strike, request: idleRequest) { dismissals += 1 }
        XCTAssertEqual(strike.plays, 1)
        XCTAssertEqual(dismissals, 0, "The window stays up until the bolt finishes")
        WhatsNewView.finish(router: router, strike: strike, request: idleRequest) { dismissals += 1 }
        XCTAssertEqual(strike.plays, 1, "A second Done while the bolt plays does not start another")
        XCTAssertEqual(dismissals, 0)
        strike.finish?()
        XCTAssertEqual(dismissals, 1)

        WhatsNewView.finish(router: router, strike: strike, request: idleRequest) { dismissals += 1 }
        XCTAssertEqual(strike.plays, 1, "After it has played, Done only closes")
        XCTAssertEqual(dismissals, 2)

        let laterStrike = WhatsNewRecordingStrike()
        let laterLog = DestinationLog()
        let relaunch = makeRouter(storage: storage, strike: laterStrike, log: laterLog)
        relaunch.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: true)
        relaunch.showSettings()
        relaunch.showInstalledReleaseNotes()
        WhatsNewView.finish(router: relaunch, strike: laterStrike, request: idleRequest) {}
        XCTAssertEqual(laterLog.routes, [.settings, .whatsNew])
        XCTAssertEqual(laterStrike.plays, 0, "A normal relaunch, Settings, and About do not play the bolt")

        let nextStrike = WhatsNewRecordingStrike()
        let nextLog = DestinationLog()
        let next = makeRouter(storage: storage, strike: nextStrike, log: nextLog)
        next.considerWhatsNew(version: "1.4.0", notes: notes, onboardingComplete: true)
        next.whatsNewDidAppear()
        WhatsNewView.finish(router: next, strike: nextStrike, request: idleRequest) {}
        XCTAssertEqual(nextLog.routes, [.whatsNew])
        XCTAssertEqual(nextStrike.plays, 1, "The next version plays the bolt once")
    }

    func testUpdateRelaunchRestoresSettingsWithoutPlayingAnotherBolt() {
        let storage = seededStorage()
        let strike = WhatsNewRecordingStrike()
        let log = DestinationLog()
        let router = makeRouter(storage: storage, strike: strike, log: log)
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding.completed = true
        preferences.onboarding.checkpoint = .livePanel
        router.pendingUpdateInterface = UpdateInterfaceSnapshot(panelOpen: true, settingsOpen: true)

        // Same order as launch: Settings for a completed setup, then What's New,
        // then the interface that was open when the update began.
        router.showSettings()
        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: preferences.onboarding.completed)
        router.whatsNewDidAppear()
        router.applyPendingUpdateInterface()
        XCTAssertEqual(log.routes, [.settings, .whatsNew, .settings, .statusPanel])
        XCTAssertEqual(strike.plays, 0, "Restoring Settings and the panel does not play the bolt")

        var dismissals = 0
        WhatsNewView.finish(router: router, strike: strike, request: idleRequest) { dismissals += 1 }
        XCTAssertEqual(strike.plays, 1)
        XCTAssertEqual(dismissals, 0)
        strike.finish?()
        XCTAssertEqual(dismissals, 1)

        router.pendingUpdateInterface = UpdateInterfaceSnapshot(panelOpen: false, settingsOpen: true)
        router.applyPendingUpdateInterface()
        WhatsNewView.finish(router: router, strike: strike, request: idleRequest) { dismissals += 1 }
        XCTAssertEqual(log.routes, [.settings, .whatsNew, .settings, .statusPanel, .settings])
        XCTAssertEqual(strike.plays, 1, "A later Settings restore does not play the bolt again")
        XCTAssertEqual(dismissals, 2)
    }

    func testOrdinaryLaunchDoesNotPlayTheBolt() {
        let storage = seededStorage()
        let appeared = AppRouter(whatsNewStorage: storage)
        appeared.present = { _ in }
        appeared.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: true)
        appeared.whatsNewDidAppear()

        let strike = WhatsNewRecordingStrike()
        let log = DestinationLog()
        let router = makeRouter(storage: storage, strike: strike, log: log)
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding.completed = true
        preferences.onboarding.checkpoint = .livePanel
        router.pendingUpdateInterface = UpdateInterfaceSnapshot(panelOpen: false, settingsOpen: true)
        router.launch(preferences: preferences)
        router.applyPendingUpdateInterface()
        XCTAssertFalse(log.routes.contains(.whatsNew))
        XCTAssertEqual(strike.plays, 0)
        WhatsNewView.finish(router: router, strike: strike, request: idleRequest) {}
        XCTAssertEqual(strike.plays, 0, "An ordinary launch has no What's New finish to play")
    }

    func testFreshInstallPlaysTheSetupBoltOnceAndDoesNotPlayWhatsNew() throws {
        try XCTSkipIf(NSScreen.screens.isEmpty, "Needs a display")
        let scheduler = WhatsNewStrikeScheduler()
        let controller = FinishSetupStrikeController(reduceMotion: { false }, scheduler: { scheduler }, haptics: {})
        let log = DestinationLog()
        let router = AppRouter(whatsNewStorage: InMemoryStorage())
        router.finishSetupStrike = controller
        router.present = { log.routes.append($0) }
        router.considerWhatsNew(version: "1.0.0", notes: notes, onboardingComplete: false)
        router.considerWhatsNew(version: "1.0.0", notes: notes, onboardingComplete: true)
        XCTAssertEqual(log.routes, [], "A fresh install does not show What's New")

        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding = .init(checkpoint: .allSet, helperOptIn: true)
        let host = makeHost()
        defer {
            scheduler.run()
            host.close()
        }
        var setupDismissals = 0
        var whatsNewDismissals = 0
        AllSetView.finish(preferences: preferences, router: router, strike: controller,
                          request: request(host: host)) { setupDismissals += 1 }
        XCTAssertEqual(controller.lastMode, .full)
        XCTAssertEqual(setupDismissals, 0, "Setup still waits for its bolt")
        let scheduled = scheduler.delays.count
        WhatsNewView.finish(router: router, strike: controller, request: request(host: host)) {
            whatsNewDismissals += 1
        }
        XCTAssertEqual(controller.lastMode, .full, "What's New must not take a second strike")
        XCTAssertEqual(scheduler.delays.count, scheduled)
        XCTAssertEqual(whatsNewDismissals, 1, "What's New just closes on a fresh install")
        XCTAssertEqual(setupDismissals, 0)
        scheduler.run(until: FinishSetupStrikeTimeline.dismiss)
        XCTAssertEqual(setupDismissals, 1, "The setup bolt still closes setup")
    }

    func testAnUpdateDuringSetupWaitsAndPlaysOnlyWhenWhatsNewFinishes() {
        let storage = InMemoryStorage()
        let strike = WhatsNewRecordingStrike()
        let log = DestinationLog()
        let router = makeRouter(storage: storage, strike: strike, log: log)
        router.considerWhatsNew(version: "1.2.0", notes: notes, onboardingComplete: false)
        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: false)
        XCTAssertEqual(log.routes, [])
        WhatsNewView.finish(router: router, strike: strike, request: idleRequest) {}
        XCTAssertEqual(strike.plays, 0, "Setup is still open, so What's New does not play")

        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: true)
        router.whatsNewDidAppear()
        XCTAssertEqual(log.routes, [.whatsNew])
        XCTAssertEqual(strike.plays, 0)
        WhatsNewView.finish(router: router, strike: strike, request: idleRequest) {}
        XCTAssertEqual(strike.plays, 1)
    }

    func testOpeningWhatsNewFromAboutDoesNotPlayTheBolt() {
        let strike = WhatsNewRecordingStrike()
        let router = AppRouter(whatsNewStorage: InMemoryStorage())
        router.finishSetupStrike = strike
        router.present = { _ in }
        router.showInstalledReleaseNotes()
        WhatsNewView.finish(router: router, strike: strike, request: idleRequest) {}
        XCTAssertEqual(strike.plays, 0)
    }

    func testAnUpdateWithoutNotesDoesNotPlayTheBolt() {
        let strike = WhatsNewRecordingStrike()
        let router = AppRouter(whatsNewStorage: InMemoryStorage())
        router.finishSetupStrike = strike
        router.present = { _ in }
        router.considerWhatsNew(version: "1.2.0", notes: nil, onboardingComplete: true)
        router.considerWhatsNew(version: "1.3.0", notes: "   ", onboardingComplete: true)
        WhatsNewView.finish(router: router, strike: strike, request: idleRequest) {}
        XCTAssertEqual(strike.plays, 0)
    }

    func testReduceMotionUsesTheExistingStaticGlowAndDoesNotRepeat() throws {
        try XCTSkipIf(NSScreen.screens.isEmpty, "Needs a display")
        let storage = seededStorage()
        let scheduler = WhatsNewStrikeScheduler()
        var haptics = 0
        let controller = FinishSetupStrikeController(reduceMotion: { true }, scheduler: { scheduler },
                                                    haptics: { haptics += 1 })
        let router = AppRouter(whatsNewStorage: storage)
        router.finishSetupStrike = controller
        router.present = { _ in }
        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: true)
        router.whatsNewDidAppear()
        let host = makeHost()
        let resting = host.frame.origin
        defer {
            scheduler.run()
            host.close()
        }
        var dismissals = 0
        WhatsNewView.finish(router: router, strike: controller, request: request(host: host)) { dismissals += 1 }
        XCTAssertEqual(controller.lastMode, .reduced)
        XCTAssertEqual(controller.state?.scene.reduced, true, "The existing static glow, not a new animation")
        XCTAssertEqual(scheduler.delays, [FinishSetupStrikeTimeline.reducedDismiss, FinishSetupStrikeTimeline.reducedEnd])
        XCTAssertEqual(haptics, 0)
        XCTAssertEqual(dismissals, 0)
        scheduler.run()
        XCTAssertEqual(dismissals, 1)
        XCTAssertEqual(haptics, 0)
        XCTAssertEqual(host.frame.origin, resting, "Reduce Motion does not shake the window")
        XCTAssertEqual(host.alphaValue, 1)
        XCTAssertNil(controller.overlay)

        WhatsNewView.finish(router: router, strike: controller, request: request(host: host)) { dismissals += 1 }
        XCTAssertEqual(controller.lastMode, .reduced, "A repeat must not start another strike")
        XCTAssertEqual(dismissals, 2)
        XCTAssertEqual(haptics, 0)
        XCTAssertNil(controller.overlay)
    }

    func testFullBoltReusesTheSetupTimelineIncludingTheMenuBarZap() throws {
        try XCTSkipIf(NSScreen.screens.isEmpty, "Needs a display")
        let screen = try XCTUnwrap(NSScreen.main)
        let visibleTop = screen.visibleFrame.maxY
        try XCTSkipIf(screen.frame.maxY - visibleTop < 2, "Menu bar is hidden on this display")
        let item = CGRect(x: screen.frame.maxX - 200, y: visibleTop, width: 60,
                          height: screen.frame.maxY - visibleTop)
        let placement = StatusItemPlacement(hasWindow: true, windowIsVisible: true, occlusionIsVisible: true,
                                            itemFrame: item, screenFrame: screen.frame, visibleFrame: screen.visibleFrame,
                                            auxiliaryTopLeft: nil, auxiliaryTopRight: nil)
        let storage = seededStorage()
        let scheduler = WhatsNewStrikeScheduler()
        var haptics = 0
        let controller = FinishSetupStrikeController(reduceMotion: { false }, scheduler: { scheduler },
                                                    haptics: { haptics += 1 })
        let router = AppRouter(whatsNewStorage: storage)
        router.finishSetupStrike = controller
        router.present = { _ in }
        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: true)
        router.whatsNewDidAppear()
        let host = makeHost()
        let resting = host.frame.origin
        defer {
            scheduler.run()
            host.close()
        }
        var dismissals = 0
        WhatsNewView.finish(router: router, strike: controller,
                            request: request(host: host, placement: { placement })) { dismissals += 1 }
        XCTAssertEqual(controller.lastMode, .full)
        XCTAssertNotNil(controller.state?.scene.arc, "The menu-bar zap is the setup arc")
        XCTAssertEqual(controller.state?.showsMenuBarArc, true)
        XCTAssertEqual(dismissals, 0, "The window stays through the bolt and the shockwave")
        let timeline = FinishSetupStrikeTimeline.self
        scheduler.run(until: timeline.impact + 0.1)
        XCTAssertEqual(haptics, 1)
        XCTAssertNotEqual(host.frame.origin, resting, "The window shakes on impact")
        scheduler.run(until: timeline.dismiss - 0.01)
        XCTAssertEqual(dismissals, 0)
        scheduler.run(until: timeline.dismiss)
        XCTAssertEqual(dismissals, 1, "The window closes when the setup strike says so")
        XCTAssertNotNil(controller.overlay, "The menu-bar zap keeps playing after the window closes")
        scheduler.run()
        XCTAssertNil(controller.overlay)
        XCTAssertEqual(haptics, 1)

        WhatsNewView.finish(router: router, strike: controller, request: request(host: host)) { dismissals += 1 }
        XCTAssertEqual(controller.lastMode, .full, "A repeat must not start another strike")
        XCTAssertEqual(dismissals, 2)
        XCTAssertEqual(haptics, 1)
    }

    func testDoneOnTheWhatsNewWindowStartsThatStrikeOnce() throws {
        let storage = seededStorage()
        let strike = WhatsNewRecordingStrike()
        let router = AppRouter(whatsNewStorage: storage)
        router.finishSetupStrike = strike
        router.present = { _ in }
        router.considerWhatsNew(version: "1.3.0", notes: notes, onboardingComplete: true)
        _ = NSApplication.shared
        let host = NSHostingView(rootView: WhatsNewScene().environmentObject(router))
        let window = NSWindow(contentRect: NSRect(x: 240, y: 240, width: 560, height: 360),
                              styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.makeKeyAndOrderFront(nil)
        host.layoutSubtreeIfNeeded()
        let committed = expectation(description: "SwiftUI installs Done")
        DispatchQueue.main.async { committed.fulfill() }
        wait(for: [committed], timeout: 2)
        host.layoutSubtreeIfNeeded()
        XCTAssertEqual(strike.plays, 0, "Showing the window does not play the bolt")

        try pressDone(in: host)
        XCTAssertEqual(strike.plays, 1)
        let frame = try XCTUnwrap(strike.requests.first?.doneButtonFrame, "The bolt aims at Done")
        XCTAssertGreaterThan(frame.width, 1)
        XCTAssertGreaterThan(frame.height, 1)
        try pressDone(in: host)
        XCTAssertEqual(strike.plays, 1, "Done again while the bolt plays does not start another")
        strike.finish?()
        try pressDone(in: host)
        XCTAssertEqual(strike.plays, 1, "After it has played, Done only closes")
    }

    private func seededStorage(version: String = "1.2.0") -> InMemoryStorage {
        let storage = InMemoryStorage()
        let seed = AppRouter(whatsNewStorage: storage)
        seed.present = { _ in }
        seed.considerWhatsNew(version: version, notes: notes, onboardingComplete: true)
        return storage
    }

    private func makeRouter(storage: InMemoryStorage, strike: any FinishSetupStrikePlaying,
                            log: DestinationLog) -> AppRouter {
        let router = AppRouter(whatsNewStorage: storage)
        router.finishSetupStrike = strike
        router.present = { log.routes.append($0) }
        return router
    }

    private var idleRequest: FinishSetupStrikeRequest {
        FinishSetupStrikeRequest(doneButtonFrame: nil, hostWindow: nil, statusItemPlacement: { nil })
    }

    private func makeHost() -> NSWindow {
        let screen = NSScreen.main?.frame ?? CGRect(x: 0, y: 0, width: 1440, height: 900)
        let window = NSWindow(contentRect: CGRect(x: screen.midX - 240, y: screen.midY - 160, width: 480, height: 320),
                              styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        return window
    }

    private func request(host: NSWindow?, placement: @escaping () -> StatusItemPlacement? = { nil }) -> FinishSetupStrikeRequest {
        let frame = host?.frame ?? (NSScreen.main?.frame ?? .zero)
        return FinishSetupStrikeRequest(doneButtonFrame: CGRect(x: frame.maxX - 97, y: frame.minY + 36, width: 65, height: 24),
                                        hostWindow: host, statusItemPlacement: placement)
    }

    /// SwiftUI's prominent Done is not always an NSButton in the subview tree.
    /// Press the control that publishes `whatsNew.done`, the same action a click takes.
    private func pressDone(in root: NSView) throws {
        var seen: Set<ObjectIdentifier> = []
        if press(identifier: "whatsNew.done", on: root, seen: &seen) { return }
        let identifiers = accessibilityIdentifiers(in: root)
        XCTFail("Done was not pressable. Identifiers: \(identifiers)")
    }

    private func press(identifier: String, on object: NSObject, seen: inout Set<ObjectIdentifier>) -> Bool {
        let token = ObjectIdentifier(object)
        guard seen.insert(token).inserted else { return false }
        if object.accessibilityIdentifier() == identifier {
            if let button = object as? NSButton {
                button.performClick(nil)
                return true
            }
            if object.accessibilityPerformPress() { return true }
        }
        let children = object.accessibilityChildren() as? [NSObject] ?? []
        if children.contains(where: { press(identifier: identifier, on: $0, seen: &seen) }) { return true }
        guard let view = object as? NSView else { return false }
        return view.subviews.contains { press(identifier: identifier, on: $0, seen: &seen) }
    }

    private func accessibilityIdentifiers(in root: NSView) -> [String] {
        var seen: Set<ObjectIdentifier> = []
        var found: [String] = []
        collectIdentifiers(on: root, seen: &seen, into: &found)
        return found
    }

    private func collectIdentifiers(on object: NSObject, seen: inout Set<ObjectIdentifier>, into found: inout [String]) {
        let token = ObjectIdentifier(object)
        guard seen.insert(token).inserted else { return }
        if let identifier = object.accessibilityIdentifier(), !identifier.isEmpty { found.append(identifier) }
        let children = object.accessibilityChildren() as? [NSObject] ?? []
        for child in children { collectIdentifiers(on: child, seen: &seen, into: &found) }
        guard let view = object as? NSView else { return }
        for subview in view.subviews { collectIdentifiers(on: subview, seen: &seen, into: &found) }
    }
}

@MainActor
private final class DestinationLog {
    var routes: [AppDestination] = []
}

@MainActor
private final class WhatsNewRecordingStrike: FinishSetupStrikePlaying {
    var plays = 0
    private(set) var requests: [FinishSetupStrikeRequest] = []
    var finish: (() -> Void)?

    func play(_ request: FinishSetupStrikeRequest, onDismiss: @escaping () -> Void) {
        plays += 1
        requests.append(request)
        finish = onDismiss
    }
}

/// Runs the existing strike schedule without waiting on the clock.
@MainActor
private final class WhatsNewStrikeScheduler: FinishSetupStrikeScheduling {
    private var pending: [(delay: TimeInterval, order: Int, work: () -> Void)] = []
    private var order = 0

    var delays: [TimeInterval] { pending.map(\.delay).sorted() }

    func schedule(after delay: TimeInterval, _ work: @escaping () -> Void) {
        pending.append((delay, order, work))
        order += 1
    }

    func run(until time: TimeInterval = .infinity) {
        while let next = pending.enumerated().filter({ $0.element.delay <= time })
            .min(by: { ($0.element.delay, $0.element.order) < ($1.element.delay, $1.element.order) }) {
            pending.remove(at: next.offset)
            next.element.work()
        }
    }
}
