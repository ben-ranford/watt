import AppKit
import SwiftUI
import XCTest
@testable import Watt

@MainActor
final class CarbonOfferRoutingTests: XCTestCase {
    func testExistingInstallOffersConfigurationWithoutReleaseNotesAndDefersRestore() async {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding = OnboardingState(checkpoint: .livePanel, completed: true)
        let router = AppRouter()
        var routes: [AppDestination] = []
        router.present = { routes.append($0) }
        router.configureCarbonOffers(preferences: preferences)
        router.pendingUpdateInterface = UpdateInterfaceSnapshot(panelOpen: true, settingsOpen: true)
        router.launch(preferences: preferences)
        XCTAssertEqual(routes, [.whatsNew])
        XCTAssertTrue(router.whatsNewCarbonOffer)
        router.applyPendingUpdateInterface()
        XCTAssertEqual(routes, [.whatsNew])
        XCTAssertTrue(router.presentPendingCarbonOffer())
        XCTAssertEqual(routes, [.whatsNew])
        router.whatsNewDidAppear()
        XCTAssertTrue(preferences.carbon.offerHandled)
        XCTAssertFalse(preferences.carbon.enabled)
        XCTAssertTrue(router.finishCarbonOffer())
        let restore = router.carbonOfferWindowDidClose()
        XCTAssertEqual(routes, [.whatsNew])
        XCTAssertNil(router.carbonOfferWindowDidClose())
        await restore?.value
        XCTAssertEqual(routes, [.whatsNew, .settings, .statusPanel])
        XCTAssertNil(router.pendingUpdateInterface)
    }

    func testCloseBeforeAppearanceCanRetryAndReplacementCancelsRestore() async {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding = OnboardingState(checkpoint: .livePanel, completed: true)
        let router = AppRouter()
        var routes: [AppDestination] = []
        router.present = { routes.append($0) }
        router.configureCarbonOffers(preferences: preferences)
        XCTAssertTrue(router.presentPendingCarbonOffer())
        XCTAssertNil(router.carbonOfferWindowDidClose(restoreDeferredInterface: false))
        XCTAssertFalse(router.whatsNewCarbonOffer)
        XCTAssertFalse(preferences.carbon.offerHandled)
        XCTAssertTrue(router.presentPendingCarbonOffer())
        router.whatsNewDidAppear()
        router.pendingUpdateInterface = UpdateInterfaceSnapshot(panelOpen: true, settingsOpen: false)
        let restore = router.carbonOfferWindowDidClose()
        router.showSettings()
        await restore?.value
        XCTAssertEqual(routes, [.whatsNew, .whatsNew, .settings])
        XCTAssertNil(router.pendingUpdateInterface)
    }

    func testLoginDefersOfferUntilDeliberateInteractionAndOnlyOnce() {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding = OnboardingState(checkpoint: .livePanel, completed: true)
        let router = AppRouter()
        var routes: [AppDestination] = []
        router.present = { routes.append($0) }
        router.configureCarbonOffers(preferences: preferences)
        router.launch(preferences: preferences, openedAtLogin: true)
        XCTAssertTrue(routes.isEmpty)
        XCTAssertFalse(preferences.carbon.offerHandled)
        router.reopen(preferences: preferences)
        XCTAssertEqual(routes, [.whatsNew])
        router.whatsNewDidAppear()
        router.carbonOfferWindowDidClose()
        XCTAssertFalse(preferences.carbon.enabled)
        XCTAssertFalse(router.presentPendingCarbonOffer())
        router.reopen(preferences: preferences)
        XCTAssertEqual(routes, [.whatsNew, .settings])
    }

    func testInitialOnboardingAndHandledOffersDoNotOpenWhatsNew() {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        let router = AppRouter()
        var routes: [AppDestination] = []
        router.present = { routes.append($0) }
        router.configureCarbonOffers(preferences: preferences)
        XCTAssertFalse(router.presentPendingCarbonOffer())
        XCTAssertTrue(preferences.markCarbonOfferHandled())
        preferences.onboarding = OnboardingState(checkpoint: .livePanel, completed: true)
        router.launch(preferences: preferences)
        XCTAssertFalse(routes.contains(.whatsNew))
        XCTAssertFalse(preferences.carbon.enabled)
    }
}

