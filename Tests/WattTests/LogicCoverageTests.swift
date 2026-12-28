import AppKit
import SwiftUI
import XCTest
@testable import Watt

/// Layout and decision coverage for paths the hosted unit tests otherwise leave idle.
@MainActor
final class LogicCoverageTests: XCTestCase {
    private let epoch = Date(timeIntervalSince1970: 1_700_000_000)

    func testStoredThresholdsOutsideThePickerFallBackWithoutRejectingTheFile() throws {
        let storage = InMemoryStorage()
        let original = PreferencesStore(storage: storage)
        original.lowBatteryPercentage = 15
        original.insufficientChargerMinutes = 2
        original.fullyChargedPercentage = 90
        XCTAssertTrue(original.save())
        let data = try XCTUnwrap(storage.values["preferences.v1"])
        var json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        json["lowBatteryPercentage"] = 0
        json["insufficientChargerMinutes"] = 61
        json["fullyChargedPercentage"] = 0
        storage.values["preferences.v1"] = try JSONSerialization.data(withJSONObject: json)

        let loaded = PreferencesStore(storage: storage)
        XCTAssertNil(loaded.persistenceFailure, "An out-of-range stored threshold falls back; it does not discard the file")
        XCTAssertEqual(loaded.lowBatteryPercentage, PreferencesStore.defaultLowBatteryPercentage)
        XCTAssertEqual(loaded.insufficientChargerMinutes, PreferencesStore.defaultInsufficientChargerMinutes)
        XCTAssertEqual(loaded.fullyChargedPercentage, PreferencesStore.defaultFullyChargedPercentage)
        XCTAssertEqual(loaded.displayMode, .draw)
    }

    func testToggleComponentRejectsADuplicateOrPaddedAvailableList() {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.componentReadings = true
        XCTAssertFalse(preferences.toggleComponent("CPU", availableIDs: ["CPU", "cpu"]))
        XCTAssertFalse(preferences.toggleComponent("CPU", availableIDs: [" CPU"]))
        XCTAssertEqual(preferences.selectedComponents, ["CPU", "GPU"])
    }

    func testUserDefaultsStorageRoundTripsAnExplicitSuite() throws {
        let name = "watt.logic-coverage." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.removePersistentDomain(forName: name)
        defer { defaults.removePersistentDomain(forName: name) }
        let storage = UserDefaultsStorage(defaults: defaults)
        XCTAssertNil(try storage.read(key: "preferences.v1"))
        let payload = Data("stored".utf8)
        try storage.write(payload, key: "preferences.v1")
        XCTAssertEqual(try storage.read(key: "preferences.v1"), payload)
    }

