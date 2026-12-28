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

extension CarbonOfferRoutingTests {
    func testAEMOUpgradeDefersAtLoginAndSkipPreservesExistingConsent() {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding = OnboardingState(checkpoint: .livePanel, completed: true)
        var prior = CarbonPreferences()
        prior.region = .nsw
        prior.consent = true
        prior.historyEnabled = false
        prior.offerHandledVersion = 1
        XCTAssertTrue(preferences.updateCarbon(prior))

        let router = AppRouter()
        var routes: [AppDestination] = []
        router.present = { routes.append($0) }
        router.configureCarbonOffers(preferences: preferences)
        router.launch(preferences: preferences, openedAtLogin: true)
        XCTAssertTrue(routes.isEmpty)
        router.reopen(preferences: preferences)
        XCTAssertEqual(routes, [.whatsNew])
        router.whatsNewDidAppear()
        XCTAssertTrue(router.finishCarbonOffer())
        _ = router.carbonOfferWindowDidClose()
        XCTAssertTrue(preferences.carbon.enabled)
        XCTAssertEqual(preferences.carbon.region, .nsw)
        XCTAssertEqual(preferences.carbon.source, .aemo)
        XCTAssertFalse(preferences.carbon.historyEnabled)
        XCTAssertFalse(router.presentPendingCarbonOffer())
    }

    func testCarbonHistorySummaryReportsMeasuredEnergyCoverageAndZero() {
        let start = Date(timeIntervalSince1970: 1_800)
        let matched = CarbonEnergyBucket(region: .nsw, start: start, end: start.addingTimeInterval(300),
                                         wattHours: 12.4, coveredSeconds: 300, gramsPerKWh: 300,
                                         source: .openElectricity)
        let pending = CarbonEnergyBucket(region: .nsw, start: start.addingTimeInterval(300),
                                         end: start.addingTimeInterval(600), wattHours: 4.2, coveredSeconds: 300,
                                         gramsPerKWh: nil, source: .openElectricity)
        let summary = CarbonImpactSummary(buckets: [matched, pending])
        XCTAssertEqual(summary.grams ?? -1, 3.72, accuracy: 0.0001)
        XCTAssertEqual(summary.matchedWh, 12.4)
        XCTAssertEqual(summary.pendingWh, 4.2)
        XCTAssertEqual(summary.coverage ?? -1, 12.4 / 16.6, accuracy: 0.0001)
        XCTAssertNil(CarbonImpactSummary(buckets: [pending]).grams)
        var zero = matched
        zero.wattHours = 0
        XCTAssertEqual(CarbonImpactSummary(buckets: [zero]).grams, 0)
        XCTAssertNil(CarbonImpactSummary(buckets: [zero]).coverage)
        XCTAssertNotEqual(CarbonHistorySeries(region: .nsw, source: .aemo),
                          CarbonHistorySeries(region: .nsw, source: .openElectricity))
    }

    func testObservedTrendDoesNotConnectMissingIntervals() {
        let start = Date(timeIntervalSince1970: 1_800)
        func interval(_ offset: TimeInterval) -> CarbonIntensityInterval {
            .init(start: start.addingTimeInterval(offset), end: start.addingTimeInterval(offset + 300), gramsPerKWh: 300)
        }
        let points = CarbonIntensityTrend.points([interval(900), interval(0), interval(300)])
        XCTAssertEqual(points.map(\.segment), [1, 1, 2])
        let guidance = CarbonObservedGuidance(interval: interval(900), median: 450, lowerQuartile: 220,
                                               percentageChange: -33.33, isLowerCarbonWindow: false,
                                               trend: points.map(\.interval))
        XCTAssertEqual(CarbonObservedLabel.comparison(guidance), "33% below past 24h median")
        XCTAssertEqual(CarbonHistoricalLabel.value(interval(0), region: .nsw, source: .openElectricity), "300 gCO₂/kWh")
    }
}