extension CarbonOfferRoutingTests {
    func testForecastLabelsExposeBothLondonClockChanges() throws {
        let formatter = ISO8601DateFormatter()
        func hour(_ start: String, _ end: String) throws -> CarbonForecastHour {
            CarbonForecastHour(start: try XCTUnwrap(formatter.date(from: start)),
                               end: try XCTUnwrap(formatter.date(from: end)), gramsPerKWh: 42)
        }
        let spring = try hour("2026-03-29T00:00:00Z", "2026-03-29T01:00:00Z")
        let followingSpring = try hour("2026-03-29T01:00:00Z", "2026-03-29T02:00:00Z")
        let autumn = try hour("2026-10-25T00:00:00Z", "2026-10-25T01:00:00Z")
        let followingAutumn = try hour("2026-10-25T01:00:00Z", "2026-10-25T02:00:00Z")
        for candidate in [spring, autumn] {
            XCTAssertNil(CarbonForecastLabel.sharedZone(hours: [candidate], region: .greatBritain))
        }
        XCTAssertNil(CarbonForecastLabel.sharedZone(hours: [followingSpring, spring], region: .greatBritain))
        XCTAssertNil(CarbonForecastLabel.sharedZone(hours: [followingAutumn, autumn], region: .greatBritain))
        XCTAssertEqual(CarbonForecastLabel.interval(spring, region: .greatBritain, sharedZone: nil), "29 Mar 00:00 GMT–02:00 BST")
        XCTAssertEqual(CarbonForecastLabel.interval(autumn, region: .greatBritain, sharedZone: nil), "25 Oct 01:00 BST–01:00 GMT")
        XCTAssertEqual(CarbonForecastLabel.sharedZone(hours: [followingSpring], region: .greatBritain), "BST")
        XCTAssertEqual(CarbonForecastLabel.sharedZone(hours: [followingAutumn], region: .greatBritain), "GMT")
        XCTAssertEqual(CarbonForecastLabel.interval(followingSpring, region: .greatBritain, sharedZone: nil), "29 Mar 02:00 BST–03:00 BST")
        XCTAssertEqual(CarbonForecastLabel.interval(followingAutumn, region: .greatBritain, sharedZone: nil), "25 Oct 01:00 GMT–02:00 GMT")
    }
}

extension CarbonOfferRoutingTests {
    func testOfferFooterDisplaysAdjacentSkipAndNextAtNativeWidth() throws {
        _ = NSApplication.shared
        let session = CarbonSession(preferences: PreferencesStore(storage: InMemoryStorage()),
                                    history: CarbonHistoryStore(), schedules: false)
        let host = NSHostingView(rootView: CarbonSetupView(session: session) { true })
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 380),
                              styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.1))

        var seen = Set<ObjectIdentifier>()
        func collect(_ object: Any) -> [any NSAccessibilityProtocol] {
            guard let element = object as? any NSAccessibilityProtocol,
                  seen.insert(ObjectIdentifier(element as AnyObject)).inserted else { return [] }
            return [element] + (element.accessibilityChildren() ?? []).flatMap(collect)
                + ((object as? NSView)?.subviews ?? []).flatMap(collect)
        }
        let elements = collect(host)
        try XCTSkipIf(!elements.contains { $0.accessibilityLabel() != nil },
                      "Test host did not expose native accessibility labels.")
        let skip = try XCTUnwrap(elements.first { $0.accessibilityIdentifier() == "carbon.skip" })
        let next = try XCTUnwrap(elements.first { $0.accessibilityIdentifier() == "carbon.next" })
        let skipFrame = skip.accessibilityFrame()
        let nextFrame = next.accessibilityFrame()
        XCTAssertFalse(skipFrame.isEmpty)
        XCTAssertFalse(nextFrame.isEmpty)
        XCTAssertLessThan(skipFrame.maxX, nextFrame.minX)
        XCTAssertLessThan(nextFrame.minX - skipFrame.maxX, 30)
        XCTAssertEqual(skipFrame.midY, nextFrame.midY, accuracy: 4)
        let contentFrame = window.convertToScreen(host.convert(host.bounds, to: nil))
        XCTAssertTrue(contentFrame.contains(skipFrame))
        XCTAssertTrue(contentFrame.contains(nextFrame))
    }
}

extension CarbonOfferRoutingTests {
    func testDatedHistoricalLabelsAndUnsupportedPanelTitle() throws {
        let formatter = ISO8601DateFormatter()
        let nsw = CarbonIntensityInterval(start: try XCTUnwrap(formatter.date(from: "2026-12-11T14:00:00Z")),
                                          end: try XCTUnwrap(formatter.date(from: "2026-12-12T14:00:00Z")),
                                          gramsPerKWh: 571.1)
        let gb = CarbonIntensityInterval(start: try XCTUnwrap(formatter.date(from: "2026-12-12T07:30:00Z")),
                                         end: try XCTUnwrap(formatter.date(from: "2026-12-12T08:00:00Z")),
                                         gramsPerKWh: 209)
        XCTAssertEqual(CarbonHistoricalLabel.value(nsw, region: .nsw), "571.1 gCO₂e/kWh")
        XCTAssertEqual(CarbonHistoricalLabel.period(nsw, region: .nsw), "12 Dec 2026 (AEST)")
        XCTAssertEqual(CarbonHistoricalLabel.value(gb, region: .greatBritain), "209 gCO₂/kWh")
        XCTAssertEqual(CarbonHistoricalLabel.period(gb, region: .greatBritain), "12 Dec 07:30–08:00 GMT · 2026")
        XCTAssertEqual(CarbonPanelSection.title(region: .nsw, availability: .unsupported, hasHours: false, lowerCarbon: false),
                       "Latest published intensity")
        XCTAssertEqual(CarbonPanelSection.title(region: .greatBritain, availability: .stale, hasHours: false, lowerCarbon: false),
                       "Forecast unavailable")
    }
}