    func testChargerCopyKeepsAMatchingWattageAndDropsAConflictingOne() {
        XCTAssertEqual(PowerFormatter.watts(1.25), "+1.3 W")
        XCTAssertEqual(PowerFormatter.watts(-4, signed: false), "-4.0 W")
        XCTAssertEqual(PowerFormatter.watts(0.004, precision: .whole), "0 W")

        XCTAssertEqual(PowerSourceCopy.normalizedAdapterName("usb c"), "USB-C charger")
        XCTAssertEqual(PowerSourceCopy.normalizedAdapterName("usbc"), "USB-C charger")
        XCTAssertEqual(PowerSourceCopy.normalizedAdapterName("usb-pd"), "USB-C charger")
        XCTAssertEqual(PowerSourceCopy.normalizedAdapterName("usb pd"), "USB-C charger")
        XCTAssertEqual(PowerSourceCopy.normalizedAdapterName("usb-c charger"), "USB-C charger")
        XCTAssertEqual(PowerSourceCopy.normalizedAdapterName("magsafe"), "MagSafe charger")
        XCTAssertEqual(PowerSourceCopy.normalizedAdapterName("magsafe3"), "MagSafe charger")
        XCTAssertEqual(PowerSourceCopy.normalizedAdapterName("mag safe"), "MagSafe charger")
        XCTAssertEqual(PowerSourceCopy.normalizedAdapterName("96W"), "96 W")
        XCTAssertEqual(PowerSourceCopy.normalizedAdapterName("96w"), "96 W")
        XCTAssertNil(PowerSourceCopy.normalizedAdapterName("adapter"))
        XCTAssertNil(PowerSourceCopy.normalizedAdapterName("power adapter"))
        XCTAssertNil(PowerSourceCopy.normalizedAdapterName("ac"))
        XCTAssertNil(PowerSourceCopy.normalizedAdapterName("battery"))
        XCTAssertNil(PowerSourceCopy.normalizedAdapterName("ups"))
        XCTAssertNil(PowerSourceCopy.normalizedAdapterName("internal"))
        XCTAssertNil(PowerSourceCopy.normalizedAdapterName("external"))
        XCTAssertNil(PowerSourceCopy.normalizedAdapterName(String(repeating: "A", count: 61)))
        XCTAssertNil(PowerSourceCopy.normalizedAdapterName("1234"))

        XCTAssertEqual(PowerSourceCopy.chargerSubtitle(ratedWatts: 96, name: "96W"), "96 W")
        XCTAssertEqual(PowerSourceCopy.chargerSubtitle(ratedWatts: 96, name: "30W 96W"), "96 W charger")
        XCTAssertEqual(PowerSourceCopy.timeDetail(minutes: 2880, state: .discharging), "about 48 h left")
        XCTAssertEqual(PowerSourceCopy.timeDetail(minutes: 2880, state: .charging), "full in about 48 h")
        for state in [BatteryState.chargingHold, .full, .unknown, .noBattery] {
            XCTAssertNil(PowerSourceCopy.timeDetail(minutes: 30, state: state), "\(state)")
        }
        XCTAssertEqual(PreferencesStore.chargerDurationLabel(minutes: 1), "1 minute")
        XCTAssertEqual(PreferencesStore.chargerDurationLabel(minutes: 5), "5 minutes")
    }

    func testReadingValidationRejectsAnUnnormalizedNameAndABadEstimate() throws {
        var reading = PowerReading(
            mode: .charging,
            watts: 10,
            battery: .init(batteryState: .charging),
            observation: .init(timestamp: epoch, capabilities: .init(battery: .available, charger: .available), source: .fixture),
            charger: .init(adapterRatedWatts: 0, adapterName: "USB-C charger")
        )
        XCTAssertThrowsError(try reading.validate())
        reading = PowerReading(
            mode: .charging,
            watts: 10,
            battery: .init(batteryState: .charging),
            observation: .init(timestamp: epoch, capabilities: .init(battery: .available, charger: .available), source: .fixture),
            charger: .init(adapterRatedWatts: 501, adapterName: "USB-C charger")
        )
        XCTAssertThrowsError(try reading.validate())
        reading = PowerReading(
            mode: .charging,
            watts: 10,
            battery: .init(batteryState: .charging),
            observation: .init(timestamp: epoch, capabilities: .init(battery: .available, charger: .available), source: .fixture),
            charger: .init(adapterRatedWatts: 30, adapterName: "pd charger")
        )
        XCTAssertThrowsError(try reading.validate(), "The stored name must already be normalized")
        XCTAssertNoThrow(try PowerReading(
            mode: .charging,
            watts: 10,
            battery: .init(batteryState: .charging),
            observation: .init(timestamp: epoch, capabilities: .init(battery: .available, charger: .available), source: .fixture),
            charger: .init(adapterRatedWatts: 30, adapterName: "USB-C charger")
        ).validate())

        let badDuration = ComponentEstimatePair(
            acquisitionID: UUID(), startedAt: epoch, duration: 0, cpuWatts: 1, gpuWatts: 1, provenance: "probe")
        XCTAssertThrowsError(try badDuration.validate())
        let emptyProvenance = ComponentEstimatePair(
            acquisitionID: UUID(), startedAt: epoch, duration: 1, cpuWatts: 1, gpuWatts: 1, provenance: "")
        XCTAssertThrowsError(try emptyProvenance.validate())
        XCTAssertFalse(PowerReading(
            mode: .onBattery,
            watts: -1,
            battery: .init(batteryState: .discharging),
            observation: .init(timestamp: epoch, capabilities: .init(battery: .available), source: .fixture)
        )
            .hasInsufficientCharger(minimumDuration: 0))
    }

