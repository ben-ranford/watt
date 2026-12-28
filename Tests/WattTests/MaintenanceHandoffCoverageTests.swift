import AppKit
import SwiftUI
import XCTest
@testable import Watt
#if SWIFT_PACKAGE
import WattMaintenanceShared
#endif

/// The maintenance handoff rejects a bad companion before it launches anything.
@MainActor
final class MaintenanceHandoffCoverageTests: XCTestCase {
    func testHandoffRefusesABadCompanionAndAForeignRequest() async throws {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("watt-handoff-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let executable = directory.appendingPathComponent("WattMaintenance")
        try Data("not a helper".utf8).write(to: executable)
        let hash = Data(repeating: 0xAB, count: 20)
        let id = UUID()

        XCTAssertThrowsError(try MaintenanceHandoff(executable: executable, expectedCodeHash: Data(count: 19),
                                                     installationID: id, generation: 1))
        XCTAssertThrowsError(try MaintenanceHandoff(executable: executable, expectedCodeHash: hash,
                                                     installationID: id, generation: 0))
        let renamed = directory.appendingPathComponent("Watt")
        try Data("not a helper".utf8).write(to: renamed)
        XCTAssertThrowsError(try MaintenanceHandoff(executable: renamed, expectedCodeHash: hash,
                                                     installationID: id, generation: 1))

        let handoff = try MaintenanceHandoff(executable: executable, expectedCodeHash: hash,
                                              installationID: id, generation: 4)
        let parent = try MaintenanceProcessWitness.observe(pid: ProcessInfo.processInfo.processIdentifier)
        let receipt = MaintenanceReceipt(createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        let foreign = try MaintenanceRequest(receipt: receipt, installationID: UUID(), generation: 4,
                                              operation: .removeHelper, parent: parent)
        let refused = await handoff.submit(foreign)
        guard case .interrupted(let returned, let reason) = refused else {
            return XCTFail("A foreign installation must not be accepted")
        }
        XCTAssertEqual(returned, receipt)
        XCTAssertEqual(reason, "untrustedIdentity")

        let owned = try MaintenanceRequest(receipt: receipt, installationID: id, generation: 4,
                                            operation: .removeHelper, parent: parent)
        let accepted = await handoff.submit(owned)
        guard case .adminRequired(let adminReceipt) = accepted else {
            return XCTFail("A matching request stops before any process is launched")
        }
        XCTAssertEqual(adminReceipt, receipt)

        if let enrolled = try? MaintenanceRemovalPlan.enroll(installationID: id, generation: 4, parent: parent) {
            let wrongGeneration = try MaintenanceRequest(receipt: receipt, installationID: id, generation: 4,
                                                          operation: .removeHelper, parent: parent)
            let uninstall = await handoff.submitUninstall(wrongGeneration, plan: enrolled, releaseOwnership: FixtureCallbacks.ignore)
            guard case .interrupted(let interrupted, let why) = uninstall else {
                return XCTFail("Uninstall does not start without a removal plan for this request")
            }
            XCTAssertEqual(interrupted, receipt)
            XCTAssertEqual(why, "interruptedRemoval")
        }

        let quiet = await handoff.inspect(receipt)
        guard case .interrupted(let inspected, let status) = quiet else {
            return XCTFail("Nothing is in flight to inspect")
        }
        XCTAssertEqual(inspected, receipt)
        XCTAssertEqual(status, "unknownStatus")
    }

    func testMenuBarLabelAndUpdateChromeLayOutTheirBranches() {
        _ = NSApplication.shared
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding.completed = true
        let readings: [PowerReading] = [.sampleCharging, .sampleOnBattery, .sampleDesktopSystemDraw, .unavailable]
        for mode in WattDisplayMode.allCases {
            preferences.displayMode = mode
            preferences.batteryPercentageStyle = mode == .iconOnly ? .alone : .withReading
            preferences.menuBarIcon = mode == .iconOnly ? .battery : .bolt
            for reading in readings {
                let store = PowerReadingStore(currentReading: reading, clock: FakeWattClock(now: reading.timestamp))
                let host = NSHostingView(rootView: MenuBarStatusLabel(reading: store.statusReading, preferences: preferences)
                    .frame(width: 160, height: 22))
                host.layoutSubtreeIfNeeded()
                XCTAssertGreaterThan(host.fittingSize.height, 0, "\(mode) \(reading.mode)")
            }
        }
        let slot = MenuBarPercentageSlot(visible: "64%", standalone: false)
        let slotHost = NSHostingView(rootView: MenuBarPercentageSlotView(slot: slot))
        slotHost.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(slotHost.fittingSize.width, 0)

        let store = UpdateStore()
        XCTAssertTrue(store.accept(.checking, generation: store.generation))
        let router = AppRouter(updateService: FakeUpdateService(), updates: store)
        let checking = NSHostingView(rootView: UpdateCheckingContent(router: router, store: store))
        checking.frame = NSRect(x: 0, y: 0, width: 420, height: 160)
        checking.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(checking.fittingSize.width, 100)

        XCTAssertTrue(store.accept(.available(version: "1.2.0"), generation: store.generation))
        router.startUpdateDownload(version: "1.2.0", generation: store.generation)
        let downloading = NSHostingView(rootView: UpdateDownloadingContent(router: router, store: store, version: "1.2.0"))
        downloading.layoutSubtreeIfNeeded()
        XCTAssertGreaterThan(downloading.fittingSize.height, 40)

        let anchor = StatusAnchorView(frame: NSRect(x: 0, y: 0, width: 40, height: 20))
        anchor.captureChargingStatusItem()
        XCTAssertNil(anchor.window)
    }
}
