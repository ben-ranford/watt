import AppKit
import SwiftUI
import XCTest
@testable import Watt

/// The Settings window stays short enough for a small laptop and scrolls
/// when the form is taller than that window.
@MainActor
final class SettingsWindowLayoutTests: XCTestCase {
    private let menuBar: CGFloat = 37
    private let titleBar: CGFloat = 28
    private let dock: CGFloat = 70
    private let margin: CGFloat = 16

    func testCappedHeightFitsASmallLaptop() {
        for screen in [CGFloat(900), 956] {
            let room = screen - menuBar - titleBar - dock - margin
            XCTAssertLessThanOrEqual(WattSpacing.settingsContentHeight, room, "screen \(screen)")
        }
        XCTAssertEqual(WattSpacing.settingsWidth, 580)
    }

    func testFullSettingsUsesTheCapAndScrollsItsContent() throws {
        let fitted = try layout()
        XCTAssertEqual(fitted.size.width, WattSpacing.settingsWidth, accuracy: 1)
        XCTAssertEqual(fitted.size.height, WattSpacing.settingsContentHeight, accuracy: 1)
        XCTAssertEqual(fitted.minimum.width, WattSpacing.settingsWidth, accuracy: 1)
        XCTAssertEqual(fitted.minimum.height, WattSpacing.settingsContentHeight, accuracy: 1)
        try assertScrollsVerticallyWithoutHorizontalClip(fitted)
    }

    func testHelperStatesStayInsideTheCappedWindow() async throws {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        let cases: [(String, HelperInstallPresence?, Bool)] = [
            ("Not installed", .notInstalled, false),
            ("Not finished", .unfinished, false),
            ("Other copy", .otherCopy, false),
            ("Off", nil, false),
            ("On", nil, true),
        ]
        for (title, presence, turnOn) in cases {
            let router = AppRouter(updateService: FakeUpdateService())
            let setup = router.settingsHelperSetup
            if let presence {
                setup.unavailableReason = .installationRequired
                setup.installPresence = presence
                setup.installHelper = { nil }
            } else {
                let service = FakeHelperService()
                service.status = turnOn ? .connected : .absent
                service.registrationOutcome = .success(.connected)
                setup.service = service
                if turnOn {
                    await setup.turnOn(preferences: preferences)
                } else {
                    await setup.refreshStatus(preferences: preferences)
                }
            }
            XCTAssertEqual(setup.statusTitle, title)
            let fitted = try layout(router: router, preferences: preferences)
            XCTAssertEqual(fitted.size.width, WattSpacing.settingsWidth, accuracy: 1, title)
            XCTAssertEqual(fitted.size.height, WattSpacing.settingsContentHeight, accuracy: 1, title)
            try assertScrollsVerticallyWithoutHorizontalClip(fitted, title)
        }
    }

    func testBatteryRowsAndDesktopLayoutStayInsideTheWindow() throws {
        let withBattery = try layout(reading: .sampleCharging)
        let desktop = try layout(reading: desktopReading())
        for fitted in [withBattery, desktop] {
            XCTAssertEqual(fitted.size.width, WattSpacing.settingsWidth, accuracy: 1)
            XCTAssertEqual(fitted.size.height, WattSpacing.settingsContentHeight, accuracy: 1)
            try assertScrollsVerticallyWithoutHorizontalClip(fitted)
        }
        let withLabels = labels(in: withBattery.host)
        let withoutLabels = labels(in: desktop.host)
        try XCTSkipIf(withLabels.isEmpty || withoutLabels.isEmpty,
                      "Native SwiftUI host exposes no AX labels in this test process.")
        XCTAssertTrue(withLabels.contains("Show battery percentage"))
        XCTAssertTrue(withLabels.contains("Menu bar icon"))
        XCTAssertFalse(withoutLabels.contains("Show battery percentage"))
        XCTAssertFalse(withoutLabels.contains("Menu bar icon"))
    }

    func testLargeAccessibilityTextScrollsWithoutHorizontalClip() throws {
        for size in [DynamicTypeSize.xxxLarge, .accessibility3, .accessibility5] {
            let fitted = try layout(dynamicType: size)
            XCTAssertEqual(fitted.size.width, WattSpacing.settingsWidth, accuracy: 1, "\(size)")
            XCTAssertEqual(fitted.size.height, WattSpacing.settingsContentHeight, accuracy: 1, "\(size)")
            try assertScrollsVerticallyWithoutHorizontalClip(fitted, "\(size)")
        }
    }

    func testExcerptWindowsKeepTheirOwnHeight() {
        let relaunch = NSHostingView(rootView: configured(SettingsRootView(relaunchExcerpt: true)))
        relaunch.layoutSubtreeIfNeeded()
        XCTAssertEqual(relaunch.fittingSize.width, WattSpacing.settingsExcerptWidth, accuracy: 1)
        XCTAssertGreaterThan(relaunch.fittingSize.height, 0)
        XCTAssertLessThan(relaunch.fittingSize.height, WattSpacing.settingsContentHeight)

        let helper = NSHostingView(rootView: configured(SettingsRootView(helperExcerpt: true)))
        helper.layoutSubtreeIfNeeded()
        XCTAssertEqual(helper.fittingSize.width, WattSpacing.settingsExcerptWidth, accuracy: 1)
        XCTAssertEqual(helper.fittingSize.height, WattSpacing.settingsExcerptHeight, accuracy: 1)
    }