    func testMenuBarAnnouncementNamesEachBatteryState() {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        func announcement(_ state: BatteryState, watts: Double, mode: PowerMode = .onBattery,
                          display: WattDisplayMode = .draw) -> String {
            preferences.displayMode = display
            let reading = PowerReading(
                mode: mode,
                watts: watts,
                battery: .init(batteryPercentage: 40, batteryState: state),
                observation: .init(timestamp: epoch, capabilities: .init(battery: .available, charger: .available), freshness: .fresh, source: .fixture)
            )
            return MenuBarStatusLabel(reading: reading, preferences: preferences)
                .accessibilityAnnouncement(lowPowerMode: false)
        }
        XCTAssertTrue(announcement(.charging, watts: 12, display: .delta).contains("charging"))
        XCTAssertTrue(announcement(.charging, watts: 12, display: .delta).contains("plus "))
        XCTAssertTrue(announcement(.discharging, watts: -8, display: .delta).contains("on battery"))
        XCTAssertTrue(announcement(.discharging, watts: -8, display: .delta).contains("minus "))
        XCTAssertTrue(announcement(.chargingHold, watts: 0).contains("charging paused"))
        XCTAssertTrue(announcement(.full, watts: 0).contains("fully charged"))
        XCTAssertTrue(announcement(.noBattery, watts: 20, mode: .systemDraw).contains("no battery"))
        XCTAssertTrue(announcement(.unknown, watts: 4).contains("power"))
        XCTAssertTrue(announcement(.charging, watts: 12).hasSuffix("menu extra."))

        preferences.menuBarIcon = .battery
        let key = MenuBarStatusLabel(
            reading: PowerReading(
                mode: .onBattery,
                watts: -8,
                battery: .init(batteryPercentage: 12, batteryState: .discharging),
                observation: .init(timestamp: epoch, capabilities: .init(battery: .available, charger: .disconnected), source: .fixture)
            ),
            preferences: preferences).accessibilityStateKey
        XCTAssertTrue(key.contains("low-battery"))

        let metrics = MenuBarFontMetrics(advances: ["8": 8, "W": 10, " ": 4], fallbackAdvance: 6)
        XCTAssertEqual(MenuBarStatusWidth.widest([], metrics: metrics), "")
        XCTAssertEqual(MenuBarStatusReserve.number(integerDigits: 0, precision: .whole), "8")
        XCTAssertEqual(MenuBarStatusReserve.components(labels: [], precision: .decimal, sharesUnit: true), [MenuBarStatusReserve.missing])
        let separate = MenuBarStatusReserve.components(labels: ["CPU", "GPU"], precision: .whole, sharesUnit: false)
        XCTAssertTrue(separate.contains { $0.contains("CPU") && $0.contains("GPU") && $0.contains(MenuBarStatusReserve.missing) })
        let resolved = MenuBarStatusWidth.resolve(.init(
            displayed: "1", references: [], metrics: metrics, iconWidth: -4, iconSpacing: -2, highWater: 0))
        XCTAssertEqual(resolved.contentWidth, metrics.width(of: "1"))
        XCTAssertEqual(MenuBarStatusWidth.itemLength(intrinsicWidth: 10, textSlack: 1.2, scale: 0), 11.2)
        XCTAssertEqual(MenuBarBatteryPresentation.quarter(for: -5), 0)
        XCTAssertEqual(MenuBarBatteryPresentation.quarter(for: 120), 100)
        XCTAssertFalse(MenuBarBatteryPresentation.showsChargingBolt(state: .noBattery, charger: .available))
        let outside = MenuBarBatteryPresentation.resolve(
            percentage: 101, state: .unknown, charger: .available, lowPowerMode: false, symbolExists: { _ in true })
        XCTAssertEqual(outside.symbolName, "bolt.fill")
        XCTAssertEqual(outside.tint, .template)
    }