extension CarbonOfferRoutingTests {
    func testLivePanelAndPersonalHistoryFitBothThemes() throws {
        _ = NSApplication.shared
        let end = Date(timeIntervalSince1970: 1_800_000_000)
        let clock = FakeWattClock(now: end.addingTimeInterval(300))
        let history = CarbonHistoryStore()
        let intervals = (0...288).map { index in
            let start = end.addingTimeInterval(Double(index - 289) * 300)
            return CarbonIntensityInterval(start: start, end: start.addingTimeInterval(300),
                                           gramsPerKWh: index == 288 ? 180 : Double(220 + index))
        }
        history.applyGrid(.init(
            region: .nsw,
            actuals: intervals,
            forecasts: [],
            forecastFetchedAt: nil,
            fetchedAt: clock.now,
            metadata: .init(source: .openElectricity, reconciliationFetchedAt: clock.now)
        ), at: clock.now, matchHistory: true)
        for offset in [-300.0, -240, 0, 60] {
            let timestamp = end.addingTimeInterval(offset)
            history.record(reading: .init(
                mode: .chargerInput,
                watts: nil,
                battery: .init(batteryState: .charging),
                telemetry: .init(chargerWatts: 60),
                observation: .init(timestamp: timestamp, capabilities: .init(charger: .available), source: .fixture)
            ),
                           region: .nsw, source: .openElectricity, at: timestamp)
        }
        let preferences = PreferencesStore(storage: InMemoryStorage())
        let session = CarbonSession(preferences: preferences, history: history, clock: clock, schedules: false)
        XCTAssertTrue(session.enable(region: .nsw, source: .openElectricity, acceptedCommunityTerms: true))
        XCTAssertTrue(session.isLowerCarbonWindow)

        func inspect<V: View>(_ view: V, name: String, width: CGFloat, maximumHeight: CGFloat,
                              theme: WattTheme, scheme: ColorScheme) throws {
            let tokens = PlatinumTokens.resolve(mode: scheme == .dark ? .blueDark : .blueLight,
                                                increaseContrast: false)
            let palette = theme == .platinum ? WattPalette.platinum(tokens) : WattPalette.standard
            let host = NSHostingView(rootView: view
                .padding(12)
                .frame(width: width)
                .background(palette.windowBackground)
                .environment(\.wattTheme, theme)
                .environment(\.platinumTokens, tokens)
                .environment(\.wattPalette, palette)
                .environment(\.colorScheme, scheme))
            host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
            let size = host.fittingSize
            XCTAssertEqual(size.width, width, accuracy: 1, name)
            XCTAssertGreaterThan(size.height, 100, name)
            XCTAssertLessThanOrEqual(size.height, maximumHeight, name)
            if let directory = ProcessInfo.processInfo.environment["WATT_CARBON_SCREENSHOT_DIR"] {
                host.frame = NSRect(origin: .zero, size: size)
                host.layoutSubtreeIfNeeded()
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                let path = URL(fileURLWithPath: directory, isDirectory: true)
                try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
                try data.write(to: path.appendingPathComponent(name + ".png"), options: .atomic)
            }
        }

        for theme in [WattTheme.standard, .platinum] {
            for scheme in [ColorScheme.light, .dark] {
                let name = "\(theme)-\(scheme)"
                try inspect(CarbonPanelSection(session: session), name: "panel-\(name)", width: 320,
                            maximumHeight: 260, theme: theme, scheme: scheme)
                let settings = VStack(alignment: .leading, spacing: 10) {
                    CarbonSettingsView(session: session)
                    Text("Carbon impact").font(.headline)
                    CarbonHistoryChartView(session: session)
                }
                try inspect(settings, name: "history-\(name)", width: 580, maximumHeight: 680,
                            theme: theme, scheme: scheme)
            }
        }
    }
}

private final class CarbonSetupLayoutState: ObservableObject {
    @Published var sourceStep = false
    @Published var source = CarbonDataSource.openElectricity
    @Published var accepted = false
    @Published var recordHistory = true
}

private struct CarbonSetupLayoutFixture: View {
    @ObservedObject var state: CarbonSetupLayoutState
    @Environment(\.wattTheme) private var theme