    private struct FittedSettings {
        var host: NSHostingView<AnyView>
        var size: NSSize
        var minimum: NSSize
        var scroll: NSScrollView
    }

    private func layout(reading: PowerReading = .sampleCharging,
                        router: AppRouter? = nil,
                        preferences: PreferencesStore? = nil,
                        dynamicType: DynamicTypeSize = .large) throws -> FittedSettings {
        let store = PowerReadingStore(currentReading: reading, clock: FakeWattClock(now: reading.timestamp))
        let view = configured(
            SettingsRootView()
                .environment(\.dynamicTypeSize, dynamicType),
            router: router,
            preferences: preferences,
            store: store)
        let host = NSHostingView(rootView: view)
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        let minimumHost = NSHostingView(rootView: view)
        minimumHost.sizingOptions = .minSize
        minimumHost.invalidateIntrinsicContentSize()
        minimumHost.layoutSubtreeIfNeeded()
        let minimum = minimumHost.intrinsicContentSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        host.layoutSubtreeIfNeeded()
        addTeardownBlock { window.close() }
        let scroll = try XCTUnwrap(scrollContainer(in: host), "Settings content has no scroll container")
        return FittedSettings(host: host, size: size, minimum: minimum, scroll: scroll)
    }

    private func configured<V: View>(_ view: V,
                                     router givenRouter: AppRouter? = nil,
                                     preferences givenPreferences: PreferencesStore? = nil,
                                     store givenStore: PowerReadingStore? = nil) -> AnyView {
        let preferences = givenPreferences ?? PreferencesStore(storage: InMemoryStorage())
        let router = givenRouter ?? AppRouter(updateService: FakeUpdateService())
        if router.settingsHelperSetup.installHelper == nil, router.settingsHelperSetup.service == nil {
            router.settingsHelperSetup.unavailableReason = .installationRequired
            router.settingsHelperSetup.installHelper = { nil }
        }
        let store = givenStore ?? PowerReadingStore.preview
        return AnyView(view
            .environmentObject(preferences)
            .environmentObject(router)
            .environmentObject(store)
            .environment(\.wattMotionSuppressed, true)
            .environment(\.locale, Locale(identifier: "en_US")))
    }

    private func assertScrollsVerticallyWithoutHorizontalClip(_ fitted: FittedSettings, _ label: String = "settings") throws {
        let scroll = fitted.scroll
        scroll.layoutSubtreeIfNeeded()
        let document = try XCTUnwrap(scroll.documentView)
        let visible = scroll.contentView.bounds.size
        XCTAssertGreaterThan(document.frame.height, visible.height + 1,
                             "\(label) content should scroll (document \(document.frame.height), visible \(visible.height))")
        XCTAssertLessThanOrEqual(document.frame.width, visible.width + 1,
                                 "\(label) clips horizontally (document \(document.frame.width), visible \(visible.width))")
        XCTAssertTrue(identifiesScroll(scroll), "\(label) scroll container is missing settings.scroll")
    }

    private func identifiesScroll(_ scroll: NSScrollView) -> Bool {
        if scroll.accessibilityIdentifier() == "settings.scroll" { return true }
        if find(identifier: "settings.scroll", in: scroll) != nil { return true }
        var ancestor: NSView? = scroll.superview
        while let view = ancestor {
            if view.accessibilityIdentifier() == "settings.scroll" { return true }
            ancestor = view.superview
        }
        return false
    }

    private func find(identifier: String, in root: NSView) -> NSView? {
        if root.accessibilityIdentifier() == identifier { return root }
        for subview in root.subviews {
            if let match = find(identifier: identifier, in: subview) { return match }
        }
        return nil
    }

    private func scrollContainer(in root: NSView) -> NSScrollView? {
        guard let marked = find(identifier: "settings.scroll", in: root) else { return nil }
        if let scroll = marked as? NSScrollView { return scroll }
        if let scroll = firstScrollView(in: marked) { return scroll }
        var ancestor: NSView? = marked.superview
        while let view = ancestor {
            if let scroll = view as? NSScrollView { return scroll }
            ancestor = view.superview
        }
        return nil
    }

    private func firstScrollView(in root: NSView) -> NSScrollView? {
        if let scroll = root as? NSScrollView { return scroll }
        for subview in root.subviews {
            if let scroll = firstScrollView(in: subview) { return scroll }
        }
        return nil
    }

    private func labels(in root: NSView) -> [String] {
        func collect(_ object: Any) -> [String] {
            guard let element = object as? any NSAccessibilityProtocol,
                  element.accessibilityElement() else { return [] }
            let own = element.accessibilityLabel().map { [$0] } ?? []
            return own + (element.accessibilityChildren() ?? []).flatMap(collect)
        }
        return collect(root).filter { !$0.isEmpty }
    }

    private func desktopReading() -> PowerReading {
        PowerReading(mode: .systemDraw, watts: nil,
                     timestamp: Date(timeIntervalSince1970: 1_700_000_000),
                     batteryState: .noBattery,
                     capabilities: .init(battery: .unsupported, charger: .unsupported,
                                         systemDraw: .available, components: .permissionRequired),
                     source: .fixture, systemWatts: 38.2)
    }
}