    func testComponentFollowUpsHoldOrAgeOutAsTheReplySays() async {
        let clock = FakeWattClock(now: epoch)
        let scripted = ScriptedComponents()
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: clock, componentTelemetry: scripted)
        let firstID = UUID()
        scripted.next = .success(pair(id: firstID, startedAt: epoch.addingTimeInterval(-1), cpu: 4, gpu: 2))
        await store.refreshComponents()
        XCTAssertEqual(store.freshComponentEstimate?.cpuWatts, 4)

        clock.advance(by: 3)
        scripted.next = .failure(.disconnected)
        await store.refreshComponents()
        XCTAssertEqual(store.freshComponentEstimate?.cpuWatts, 4, "A disconnect does not freeze the rows")
        clock.advance(by: 3)
        XCTAssertNil(store.freshComponentEstimate, "Without a hold, the pair ages out of the five-second window")

        clock.advance(by: 3)
        let second = UUID()
        scripted.next = .success(pair(id: second, startedAt: clock.now.addingTimeInterval(-1), cpu: 6, gpu: 1))
        await store.refreshComponents()
        XCTAssertEqual(store.freshComponentEstimate?.cpuWatts, 6)
        clock.advance(by: 3)
        scripted.next = .failure(.timedOut)
        await store.refreshComponents()
        clock.advance(by: 6)
        XCTAssertEqual(store.freshComponentEstimate?.cpuWatts, 6, "A timed-out follow-up keeps the rows on screen")