    var body: some View {
        CarbonSetupPage(minimumHeight: state.sourceStep ? 480 : 350) {
            if state.sourceStep {
                CarbonSourceChoice(region: .nsw, source: $state.source,
                                   acceptedCommunityTerms: $state.accepted, recordHistory: $state.recordHistory)
            } else {
                Text("Live carbon guidance").wattThemedFont(.title2.bold(), role: .systemEmphasized)
                Text("Choose a source for regional carbon guidance.")
            }
        } footer: {
            HStack(spacing: 12) {
                Spacer()
                if theme == .platinum {
                    PlatinumPushButton(title: "Skip") { () }
                    PlatinumPushButton(title: state.sourceStep ? "Enable" : "Next", prominent: true,
                                       enabled: !state.sourceStep || state.source != .openElectricity || state.accepted) { () }
                } else {
                    Button("Skip") { () }.buttonStyle(.bordered)
                    Button(state.sourceStep ? "Enable" : "Next") { () }.buttonStyle(.borderedProminent)
                        .disabled(state.sourceStep && state.source == .openElectricity && !state.accepted)
                }
            }
        }
        .wattThemedFont(.body, role: .application)
    }
}

extension CarbonOfferRoutingTests {
    func testNativeSetupWindowGrowsWhenSourceChoiceReplacesOffer() throws {
        _ = NSApplication.shared
        for theme in [WattTheme.standard, .platinum] {
            for scheme in [ColorScheme.light, .dark] {
                let state = CarbonSetupLayoutState()
                let tokens = PlatinumTokens.resolve(mode: scheme == .dark ? .blueDark : .blueLight, increaseContrast: false)
                let palette = theme == .platinum ? WattPalette.platinum(tokens) : WattPalette.standard
                let host = NSHostingView(rootView: CarbonSetupLayoutFixture(state: state)
                    .background(palette.windowBackground)
                    .environment(\.wattTheme, theme)
                    .environment(\.platinumTokens, tokens)
                    .environment(\.wattPalette, palette)
                    .environment(\.colorScheme, scheme))
                host.appearance = NSAppearance(named: scheme == .dark ? .darkAqua : .aqua)
                let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 480, height: 378),
                                      styleMask: [.titled, .closable], backing: .buffered, defer: false)
                window.identifier = NSUserInterfaceItemIdentifier("watt.onboarding")
                window.isReleasedWhenClosed = false
                defer { window.close() }
                window.contentView = host

                func pump() {
                    host.layoutSubtreeIfNeeded()
                    RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
                }
                pump()
                let initialHeight = window.contentRect(forFrameRect: window.frame).height
                XCTAssertLessThan(initialHeight, 480)

                state.sourceStep = true
                pump()
                let sourceHeight = window.contentRect(forFrameRect: window.frame).height
                XCTAssertGreaterThanOrEqual(sourceHeight, 480)
                XCTAssertGreaterThan(sourceHeight, initialHeight)
                XCTAssertGreaterThanOrEqual(host.bounds.height + 1, host.fittingSize.height)
                XCTAssertEqual(host.bounds.width, 480, accuracy: 1)

                if let directory = ProcessInfo.processInfo.environment["WATT_CARBON_SCREENSHOT_DIR"] {
                    let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                    host.cacheDisplay(in: host.bounds, to: bitmap)
                    let data = try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                    let path = URL(fileURLWithPath: directory, isDirectory: true)
                    try FileManager.default.createDirectory(at: path, withIntermediateDirectories: true)
                    try data.write(to: path.appendingPathComponent("source-choice-\(theme)-\(scheme).png"), options: .atomic)
                }

                state.source = .aemo
                pump()
                XCTAssertGreaterThanOrEqual(host.bounds.height + 1, host.fittingSize.height)
                state.source = .openElectricity
                state.accepted = true
                pump()
                XCTAssertGreaterThanOrEqual(host.bounds.height + 1, host.fittingSize.height)
                XCTAssertGreaterThanOrEqual(window.contentRect(forFrameRect: window.frame).height, 480)
            }
        }
    }
}
