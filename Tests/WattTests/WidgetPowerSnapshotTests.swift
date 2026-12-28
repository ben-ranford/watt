import Foundation
import XCTest
@testable import Watt

@MainActor
final class WidgetPowerSnapshotTests: XCTestCase {
    func testBoundedSnapshotAndReloadCadences() {
        let now = Date()
        let publish = WidgetPowerPublisher.publishInterval
        let reload = WidgetPowerSnapshot.reloadInterval
        XCTAssertEqual(publish, 30)
        XCTAssertEqual(reload, 5 * 60)
        XCTAssertLessThan(reload, WidgetPowerSnapshot.maximumAge)
        for interval in [publish, reload] {
            XCTAssertTrue(WidgetPowerPublisher.intervalDue(since: nil, at: now, interval: interval))
            XCTAssertFalse(WidgetPowerPublisher.intervalDue(since: now, at: now, interval: interval))
            XCTAssertFalse(WidgetPowerPublisher.intervalDue(since: now, at: now.addingTimeInterval(interval - 1), interval: interval))
            XCTAssertTrue(WidgetPowerPublisher.intervalDue(since: now, at: now.addingTimeInterval(interval), interval: interval))
            XCTAssertTrue(WidgetPowerPublisher.intervalDue(since: now, at: now.addingTimeInterval(-1), interval: interval))
        }
    }

    func testSnapshotRoundTripAndExpiry() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("snapshot")
        let now = Date()
        let snapshot = WidgetPowerSnapshot(timestamp: now, title: "System Draw", value: "12.0 W",
                                           batteryPercentage: nil, batteryStatus: nil)
        XCTAssertNil(WidgetPowerSnapshot.read(from: url, at: now))
        try snapshot.write(to: url)
        XCTAssertEqual(WidgetPowerSnapshot.read(from: url, at: now), snapshot)
        XCTAssertNil(WidgetPowerSnapshot.read(from: url, at: now.addingTimeInterval(-1)))
        XCTAssertNil(WidgetPowerSnapshot.read(from: url, at: now.addingTimeInterval(1800)))
        try Data("invalid".utf8).write(to: url)
        XCTAssertNil(WidgetPowerSnapshot.read(from: url, at: now))
    }

    func testDisplayModesAndBatteryState() {
        let reading = PowerReading(
            mode: .charging,
            watts: 5,
            battery: .init(batteryPercentage: 65, batteryState: .charging),
            telemetry: .init(chargerWatts: 18, systemWatts: 13),
            observation: .init(capabilities: .init(battery: .available, charger: .available, systemDraw: .available), source: .system)
        )
        let delta = WidgetPowerPublisher.snapshot(reading, mode: .delta, precision: .whole)
        XCTAssertEqual(delta.value, "+5 W")
        XCTAssertEqual(delta.batteryPercentage, 65)
        XCTAssertEqual(delta.batteryStatus, "Charging")
        XCTAssertEqual(WidgetPowerPublisher.snapshot(reading, mode: .charger, precision: .decimal).value, "18.0 W")
        XCTAssertEqual(WidgetPowerPublisher.snapshot(reading, mode: .components, precision: .decimal).value, "13.0 W")
        XCTAssertNil(WidgetPowerPublisher.snapshot(reading, mode: .iconOnly, precision: .whole).value)
    }

    func testBatteryAndDesktopSnapshots() {
        let battery = PowerReading(
            mode: .onBattery,
            watts: -8,
            battery: .init(batteryPercentage: 45, batteryState: .discharging),
            observation: .init(capabilities: .init(battery: .available, charger: .disconnected), source: .system)
        )
        let batterySnapshot = WidgetPowerPublisher.snapshot(battery, mode: .delta, precision: .whole)
        XCTAssertEqual(batterySnapshot.value, "-8 W")
        XCTAssertEqual(batterySnapshot.batteryStatus, "On battery")
        XCTAssertEqual(batterySnapshot.batteryPercentage, 45)

        let desktop = PowerReading(
            mode: .systemDraw,
            watts: nil,
            battery: .init(batteryState: .noBattery),
            telemetry: .init(systemWatts: 25),
            observation: .init(capabilities: .init(systemDraw: .available), source: .system)
        )
        let desktopSnapshot = WidgetPowerPublisher.snapshot(desktop, mode: .draw, precision: .whole)
        XCTAssertEqual(desktopSnapshot.value, "25 W")
        XCTAssertNil(desktopSnapshot.batteryPercentage)
        XCTAssertNil(desktopSnapshot.batteryStatus)
    }

    func testNoBatteryAndMissingMeasurementRemainAbsent() {
        let reading = PowerReading(
            mode: .noReading,
            watts: nil,
            battery: .init(batteryState: .noBattery),
            observation: .init(source: .system)
        )
        let snapshot = WidgetPowerPublisher.snapshot(reading, mode: .draw, precision: .whole)
        XCTAssertNil(snapshot.value)
        XCTAssertNil(snapshot.batteryPercentage)
        XCTAssertNil(snapshot.batteryStatus)
    }
}