        clock.advance(by: 3)
        scripted.onSample = { clock.advance(by: 6) }
        scripted.next = .success(pair(id: UUID(), startedAt: clock.now, cpu: 9, gpu: 9))
        await store.refreshComponents()
        XCTAssertEqual(store.freshComponentEstimate?.cpuWatts, 6, "A pair older than the capture window is not a new reading")
    }

    func testInstallerOutcomesAndDirectRunsStayBounded() {
        let digest = String(repeating: "ab", count: 32)
        XCTAssertEqual(HelperBundleInstall.approvalDigest(in: "Approval: \(digest)\n"), digest)
        XCTAssertNil(HelperBundleInstall.approvalDigest(in: "Approval: \(digest.uppercased())\n"))
        XCTAssertNil(HelperBundleInstall.approvalDigest(in: "Approval: \(String(repeating: "a", count: 63))\nApproval: \(digest)\n"))
        XCTAssertEqual(HelperBundleInstall.privilegedOutcome(.exited(status: 0, output: "ok", errors: "")), .success("ok"))
        XCTAssertEqual(HelperBundleInstall.privilegedOutcome(.exited(status: 1, output: "", errors: "User canceled.")), .failure(.cancelled))
        XCTAssertEqual(HelperBundleInstall.privilegedOutcome(.exited(status: 1, output: "", errors: "error -128")), .failure(.cancelled))
        XCTAssertEqual(HelperBundleInstall.privilegedOutcome(.exited(status: 1, output: "", errors: "no")), .failure(.adminRequired))
        XCTAssertEqual(HelperBundleInstall.privilegedOutcome(.timedOut), .failure(.timedOut))
        XCTAssertEqual(HelperBundleInstall.privilegedOutcome(.launchFailed), .failure(.unknownStatus))

        let echoed = HelperBundleInstall.runDirect(
            .init(executable: FixtureLocations.path("bin", "echo"), arguments: ["watt"], privileged: false), timeout: 2)
        XCTAssertEqual(echoed, .success("watt\n"))
        let missing = HelperBundleInstall.runDirect(
            .init(executable: FixtureLocations.path("tmp", "watt-missing-installer"), arguments: [], privileged: false), timeout: 2)
        XCTAssertEqual(missing, .failure(.unknownStatus))
        XCTAssertEqual(HelperBundleInstall.execute(FixtureLocations.sleep, ["5"], timeout: 0.2), .timedOut)
    }

    func testSettingsAndOnboardingBodiesLayOutEveryCheckpoint() async {
        _ = NSApplication.shared
        let preferences = PreferencesStore(storage: InMemoryStorage())
        let router = AppRouter()
        let store = PowerReadingStore(currentReading: .sampleCharging, clock: FakeWattClock(now: epoch))
        let full = layout(SettingsRootView()
            .environmentObject(preferences)
            .environmentObject(router)
            .environmentObject(store))
        XCTAssertGreaterThan(full.width, 200)
        XCTAssertGreaterThan(full.height, 200)
        XCTAssertEqual(SettingsRootView.title, "Watt? Settings")
        XCTAssertEqual(SettingsRootView.chargerNotificationDetail(minutes: 1),
                       "When your Mac draws more than the charger gives for 1 minute.")

        for view in [
            SettingsRootView(helperExcerpt: true),
            SettingsRootView(componentsExcerpt: true),
            SettingsRootView(menuBarExcerpt: true),
            SettingsRootView(relaunchExcerpt: true),
            SettingsRootView(removalExcerpt: true),
            SettingsRootView(uninstallExcerpt: true),
            SettingsRootView(confirmUninstallExcerpt: true)
        ] {
            let size = layout(view
                .environmentObject(preferences)
                .environmentObject(router)
                .environmentObject(store))
            XCTAssertGreaterThan(size.width, 80)
            XCTAssertGreaterThan(size.height, 20)
        }
        await SettingsRootView.updateNotification(\.lowBatteryNotification, enabled: true,
                                                   preferences: preferences, router: router, store: store)
        XCTAssertTrue(preferences.lowBatteryNotification)
        await SettingsRootView.updateNotification(\.lowBatteryNotification, enabled: false,
                                                   preferences: preferences, router: router, store: store)
        XCTAssertFalse(preferences.lowBatteryNotification)

        for checkpoint in OnboardingCheckpoint.allCases {
            preferences.onboarding = OnboardingState(checkpoint: checkpoint)
            let size = layout(OnboardingFlowView()
                .environmentObject(preferences)
                .environmentObject(router)
                .environmentObject(store))
            if OnboardingWindowRouting.route(for: preferences.onboarding) == nil {
                XCTAssertGreaterThan(size.width, 200, "\(checkpoint)")
                XCTAssertGreaterThan(size.height, 40, "\(checkpoint)")
            } else {
                XCTAssertLessThan(size.width, 80, "\(checkpoint) leaves the setup window")
            }
        }
        preferences.onboarding = OnboardingState(checkpoint: .welcome)
        OnboardingFlowView.continueWelcome(preferences: preferences)
        XCTAssertEqual(preferences.onboarding.checkpoint, .helperOffer)
        preferences.onboarding.checkpoint = .welcome
        XCTAssertTrue(OnboardingFlowView.closeWelcome(preferences: preferences, router: router))
        XCTAssertEqual(preferences.onboarding.checkpoint, .welcomeClosed)
        XCTAssertEqual(preferences.displayMode, .draw)
    }

    func testSoftwareUpdateChromeLaysOutAdminClosingAndHelperStates() {
        _ = NSApplication.shared
        let store = UpdateStore()
        let receipt = OperationReceipt(createdAt: epoch)
        XCTAssertTrue(store.accept(.checking, generation: store.generation))
        XCTAssertTrue(store.accept(.available(version: "1.2.0"), generation: store.generation))
        XCTAssertTrue(store.accept(.downloading(progress: 0), generation: store.generation))
        XCTAssertTrue(store.accept(.staged(receipt), generation: store.generation))
        XCTAssertTrue(store.accept(.adminRequired(receipt), generation: store.generation))
        let router = AppRouter(updates: store)
        XCTAssertEqual(SoftwareUpdateChrome.presented(
            upToDate: false, couldntCheck: false, unattended: false, pendingRecovery: false,
            ready: false, downloadVersion: nil, state: store.state), .adminRequired)
        let admin = layout(SoftwareUpdateContent(router: router, store: store))
        XCTAssertGreaterThan(admin.width, 200)
        XCTAssertGreaterThan(admin.height, 40)

        XCTAssertTrue(store.accept(.staged(receipt), generation: store.generation))
        XCTAssertTrue(store.accept(.handoffAccepted(receipt), generation: store.generation))
        XCTAssertEqual(SoftwareUpdateChrome.presented(
            upToDate: false, couldntCheck: false, unattended: false, pendingRecovery: false,
            ready: false, downloadVersion: nil, state: store.state), .closing)
        XCTAssertGreaterThan(layout(SoftwareUpdateContent(router: router, store: store)).height, 20)

        let idle = UpdateStore()
        let finished = AppRouter(updates: idle)
        XCTAssertEqual(SoftwareUpdateChrome.presented(
            upToDate: false, couldntCheck: false, unattended: false, pendingRecovery: false,
            ready: false, downloadVersion: nil, state: idle.state), .finished)
        XCTAssertGreaterThan(layout(SoftwareUpdateContent(router: finished, store: idle)).width, 100)

        let helper = layout(UpdateRootView(softwareUpdate: false).environmentObject(AppRouter()))
        XCTAssertGreaterThan(helper.width, 40)
    }

    func testStrikeFramesFollowTheReviewedBeats() {
        _ = NSApplication.shared
        let screen = CGRect(x: 0, y: 0, width: 180, height: 120)
        let done = CGRect(x: 70, y: 20, width: 40, height: 16)
        let item = CGRect(x: 80, y: 100, width: 28, height: 18)
        let full = FinishSetupStrikeScene(screenFrame: screen, doneButton: done, statusItem: item, reduced: false)
        let reduced = FinishSetupStrikeScene(screenFrame: screen, doneButton: done, statusItem: item, reduced: true)
        let size = NSSize(width: 180, height: 120)
        let flash = luma(StrikeFrame(scene: full, time: FinishSetupStrikeTimeline.impact, showsArc: true, reduced: false), size: size)
        let black = luma(StrikeFrame(scene: full, time: FinishSetupStrikeTimeline.impact + 3.0 / 60.0, showsArc: true, reduced: false), size: size)
        XCTAssertNotNil(flash)
        XCTAssertNotNil(black)
        XCTAssertGreaterThan(flash ?? 0, (black ?? 255) + 20, "The impact flash is brighter than the black frame after it")

        let beats: [TimeInterval] = [
            0, 0.2, 0.32, 0.43, 0.50, 0.64, 0.80, 1.08, 1.12, 1.20, 1.50, 2.2
        ]
        for time in beats {
            let painted = luma(StrikeFrame(scene: full, time: time, showsArc: true, reduced: false), size: size)
            XCTAssertNotNil(painted, "frame \(time)")
        }
        XCTAssertNotNil(luma(StrikeFrame(scene: full, time: 1.2, showsArc: false, reduced: false), size: size))
        let calm = luma(StrikeFrame(scene: reduced, time: 0, showsArc: true, reduced: true), size: size)
        XCTAssertNotNil(calm)
        XCTAssertLessThan(calm ?? 255, flash ?? 0, "Reduce Motion is a glow, not the full-screen flash")

        let state = FinishSetupStrikeState(scene: reduced, start: Date().addingTimeInterval(-0.2))
        XCTAssertNotNil(luma(FinishSetupStrikeView(state: state), size: size))
        let live = FinishSetupStrikeState(scene: full, start: Date().addingTimeInterval(-0.5))
        live.showsMenuBarArc = true
        XCTAssertNotNil(luma(FinishSetupStrikeView(state: live), size: size))

        XCTAssertEqual(FinishSetupStrikeRenderer.clamp(-0.2), 0)
        XCTAssertEqual(FinishSetupStrikeRenderer.clamp(1.4), 1)
        XCTAssertEqual(FinishSetupStrikeRenderer.ease(0), 0)
        XCTAssertEqual(FinishSetupStrikeRenderer.ease(1), 1, accuracy: 0.0001)
        let points = [CGPoint(x: 0, y: 0), CGPoint(x: 8, y: 0), CGPoint(x: 16, y: 0)]
        XCTAssertEqual(FinishSetupStrikeRenderer.jittered(points, amount: 0, seed: 3), points)
        XCTAssertEqual(FinishSetupStrikeRenderer.jittered(points, amount: 4, seed: 3).count, 3)
    }

    func testMotionModifiersAttachWhileTheWindowIsVisibleAndStayStillWhenSuppressed() {
        _ = NSApplication.shared
        let host = NSHostingView(rootView: MotionProbe())
        host.frame = NSRect(x: 0, y: 0, width: 120, height: 40)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.contentView = host
        window.orderFrontRegardless()
        host.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(host.fittingSize.width, 10)
        window.orderOut(nil)

        let suppressed = NSHostingView(rootView: MotionProbe().environment(\.wattMotionSuppressed, true))
        suppressed.frame = host.frame
        suppressed.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(suppressed.fittingSize.height, 0)
        let unit = SystemUpdateJitter().unit()
        XCTAssertTrue((0...1).contains(unit))
    }

    private func pair(id: UUID, startedAt: Date, cpu: Double, gpu: Double) -> ComponentEstimatePair {
        ComponentEstimatePair(acquisitionID: id, startedAt: startedAt, duration: 1,
                              cpuWatts: cpu, gpuWatts: gpu, provenance: "powermetrics")
    }

    private func layout<V: View>(_ view: V) -> NSSize {
        let host = NSHostingView(rootView: view)
        host.frame = NSRect(x: 0, y: 0, width: 640, height: 800)
        host.layoutSubtreeIfNeeded()
        return host.fittingSize
    }

    private func luma<V: View>(_ view: V, size: NSSize) -> Double? {
        let renderer = ImageRenderer(content: view.frame(width: size.width, height: size.height))
        renderer.scale = 1
        renderer.proposedSize = ProposedViewSize(width: size.width, height: size.height)
        guard let image = renderer.nsImage else { return nil }
        var rect = NSRect(origin: .zero, size: image.size)
        guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
        let width = cg.width
        let height = cg.height
        guard width > 0, height > 0, let data = cg.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return nil }
        let row = cg.bytesPerRow
        let bpp = max(cg.bitsPerPixel / 8, 1)
        var sum = 0.0
        var count = 0
        for y in stride(from: 0, to: height, by: 4) {
            for x in stride(from: 0, to: width, by: 4) {
                let index = y * row + x * bpp
                guard index + 2 < CFDataGetLength(data) else { continue }
                sum += (Double(bytes[index]) + Double(bytes[index + 1]) + Double(bytes[index + 2])) / 3
                count += 1
            }
        }
        guard count > 0 else { return nil }
        return sum / Double(count)
    }
}

