import AppKit
import SwiftUI
import XCTest
@testable import Watt

@MainActor
final class PlatinumThemeTests: XCTestCase {
    func testMissingThemeKeysStayOnDefault() throws {
        let storage = InMemoryStorage()
        let original = PreferencesStore(storage: storage)
        original.displayMode = .charger
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(storage.values["preferences.v1"])) as? [String: Any])
        json.removeValue(forKey: "theme")
        json.removeValue(forKey: "platinumAccent")
        storage.values["preferences.v1"] = try JSONSerialization.data(withJSONObject: json)
        let restored = PreferencesStore(storage: storage)
        XCTAssertNil(restored.persistenceFailure)
        XCTAssertEqual(restored.theme, .standard)
        XCTAssertEqual(restored.platinumAccent, .blue)
        XCTAssertEqual(restored.displayMode, .charger)
        XCTAssertEqual(WattPalette.standard.platinum, nil)
    }

    func testThemeAndAccentRoundTripAndApplyLive() {
        let storage = InMemoryStorage()
        let store = PreferencesStore(storage: storage)
        XCTAssertEqual(store.theme, .standard)
        store.theme = .platinum
        store.platinumAccent = .graphite
        let restored = PreferencesStore(storage: storage)
        XCTAssertEqual(restored.theme, .platinum)
        XCTAssertEqual(restored.platinumAccent, .graphite)
        XCTAssertEqual(WattThemeCenter.theme, .platinum)
        XCTAssertEqual(WattThemeCenter.accent, .graphite)
        restored.theme = .standard
        XCTAssertEqual(PreferencesStore(storage: storage).theme, .standard)
        XCTAssertEqual(WattThemeCenter.theme, .standard)
    }

    func testApprovedTokenTableForEveryMode() {
        let blue = PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        XCTAssertEqual(blue.semanticHex.count, PlatinumTokens.tokenCount)
        XCTAssertEqual(blue.windowBg, 0xDDDDDD)
        XCTAssertEqual(blue.windowContent, 0xFFFFFF)
        XCTAssertEqual(blue.controlFacePressed, 0x666666)
        XCTAssertEqual(blue.controlAccent, 0x6666CC)
        XCTAssertEqual(blue.controlAccentDark, 0x333399)
        XCTAssertEqual(blue.bevelHighlight, 0xFFFFFF)
        XCTAssertEqual(blue.bevelShadow, 0x888888)
        XCTAssertEqual(blue.bevelDarkShadow, 0x555555)
        XCTAssertEqual(blue.textSecondary, 0x555555)
        XCTAssertEqual(blue.menuHighlightBg, 0x333399)
        XCTAssertEqual(blue.alertStop, 0xDD0000)
        XCTAssertEqual(blue.alertCaution, 0xFFCC00)
        XCTAssertEqual(blue.success, 0x00BB00)

        let dark = PlatinumTokens.resolve(mode: .blueDark, increaseContrast: false)
        XCTAssertEqual(dark.windowBg, 0x333333)
        XCTAssertEqual(dark.windowContent, 0x1A1A1A)
        XCTAssertEqual(dark.bevelHighlight, 0x666666)
        XCTAssertEqual(dark.bevelShadow, 0x222222)
        XCTAssertEqual(dark.bevelDarkShadow, 0x000000)
        XCTAssertEqual(dark.controlFace, 0x444444)
        XCTAssertEqual(dark.controlAccent, 0x9999FF)
        XCTAssertEqual(dark.textPrimary, 0xEEEEEE)
        XCTAssertEqual(dark.textInverse, 0x000000)
        XCTAssertEqual(dark.menuBg, 0x333333)

        let graphite = PlatinumTokens.resolve(mode: .graphiteLight, increaseContrast: false)
        XCTAssertEqual(graphite.windowBg, blue.windowBg)
        XCTAssertEqual(graphite.textPrimary, blue.textPrimary)
        XCTAssertEqual(graphite.controlAccent, 0x666666)
        XCTAssertEqual(graphite.controlAccentLight, 0xBBBBBB)
        XCTAssertEqual(graphite.focusRing, 0x999999)
        XCTAssertEqual(graphite.selectionTextBg, 0xBBBBBB)
        XCTAssertEqual(graphite.menuHighlightBg, 0x555555)
        XCTAssertEqual(graphite.scrollThumb, 0xCCCCCC)
        XCTAssertEqual(graphite.progressFill, 0x777777)
        XCTAssertEqual(graphite.desktopBg, 0x777777)

        let graphiteDark = PlatinumTokens.resolve(mode: .graphiteDark, increaseContrast: false)
        XCTAssertEqual(graphiteDark.windowBg, dark.windowBg)
        XCTAssertEqual(graphiteDark.controlAccent, 0x999999)
        XCTAssertEqual(graphiteDark.menuHighlightBg, 0xBBBBBB)
        XCTAssertEqual(graphiteDark.progressFill, 0x999999)
        XCTAssertEqual(graphiteDark.desktopBg, 0x222222)
        XCTAssertEqual(PlatinumTokens.resolve(accent: .blue, colorScheme: .light, increaseContrast: false).mode, .blueLight)
        XCTAssertEqual(PlatinumTokens.resolve(accent: .graphite, colorScheme: .dark, increaseContrast: false).mode, .graphiteDark)
    }

    func testIncreaseContrastUsesPrimaryTextAndADarkerDisabledBorder() {
        let plain = PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        let strong = PlatinumTokens.resolve(mode: .blueLight, increaseContrast: true)
        XCTAssertEqual(strong.textSecondary, strong.textPrimary)
        XCTAssertNotEqual(plain.textSecondary, plain.textPrimary)
        XCTAssertEqual(strong.controlBorderDisabled, strong.bevelDarkShadow)
        XCTAssertNotEqual(plain.controlBorderDisabled, plain.bevelDarkShadow)
    }

    func testEveryThemedSurfaceResolvesPlatinumStyles() {
        let tokens = PlatinumTokens.resolve(mode: .blueDark, increaseContrast: false)
        for surface in PlatinumSurface.allCases {
            let style = surface.style(tokens: tokens)
            XCTAssertEqual(style.text, tokens.textPrimary, surface.rawValue)
            switch surface {
            case .menuBarStatus:
                XCTAssertNil(style.background)
                XCTAssertEqual(style.readingFont, .mono)
            case .statusPanel, .contextMenu, .coachMark:
                XCTAssertEqual(style.background, tokens.menuBg)
            case .onboarding, .settings, .softwareUpdate, .whatsNew, .about, .dialog:
                XCTAssertEqual(style.background, tokens.windowBg)
                XCTAssertEqual(style.interfaceFont, .system)
            }
        }
        XCTAssertEqual(PlatinumStatusPanel.platinumStyle(tokens: tokens), PlatinumSurface.statusPanel.style(tokens: tokens))
        XCTAssertEqual(SettingsPlatinumView.platinumStyle(tokens: tokens), PlatinumSurface.settings.style(tokens: tokens))
        XCTAssertEqual(PlatinumSoftwareUpdateScreen.platinumStyle(tokens: tokens), PlatinumSurface.softwareUpdate.style(tokens: tokens))
        XCTAssertEqual(PlatinumWhatsNewView.platinumStyle(tokens: tokens), PlatinumSurface.whatsNew.style(tokens: tokens))
        XCTAssertEqual(PlatinumAboutView.platinumStyle(tokens: tokens), PlatinumSurface.about.style(tokens: tokens))
        XCTAssertEqual(PlatinumAlertCard.platinumStyle(tokens: tokens), PlatinumSurface.dialog.style(tokens: tokens))
        XCTAssertEqual(PlatinumOnboardingFlow.platinumStyle(tokens: tokens), PlatinumSurface.onboarding.style(tokens: tokens))
        XCTAssertEqual(PlatinumCoachMarkView.platinumStyle(tokens: tokens), PlatinumSurface.coachMark.style(tokens: tokens))
    }

    func testSwitchingThemeUpdatesTheOpenEnvironment() {
        let store = PreferencesStore(storage: InMemoryStorage())
        let probe = ThemeProbe()
        let host = NSHostingView(rootView: ThemeProbeView(probe: probe).wattThemeEnvironment(store))
        host.frame = NSRect(x: 0, y: 0, width: 200, height: 40)
        pump(host)
        XCTAssertEqual(probe.theme, .standard)
        XCTAssertNil(probe.mode)
        store.theme = .platinum
        store.platinumAccent = .graphite
        pump(host)
        XCTAssertEqual(probe.theme, .platinum)
        XCTAssertTrue(probe.mode == .graphiteLight || probe.mode == .graphiteDark)
        store.theme = .standard
        pump(host)
        XCTAssertEqual(probe.theme, .standard)
        XCTAssertNil(probe.mode)
    }

    func testDefaultActionButtonKeepsItsSizeWhenThemeIsStandard() {
        let standard = NSHostingView(rootView: WattActionButton(title: "Continue", style: .prominent) { () })
        standard.frame = NSRect(x: 0, y: 0, width: 200, height: 80)
        standard.layoutSubtreeIfNeeded()
        let explicit = NSHostingView(rootView: WattActionButton(title: "Continue", style: .prominent) { () }
            .environment(\.wattTheme, .standard))
        explicit.frame = standard.frame
        explicit.layoutSubtreeIfNeeded()
        XCTAssertEqual(standard.fittingSize, explicit.fittingSize)
        XCTAssertGreaterThan(standard.fittingSize.height, 0)
    }

    func testPlatinumPanelUsesTheSharedLowPowerModeSummaryAndRecovery() throws {
        let ordinary = StatusPanelView(reading: .sampleCharging, onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore)
        let enabled = StatusPanelView(reading: .sampleCharging,
            lowPowerMode: .init(active: .low, control: .ready), onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore)
        var setupRequests = 0
        let needsSetup = StatusPanelView(reading: .sampleCharging,
            lowPowerMode: .init(active: .low, control: .helperUpdateRequired,
                                showsSetup: true, requestedEnabled: false),
            lowPowerModeSetupAction: "Update Helper…", onLowPowerModeSetup: { setupRequests += 1 },
            onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore)

        XCTAssertEqual(enabled.panelAccessibilitySummary, ordinary.panelAccessibilitySummary + ", Low Power Mode on")
        let recovery = try XCTUnwrap(needsSetup.lowPowerPresentation.recovery)
        XCTAssertEqual(recovery.title, "Turn off Low Power Mode")
        XCTAssertEqual(recovery.buttonTitle, "Update Helper…")
        recovery.perform()
        XCTAssertEqual(setupRequests, 1)

        func size(for panel: StatusPanelView, tokens: PlatinumTokens, scheme: ColorScheme) -> NSSize {
            let host = NSHostingView(rootView: themed(panel, tokens: tokens, scheme: scheme))
            pump(host)
            return host.fittingSize
        }
        for (mode, scheme): (PlatinumMode, ColorScheme) in [(.blueLight, .light), (.blueDark, .dark)] {
            let tokens = PlatinumTokens.resolve(mode: mode, increaseContrast: false)
            let ordinarySize = size(for: ordinary, tokens: tokens, scheme: scheme)
            let enabledSize = size(for: enabled, tokens: tokens, scheme: scheme)
            let recoverySize = size(for: needsSetup, tokens: tokens, scheme: scheme)
            XCTAssertEqual(recoverySize.width, WattSpacing.panelWidth)
            XCTAssertGreaterThan(enabledSize.height, ordinarySize.height)
            XCTAssertGreaterThan(recoverySize.height, enabledSize.height)
        }
    }

    func testPlatinumRetryPanelRetainsConnectorAndSerialWhenWattsAreUnavailable() {
        func metadataOnly(connector: ChargerConnector?, serial: String?) -> PowerReading {
            PowerReading(
                mode: .noReading,
                watts: nil,
                observation: .init(source: .system),
                charger: .init(adapterRatedWatts: 96, adapterSerial: serial, chargerConnector: connector, adapterSerialRatedWatts: serial == nil ? nil : 96)
            )
        }

        func size(for reading: PowerReading, tokens: PlatinumTokens, scheme: ColorScheme) -> NSSize {
            let model = StatusPanelModel(reading: reading)
            let panel = PlatinumStatusPanel(model: model, reading: reading, accessibilityPrefix: "J8.1",
                                            onContinueSetup: FixtureCallbacks.ignore, onRetry: FixtureCallbacks.ignore, isRetrying: false,
                                            onInstallHelper: FixtureCallbacks.ignore, onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore)
            let host = NSHostingView(rootView: themed(panel, tokens: tokens, scheme: scheme))
            pump(host)
            return host.fittingSize
        }

        let noIdentity = metadataOnly(connector: nil, serial: nil)
        let connectorOnly = metadataOnly(connector: .magSafe, serial: nil)
        let identified = metadataOnly(connector: .magSafe, serial: "Fixture-Platinum")
        let model = StatusPanelModel(reading: identified)
        XCTAssertTrue(model.hasNoReading)
        XCTAssertEqual(model.accessibilityRows.map(\.label), ["Charger input"])
        XCTAssertEqual(model.chargerAccessibilityRow.spokenValue,
                       "Unavailable, 96 W Apple · MagSafe, Serial Fixture-Platinum")

        for (mode, scheme): (PlatinumMode, ColorScheme) in [(.blueLight, .light), (.blueDark, .dark)] {
            let tokens = PlatinumTokens.resolve(mode: mode, increaseContrast: false)
            let plainSize = size(for: noIdentity, tokens: tokens, scheme: scheme)
            let connectorSize = size(for: connectorOnly, tokens: tokens, scheme: scheme)
            let identifiedSize = size(for: identified, tokens: tokens, scheme: scheme)
            XCTAssertEqual(identifiedSize.width, WattSpacing.panelWidth)
            XCTAssertGreaterThan(connectorSize.height, plainSize.height)
            XCTAssertGreaterThan(identifiedSize.height, connectorSize.height)
        }
    }

    func testPlatinumStatusPanelFrameSitsUnderTheStatusItem() {
        let anchor = NSRect(x: 400, y: 800, width: 64, height: 22)
        let frame = PlatinumStatusPanelWindow.frame(anchoredTo: anchor, size: NSSize(width: 320, height: 200))
        XCTAssertGreaterThan(frame.width, 0)
        XCTAssertGreaterThan(frame.height, 0)
        XCTAssertEqual(frame.midX, anchor.midX, accuracy: 0.01)
        XCTAssertEqual(frame.maxY, anchor.minY, accuracy: 0.01)
    }

    func testPlatinumStatusPanelOrdersFrontAnchoredToTheStatusItem() throws {
        let screen = try XCTUnwrap(NSScreen.screens.first)
        let item = NSStatusBar.system.statusItem(withLength: 72)
        defer { NSStatusBar.system.removeStatusItem(item) }
        let deadline = Date().addingTimeInterval(1)
        while item.button?.window?.screen == nil, Date() < deadline {
            RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        }
        let anchor: NSView
        let host: NSWindow?
        if let button = item.button, Self.onScreen(button) {
            anchor = button
            host = nil
        } else {
            let window = NSWindow(contentRect: NSRect(x: screen.visibleFrame.midX - 36, y: screen.visibleFrame.midY, width: 72, height: 22),
                                  styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.level = .popUpMenu
            window.hidesOnDeactivate = false
            let button = NSView(frame: NSRect(x: 0, y: 0, width: 72, height: 22))
            window.contentView = button
            window.orderFrontRegardless()
            anchor = button
            host = window
        }
        defer { host?.orderOut(nil) }
        let content = NSHostingController(rootView: Color.clear.frame(width: WattSpacing.panelWidth, height: 180))
        content.preferredContentSize = NSSize(width: WattSpacing.panelWidth, height: 180)
        let panel = PlatinumStatusPanelWindow.orderFront(content: content, anchoredTo: anchor)
        defer { panel.dismiss() }
        XCTAssertTrue(panel.isVisible)
        XCTAssertFalse(panel.hidesOnDeactivate)
        XCTAssertFalse(panel.collectionBehavior.contains(.transient))
        XCTAssertEqual(panel.level, .popUpMenu)
        XCTAssertGreaterThan(panel.frame.width, 1)
        XCTAssertGreaterThan(panel.frame.height, 1)
        let anchorOnScreen = try XCTUnwrap(anchor.window).convertToScreen(anchor.convert(anchor.bounds, to: nil))
        XCTAssertEqual(panel.frame.midX, anchorOnScreen.midX, accuracy: 1)
        XCTAssertEqual(panel.frame.maxY, anchorOnScreen.minY, accuracy: 1)
        let onScreen = NSScreen.screens.contains { $0.frame.intersects(panel.frame) }
        XCTAssertTrue(onScreen, "panel \(panel.frame) anchor \(anchorOnScreen) screens \(NSScreen.screens.map(\.frame))")
    }

    private static func onScreen(_ view: NSView) -> Bool {
        guard let window = view.window else { return false }
        let rect = window.convertToScreen(view.convert(view.bounds, to: nil))
        guard rect.width > 1, rect.height > 1, rect.width < 400, rect.height < 80 else { return false }
        return NSScreen.screens.contains { $0.frame.contains(rect) }
    }

    func testPlatinumHelperHidesStaleStatusDuringRemovalAndRestoresItOnCancel() async throws {
        let router = AppRouter()
        let setup = router.settingsHelperSetup
        let helper = FakeHelperService()
        helper.status = .connected
        setup.service = helper
        let preferences = PreferencesStore(storage: InMemoryStorage())
        await setup.turnOn(preferences: preferences)
        XCTAssertTrue(setup.canRemoveHelper)

        func helperHeight() -> CGFloat {
            let view = PlatinumHelperBlock(removing: false, remove: FixtureCallbacks.ignore, message: nil)
                .environmentObject(router)
                .environmentObject(preferences)
                .frame(width: 390)
            let host = NSHostingView(rootView: view)
            pump(host)
            return host.fittingSize.height
        }

        let connectedHeight = helperHeight()
        let cancelled: RemovalOutcome = .cancelled
        router.removeFromSettings = { _ in
            XCTAssertTrue(setup.isRemoving)
            XCTAssertEqual(setup.statusTitle, "Removing…")
            XCTAssertLessThan(helperHeight(), connectedHeight)
            return cancelled
        }
        let result = await router.removeVerifiedHelper(preferences: preferences)
        XCTAssertEqual(result, cancelled)
        XCTAssertFalse(setup.isRemoving)
        XCTAssertTrue(setup.canRemoveHelper)
        XCTAssertEqual(helperHeight(), connectedHeight, accuracy: 1)
    }

    func testPlatinumDocumentWindowHidesSystemButtons() {
        let window = NSWindow(contentRect: NSRect(x: 80, y: 80, width: 480, height: 320),
                              styleMask: [.titled, .closable, .miniaturizable, .resizable],
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let tokens = PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        let host = NSHostingView(rootView:
            PlatinumWindowBridge(tokens: tokens, title: "Settings")
                .frame(width: 480, height: 320))
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        window.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        defer { window.orderOut(nil) }
        for kind in [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton] {
            let button = window.standardWindowButton(kind)
            let hidden = button == nil || button?.isHidden == true || button?.alphaValue == 0 || button?.superview?.isHidden == true
            XCTAssertTrue(hidden)
        }
    }

    func testPlatinumPushButtonUsesTheApprovedMetrics() {
        let host = NSHostingView(rootView:
            PlatinumPushButton(title: "Continue", prominent: true) { () }
                .environment(\.wattTheme, .platinum)
                .environment(\.platinumTokens, PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)))
        host.frame = NSRect(x: 0, y: 0, width: 240, height: 80)
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThanOrEqual(host.fittingSize.width, PlatinumMetrics.pushButtonMinWidth)
        XCTAssertGreaterThanOrEqual(host.fittingSize.height, PlatinumMetrics.defaultButtonHeight - 1)
    }

    func testBundledFontFilesRegister() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let pixelify = root.appendingPathComponent("Resources/Fonts/PixelifySans-Variable.ttf")
        let vt323 = root.appendingPathComponent("Resources/Fonts/VT323-Regular.ttf")
        let pixelifyLicence = root.appendingPathComponent("Resources/Fonts/OFL-PixelifySans.txt")
        let vt323Licence = root.appendingPathComponent("Resources/Fonts/OFL-VT323.txt")
        XCTAssertTrue(FileManager.default.fileExists(atPath: pixelify.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: vt323.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: pixelifyLicence.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: vt323Licence.path))
        XCTAssertTrue(try String(contentsOf: pixelifyLicence, encoding: .utf8).contains("SIL Open Font License"))
        XCTAssertTrue(try String(contentsOf: vt323Licence, encoding: .utf8).contains("SIL Open Font License"))
        XCTAssertTrue(PlatinumFontRegistration.register(file: pixelify, family: PlatinumFontRegistration.pixelifyFamily))
        XCTAssertTrue(PlatinumFontRegistration.register(file: vt323, family: PlatinumFontRegistration.vt323Family))
        let reading = PlatinumFontRegistration.nsFont(.mono)
        XCTAssertEqual(reading.pointSize, 14, accuracy: 0.1)
        XCTAssertEqual(PlatinumFontRegistration.nsFont(.readingLarge).pointSize, 32, accuracy: 0.1)
        XCTAssertEqual(PlatinumFontRegistration.nsFont(.system).pointSize, 12, accuracy: 0.1)
    }

    func testRendersPlatinumSnapshotsWhenAWindowServerIsAvailable() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let directory = root.appendingPathComponent("site-screenshots/platinum", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let modes: [(String, PlatinumMode, ColorScheme)] = [
            ("light", .blueLight, .light),
            ("dark", .blueDark, .dark)
        ]
        var wrote = 0
        var expected = 0
        for (name, mode, scheme) in modes {
            let tokens = PlatinumTokens.resolve(mode: mode, increaseContrast: false)
            let preferences = PreferencesStore(storage: InMemoryStorage())
            preferences.theme = .platinum
            preferences.onboarding.checkpoint = .welcome
            let coachPreferences = PreferencesStore(storage: InMemoryStorage())
            coachPreferences.theme = .platinum
            coachPreferences.onboarding = .init(checkpoint: .coachMark, completed: true)
            let router = AppRouter()
            let store = PowerReadingStore(currentReading: .sampleCharging)
            let panel = themed(PlatinumStatusPanel(
                model: StatusPanelModel(reading: .sampleCharging, chargerDescription: "96 W USB-C charger"),
                reading: .sampleCharging, accessibilityPrefix: "C01",
                onContinueSetup: FixtureCallbacks.ignore, onRetry: FixtureCallbacks.ignore, isRetrying: false, onInstallHelper: FixtureCallbacks.ignore,
                onSettings: FixtureCallbacks.ignore, onQuit: FixtureCallbacks.ignore), tokens: tokens, scheme: scheme)
            let settings = themed(SettingsPlatinumView()
                .environmentObject(preferences)
                .environmentObject(router)
                .environmentObject(store), tokens: tokens, scheme: scheme)
            let dialog = themed(PlatinumAlertCard(
                message: "Remove the helper?",
                detail: SettingsRootView.removeHelperMessage,
                buttons: [.init(title: "Remove", prominent: true, response: .alertFirstButtonReturn)],
                caution: true, onChoose: FixtureCallbacks.ignore), tokens: tokens, scheme: scheme)
            let welcome = themed(PlatinumOnboardingFlow()
                .environmentObject(preferences)
                .environmentObject(router)
                .environmentObject(store), tokens: tokens, scheme: scheme)
            let coach = themed(PlatinumCoachMarkView(preferences: coachPreferences, router: router), tokens: tokens, scheme: scheme)
            let shots: [(String, NSImage?, NSSize)] = [
                ("panel-charging-\(name)", render(panel, size: NSSize(width: 320, height: 473)), NSSize(width: 320, height: 473)),
                ("settings-\(name)", render(settings, size: NSSize(width: 580, height: 680)), NSSize(width: 580, height: 680)),
                ("dialog-\(name)", render(dialog, size: NSSize(width: 420, height: 220)), NSSize(width: 420, height: 220)),
                ("onboarding-welcome-\(name)", render(welcome, size: NSSize(width: 480, height: 360)), NSSize(width: 480, height: 360)),
                ("coach-mark-\(name)", render(coach, size: NSSize(width: 260, height: 136)), NSSize(width: 260, height: 136))
            ]
            for (file, image, _) in shots {
                expected += 1
                guard let image, image.size.width > 1, let tiff = image.tiffRepresentation,
                      let bitmap = NSBitmapImageRep(data: tiff),
                      let png = bitmap.representation(using: .png, properties: [:]) else { continue }
                try png.write(to: directory.appendingPathComponent("\(file).png"))
                wrote += 1
            }
        }
        if wrote == 0 {
            throw XCTSkip("This host did not render Platinum snapshots")
        }
        XCTAssertEqual(wrote, expected)
    }

    private func themed<V: View>(_ view: V, tokens: PlatinumTokens, scheme: ColorScheme) -> some View {
        view.environment(\.wattTheme, .platinum)
            .environment(\.platinumTokens, tokens)
            .environment(\.colorScheme, scheme)
    }

    private func pump(_ host: NSView) {
        host.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
    }

    private func render<V: View>(_ view: V, size: NSSize) -> NSImage? {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(origin: .zero, size: size)
        host.layoutSubtreeIfNeeded()
        guard host.bounds.width > 1, host.bounds.height > 1,
              let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        let image = NSImage(size: host.bounds.size)
        image.addRepresentation(rep)
        return image
    }
}

private final class ThemeProbe: ObservableObject {
    var theme: WattTheme = .standard
    var mode: PlatinumMode?
}

private struct ThemeProbeView: View {
    @ObservedObject var probe: ThemeProbe
    @Environment(\.wattTheme) private var theme
    @Environment(\.platinumTokens) private var tokens

    var body: some View {
        Color.clear
            .frame(width: 20, height: 20)
            .background(ThemeCapture(probe: probe, theme: theme, mode: tokens?.mode))
    }
}

private struct ThemeCapture: NSViewRepresentable {
    var probe: ThemeProbe
    var theme: WattTheme
    var mode: PlatinumMode?

    func makeNSView(context _: Context) -> NSView { NSView() }

    func updateNSView(_ _: NSView, context _: Context) {
        probe.theme = theme
        probe.mode = mode
    }
}