private struct StrikeFrame: View {
    var scene: FinishSetupStrikeScene
    var time: TimeInterval
    var showsArc: Bool
    var reduced: Bool

    var body: some View {
        Canvas { context, _ in
            if reduced {
                FinishSetupStrikeRenderer.drawReduced(in: context, scene: scene, showsStatusItem: showsArc)
            } else {
                FinishSetupStrikeRenderer.draw(in: context, scene: scene, showsArc: showsArc, time: time)
            }
        }
        .frame(width: scene.size.width, height: scene.size.height)
    }
}

private struct MotionProbe: View {
    @State private var visible = false
    @State private var flag = false

    var body: some View {
        Text(flag ? "12.4 W" : "12.0 W")
            .wattTextMotion(displayed: flag ? "12.4 W" : "12.0 W", number: flag ? 12.4 : 12, enabled: true)
            .wattFade(when: flag, enabled: true)
            .wattAnimate(.settle, value: flag, enabled: true)
            .wattPointerFeedback(enabled: true)
            .wattObserveSurface($visible)
            .onAppear { flag = true }
    }
}

@MainActor
private final class ScriptedComponents: ComponentTelemetryService {
    var next: ServiceOutcome<ComponentEstimatePair> = .failure(.disconnected)
    var onSample: () -> Void = FixtureCallbacks.ignore
    func sampleComponents() async -> ServiceOutcome<ComponentEstimatePair> {
        onSample()
        return next
    }
}
