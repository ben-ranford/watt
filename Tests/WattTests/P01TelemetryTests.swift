import XCTest
import IOKit.ps
@testable import Watt

final class P01TelemetryTests: XCTestCase {
    private let time = Date(timeIntervalSince1970: 1_700_000_000)
    private func battery(_ changes: [String: Any] = [:]) -> [String: Any] {
        [kIOPSTypeKey: kIOPSInternalBatteryType, kIOPSIsPresentKey: true,
         kIOPSIsChargingKey: true, kIOPSIsChargedKey: false,
         kIOPSPowerSourceStateKey: kIOPSACPowerValue,
         kIOPSCurrentCapacityKey: 64, kIOPSMaxCapacityKey: 100].merging(changes) { _, new in new }
    }
    private func parse(_ descriptions: [[String: Any]], source: String? = kIOPSACPowerValue) throws -> PowerReading {
        try SystemPowerSourceParser.parse(.init(descriptions: descriptions, providingSource: source, timestamp: time))
    }

    private struct DrawInput {
        var systemTotal: Double? = nil
        var dcInput: Double? = nil
    }

    private func parseSnapshot(_ descriptions: [[String: Any]], source: String? = kIOPSACPowerValue,
                               properties: [String: Any]? = nil, external: [String: Any]? = nil,
                               draw: DrawInput = .init(), at timestamp: Date? = nil,
                               ports: [SystemChargerInput] = []) throws -> PowerReading {
        try SystemPowerSourceParser.parse(.init(
            descriptions: descriptions,
            providingSource: source,
            timestamp: timestamp ?? time,
            batteryProperties: properties,
            externalAdapter: external,
            draw: .init(systemTotalWatts: draw.systemTotal, dcInputWatts: draw.dcInput),
            chargerInputs: ports
        ))
    }

    private func chargingTelemetry(description: String = "pd charger") -> [String: Any] {
        [
            "PowerTelemetryData": [
                "BatteryPower": 42_100,
                "SystemPowerIn": 65_000,
                "SystemLoad": 22_900
            ],
            "AdapterDetails": ["Watts": 96, "Description": description]
        ]
    }

    private func parseTelemetry(_ telemetry: [String: Any], source: String? = kIOPSACPowerValue) throws -> PowerReading {
        try SystemPowerSourceParser.parse(.init(
            descriptions: [battery()], providingSource: source, timestamp: time,
            batteryProperties: ["PowerTelemetryData": telemetry]))
    }

    func testBatteryHealthNestedAndLegacyProperties() throws {
        let nested = try parseSnapshot([battery()], properties: [
            "CycleCount": 0, "MaxCapacity": 100,
            "BatteryData": ["DesignCapacity": 6249, "AppleRawMaxCapacity": 6321, "NominalChargeCapacity": 6473]
        ])
        XCTAssertEqual(nested.batteryHealth, BatteryHealth(cycleCount: 0, designCapacity: 6249, fullChargeCapacity: 6321))
        let legacy = try parseSnapshot([battery()], properties: [
            "CycleCount": 17, "DesignCapacity": 6000, "FullChargeCapacity": 5820
        ])
        XCTAssertEqual(legacy.batteryHealth, BatteryHealth(cycleCount: 17, designCapacity: 6000, fullChargeCapacity: 5820))
        XCTAssertEqual(legacy.replacingSystemDraw(8, origin: .smc).batteryHealth, legacy.batteryHealth)
    }

    func testBatteryHealthMissingInvalidAndNoBattery() throws {
        XCTAssertNil(try parseSnapshot([battery()], properties: ["MaxCapacity": 100]).batteryHealth)
        XCTAssertNil(try parseSnapshot([battery()], properties: [
            "CycleCount": true, "DesignCapacity": 0, "AppleRawMaxCapacity": -1,
            "NominalChargeCapacity": 2.5
        ]).batteryHealth)
        XCTAssertNil(try parseSnapshot([], properties: ["CycleCount": 5, "DesignCapacity": 6000]).batteryHealth)
        let partial = try parseSnapshot([battery()], properties: [
            "CycleCount": -1, "AppleRawMaxCapacity": "invalid",
            "BatteryData": ["FullChargeCapacity": 5900]
        ])
        XCTAssertEqual(partial.batteryHealth, BatteryHealth(cycleCount: nil, designCapacity: nil, fullChargeCapacity: 5900))
    }

    func testPresentChargingBatteryHasMetadataButNeverWatts() throws {
        let reading = try parse([battery(["Watts": 140, "Voltage": 12000, "Amperage": 2000])])
        XCTAssertEqual(reading.batteryState, .charging)
        XCTAssertEqual(reading.mode, .charging)
        XCTAssertEqual(reading.batteryPercentage, 64)
        XCTAssertEqual(reading.source, .system)
        XCTAssertEqual(reading.timestamp, time)
        XCTAssertEqual(reading.capabilities, .init(battery: .available, charger: .unsupported, systemDraw: .unsupported, components: .unsupported))
        XCTAssertNil(reading.watts)
        XCTAssertNil(reading.chargerWatts)
        XCTAssertNil(reading.systemWatts)
        XCTAssertTrue(reading.components.isEmpty)
        for mode in WattDisplayMode.allCases { XCTAssertNil(reading.value(for: mode)) }
        XCTAssertEqual(PowerFormatter.watts(reading.watts), "—")
        try reading.validate()
    }

    func testRegistryTelemetryMapsChargingRateChargerInputAndSystemDraw() throws {
        let reading = try parseTelemetry([
            "BatteryPower": 42_100,
            "SystemPowerIn": 65_000,
            "SystemLoad": 22_900
        ])

        XCTAssertEqual(reading.batteryState, .charging)
        XCTAssertEqual(try XCTUnwrap(reading.watts), 42.1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.chargerWatts), 65, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 22.9, accuracy: 0.001)
        XCTAssertEqual(reading.capabilities,
                       .init(battery: .available, charger: .available,
                             systemDraw: .available, components: .unsupported))
        XCTAssertEqual(try XCTUnwrap(reading.value(for: .delta)), 42.1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.value(for: .charger)), 65, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.value(for: .draw)), 22.9, accuracy: 0.001)
        try reading.validate()
    }

    func testRegistryTelemetrySurvivesUnknownBatteryState() throws {
        let snapshot = battery([
            kIOPSIsChargingKey: false,
            kIOPSIsChargedKey: false
        ])
        let reading = try SystemPowerSourceParser.parse(.init(
            descriptions: [snapshot], providingSource: kIOPSACPowerValue,
            timestamp: time,
            batteryProperties: ["PowerTelemetryData": [
                "BatteryPower": 0,
                "SystemPowerIn": 24_000,
                "SystemLoad": 18_000
            ]]))

        XCTAssertEqual(reading.batteryState, .unknown)
        XCTAssertEqual(reading.mode, .chargerInput)
        XCTAssertEqual(reading.capabilities.battery, .available)
        XCTAssertEqual(try XCTUnwrap(reading.watts), 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.chargerWatts), 24, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 18, accuracy: 0.001)
        XCTAssertTrue(reading.hasCurrentSample)
        XCTAssertEqual(try XCTUnwrap(reading.value(for: .charger)), 24, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.value(for: .draw)), 18, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.value(for: .delta)), 0, accuracy: 0.001)
        let panel = StatusPanelModel(reading: reading)
        XCTAssertEqual(panel.state, .standard)
        XCTAssertEqual(panel.title, "Not charging")
        XCTAssertEqual(panel.headlineValue, "0.0 W")
        XCTAssertEqual(panel.battery, "0.0 W")
        XCTAssertNotEqual(panel.headlineValue, "—")
        XCTAssertEqual(panel.charger, "24.0 W")
        XCTAssertEqual(panel.system, "18.0 W")
        XCTAssertNil(panel.panelHeight)
        try reading.validate()
    }

    func testBatterylessSystemTelemetryUsesSystemDrawMode() throws {
        let reading = try SystemPowerSourceParser.parse(.init(
            descriptions: [], providingSource: kIOPSACPowerValue, timestamp: time,
            batteryProperties: ["PowerTelemetryData": ["SystemLoad": 12_500]]))

        XCTAssertEqual(reading.batteryState, .noBattery)
        XCTAssertEqual(reading.mode, .systemDraw)
        XCTAssertTrue(reading.hasCurrentSample)
        XCTAssertEqual(try XCTUnwrap(reading.value(for: .draw)), 12.5, accuracy: 0.001)
        try reading.validate()
    }

    func testRegistryTelemetryUsesNegativeBatteryRateWhenDischarging() throws {
        let discharging = battery([
            kIOPSIsChargingKey: false,
            kIOPSIsChargedKey: false,
            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue
        ])
        // Signed milliwatts, the same bits wrapped as a uint64 (ioreg prints
        // 18446744073709540986 for -10630 mW), and a legacy positive magnitude.
        let reportedWrap = UInt64(18_446_744_073_709_540_986)
        XCTAssertEqual(Int64(bitPattern: reportedWrap), -10_630)
        let cases: [(Any, Double)] = [
            (-18_400, -18.4),
            (UInt64(bitPattern: Int64(-18_400)), -18.4),
            (18_400, -18.4),
            (reportedWrap, -10.630)
        ]
        for (power, expected) in cases {
            let reading = try SystemPowerSourceParser.parse(.init(
                descriptions: [discharging], providingSource: kIOPSBatteryPowerValue,
                timestamp: time,
                batteryProperties: ["PowerTelemetryData": [
                    "BatteryPower": power,
                    "SystemPowerIn": 0,
                    "SystemLoad": 18_400
                ]]))

            XCTAssertEqual(try XCTUnwrap(reading.watts), expected, accuracy: 0.001, "\(power)")
            XCTAssertNil(reading.chargerWatts, "\(power)")
            XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 18.4, accuracy: 0.001, "\(power)")
            XCTAssertEqual(reading.capabilities.charger, .disconnected, "\(power)")
            XCTAssertEqual(reading.mode, .onBattery, "\(power)")
            let panel = StatusPanelModel(reading: reading)
            XCTAssertEqual(panel.state, .standard, "\(power)")
            XCTAssertEqual(panel.title, "On battery", "\(power)")
            XCTAssertEqual(panel.system, "18.4 W", "\(power)")
            let batteryLabel = abs(expected + 10.630) < 0.000_1 ? "−10.6 W" : "−18.4 W"
            XCTAssertEqual(panel.battery, batteryLabel, "\(power)")
            try reading.validate()
        }
    }

    func testOnBatteryPanelKeepsSystemDrawWhenBatteryPowerIsUnreadable() throws {
        let discharging = battery([
            kIOPSIsChargingKey: false,
            kIOPSIsChargedKey: false,
            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue
        ])
        let reading = try SystemPowerSourceParser.parse(.init(
            descriptions: [discharging], providingSource: kIOPSBatteryPowerValue,
            timestamp: time,
            batteryProperties: ["PowerTelemetryData": [
                "BatteryPower": "18400",
                "SystemPowerIn": 0,
                "SystemLoad": 12_800
            ]]))

        XCTAssertEqual(reading.mode, .onBattery)
        XCTAssertNil(reading.watts)
        XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 12.8, accuracy: 0.001)
        let panel = StatusPanelModel(reading: reading)
        XCTAssertEqual(panel.state, .standard)
        XCTAssertEqual(panel.title, "On battery")
        XCTAssertEqual(panel.system, "12.8 W")
        XCTAssertEqual(panel.battery, "—")
        XCTAssertEqual(panel.charger, "Unplugged")
        XCTAssertNotEqual(panel.title, "No reading")
        try reading.validate()
    }

    /// A busy Mac can drain while plugged in while the battery state still says
    /// charging. The measured negative rate is what the menu bar must show.
    func testBusyMacDrainingWhilePluggedInShowsTheNegativeRate() throws {
        let powers: [Any] = [-4_200, UInt64(bitPattern: Int64(-4_200))]
        for power in powers {
            let reading = try parseTelemetry([
                "BatteryPower": power,
                "SystemPowerIn": 65_000,
                "SystemLoad": 22_900
            ])

            XCTAssertEqual(reading.batteryState, .charging, "\(power)")
            XCTAssertEqual(try XCTUnwrap(reading.watts), -4.2, accuracy: 0.001, "\(power)")
            XCTAssertTrue(reading.hasCurrentSample, "\(power)")
            XCTAssertEqual(try XCTUnwrap(reading.value(for: .delta)), -4.2, accuracy: 0.001, "\(power)")
            XCTAssertEqual(PowerFormatter.watts(reading.value(for: .delta)), "-4.2 W", "\(power)")
            XCTAssertEqual(try XCTUnwrap(reading.chargerWatts), 65, accuracy: 0.001, "\(power)")
            XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 22.9, accuracy: 0.001, "\(power)")
            try reading.validate()
        }
    }

    func testSignedNegativeBatteryPowerKeepsItsSignWhenStateIsUnclassified() throws {
        let snapshot = battery([
            kIOPSIsChargingKey: false,
            kIOPSIsChargedKey: false
        ])
        let reading = try SystemPowerSourceParser.parse(.init(
            descriptions: [snapshot], providingSource: kIOPSACPowerValue,
            timestamp: time,
            batteryProperties: ["PowerTelemetryData": [
                "BatteryPower": -4_200,
                "SystemPowerIn": 24_000,
                "SystemLoad": 18_000
            ]]))

        XCTAssertEqual(reading.batteryState, .unknown)
        XCTAssertEqual(reading.mode, .chargerInput)
        XCTAssertEqual(try XCTUnwrap(reading.watts), -4.2, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 18, accuracy: 0.001)
        try reading.validate()
    }

    @MainActor
    func testLiveUnpluggedChargerModeUsesMeasuredSystemDraw() throws {
        let discharging = battery([
            kIOPSIsChargingKey: false,
            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue
        ])
        let reading = try SystemPowerSourceParser.parse(.init(
            descriptions: [discharging], providingSource: kIOPSBatteryPowerValue,
            timestamp: time,
            batteryProperties: ["PowerTelemetryData": [
                "BatteryPower": 12_000,
                "SystemPowerIn": 0,
                "SystemLoad": 18_400
            ]]))
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.displayMode = .charger
        let label = MenuBarStatusLabel(reading: reading, preferences: preferences)
        XCTAssertEqual(reading.mode, .onBattery)
        XCTAssertEqual(label.text, "18.4 W")
        XCTAssertEqual(label.symbolName, "battery.100percent")
    }

    func testRegistryTelemetryPreservesZeroRateForFullBattery() throws {
        let full = battery([
            kIOPSIsChargingKey: false,
            kIOPSIsChargedKey: true,
            kIOPSCurrentCapacityKey: 100
        ])
        let reading = try SystemPowerSourceParser.parse(.init(
            descriptions: [full], providingSource: kIOPSACPowerValue,
            timestamp: time,
            batteryProperties: ["PowerTelemetryData": [
                "BatteryPower": 0,
                "SystemPowerIn": 6_193,
                "SystemLoad": 6_193
            ]]))

        XCTAssertEqual(reading.batteryState, .full)
        XCTAssertEqual(try XCTUnwrap(reading.watts), 0, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.chargerWatts), 6.193, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 6.193, accuracy: 0.001)
        try reading.validate()
    }

    func testMalformedRegistryTelemetryDoesNotFabricateMeasurements() throws {
        let reading = try parseTelemetry([
            "BatteryPower": "42100",
            "SystemPowerIn": "65000",
            "SystemLoad": true
        ])

        XCTAssertNil(reading.watts)
        XCTAssertNil(reading.chargerWatts)
        XCTAssertNil(reading.systemWatts)
        XCTAssertEqual(reading.capabilities.charger, .unsupported)
        XCTAssertEqual(reading.capabilities.systemDraw, .unsupported)
        try reading.validate()
    }

    func testChargedIsNotInferredFromPercentageAndHoldIsNotGuessed() throws {
        let charged = try parse([battery([kIOPSIsChargingKey: false, kIOPSIsChargedKey: true, kIOPSCurrentCapacityKey: 95])])
        XCTAssertEqual(charged.batteryState, .full)
        XCTAssertEqual(charged.mode, .charged)
        XCTAssertEqual(try parse([battery([kIOPSCurrentCapacityKey: 100])]).batteryState, .charging)
        XCTAssertEqual(try parse([battery([kIOPSIsChargingKey: false])]).batteryState, .unknown)
        XCTAssertEqual(try parse([battery([kIOPSIsChargedKey: true])]).batteryState, .unknown)
    }

    func testDischargingAndProvidingSourcesRemainIndependent() throws {
        let discharging = battery([kIOPSIsChargingKey: false, kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue])
        for (source, detail) in [(kIOPSACPowerValue, "AC"), (kIOPSBatteryPowerValue, "Battery"), (kIOPMUPSPowerKey, "UPS")] {
            let reading = try parse([discharging], source: source)
            XCTAssertEqual(reading.batteryState, .discharging)
            XCTAssertEqual(reading.mode, .onBattery)
            XCTAssertEqual(reading.detail, "Power source: \(detail)")
        }
        XCTAssertNil(try parse([discharging], source: "invalid").detail)
        XCTAssertNil(try parse([discharging], source: nil).detail)
    }

    func testAbsentBatteryAndUPSDoNotBecomeInternalBattery() throws {
        for descriptions in [[], [battery([kIOPSIsPresentKey: false])], [[kIOPSTypeKey: kIOPSUPSType, kIOPSIsPresentKey: true]]] {
            let reading = try parse(descriptions)
            XCTAssertEqual(reading.batteryState, .noBattery)
            XCTAssertEqual(reading.capabilities.battery, .unsupported)
            XCTAssertNil(reading.batteryPercentage)
            XCTAssertNil(reading.watts)
            try reading.validate()
        }
        XCTAssertThrowsError(try parse([battery(), battery()]))
    }

    func testMissingAndInvalidKeysNeverBecomeFalseOrZero() throws {
        for description: [String: Any] in [[:], [kIOPSTypeKey: kIOPSInternalBatteryType], battery([kIOPSIsPresentKey: 1]), battery([kIOPSIsPresentKey: "true"])] {
            let reading = try parse([description])
            XCTAssertEqual(reading.batteryState, .unknown)
            XCTAssertEqual(reading.capabilities.battery, .unknown)
            XCTAssertNil(reading.batteryPercentage)
        }
        XCTAssertEqual(try parse([battery([kIOPSIsChargingKey: 1])]).batteryState, .unknown)
        for key in [kIOPSIsChargingKey, kIOPSPowerSourceStateKey] {
            var description = battery(); description.removeValue(forKey: key)
            XCTAssertEqual(try parse([description]).batteryState, .unknown)
        }
        for value: Any in ["64", true, -1, 101, Double.nan, Double.infinity, 2.5] {
            XCTAssertNil(try parse([battery([kIOPSCurrentCapacityKey: value])]).batteryPercentage)
        }
        for value: Any in ["100", false, 0, -100, Double.nan] {
            XCTAssertNil(try parse([battery([kIOPSMaxCapacityKey: value])]).batteryPercentage)
        }
        var missing = battery(); missing.removeValue(forKey: kIOPSCurrentCapacityKey)
        XCTAssertNil(try parse([missing]).batteryPercentage)
        XCTAssertEqual(try parse([battery([kIOPSCurrentCapacityKey: 0])]).batteryPercentage, 0)
        XCTAssertEqual(try parse([battery([kIOPSCurrentCapacityKey: 2500, kIOPSMaxCapacityKey: 5000])]).batteryPercentage, 50)
    }

    @MainActor func testClockFreshStaleRecoveryAndFailures() async throws {
        let clock = FakeWattClock(now: time)
        let description = battery()
        let service = SystemPowerSourceTelemetryService(clock: clock) { date in
            .init(descriptions: [description], providingSource: kIOPSACPowerValue, timestamp: date)
        }
        guard case .success(let reading) = await service.sample() else { return XCTFail("Expected sample") }
        let store = PowerReadingStore(currentReading: reading, clock: clock)
        XCTAssertEqual(store.freshness(maximumAge: 5), .fresh)
        clock.advance(by: 6)
        XCTAssertEqual(store.freshness(maximumAge: 5), .stale)
        guard case .success(let next) = await service.sample() else { return XCTFail("Expected fresh sample") }
        XCTAssertTrue(store.accept(next, generation: store.generation))
        XCTAssertEqual(store.freshness(maximumAge: 5), .fresh)
        let cached = SystemPowerSourceTelemetryService(clock: clock) { _ in
            .init(descriptions: [description], providingSource: nil, timestamp: reading.timestamp)
        }
        guard case .success(let stale) = await cached.sample() else { return XCTFail("Expected cached sample") }
        XCTAssertEqual(stale.timestamp, reading.timestamp)
        XCTAssertEqual(stale.freshness(at: clock.now, maximumAge: 5), .stale)
        let missing = SystemPowerSourceTelemetryService(clock: clock) { _ in nil }
        assertFailure(await missing.sample(), .unknownStatus)
        for date in [clock.now.addingTimeInterval(1), Date(timeIntervalSince1970: .nan)] {
            let invalid = SystemPowerSourceTelemetryService(clock: clock) { _ in
                .init(descriptions: [], providingSource: nil, timestamp: date)
            }
            assertFailure(await invalid.sample(), .invalidData)
        }
    }

    @MainActor func testCancellationBeforeAndDuringProvider() async {
        var called = false
        let service = SystemPowerSourceTelemetryService { date in
            called = true
            return .init(descriptions: [], providingSource: nil, timestamp: date)
        }
        let task = Task { @MainActor in await service.sample() }
        task.cancel()
        assertFailure(await task.value, .cancelled)
        XCTAssertFalse(called)
        let interrupted = SystemPowerSourceTelemetryService { date in
            withUnsafeCurrentTask { $0?.cancel() }
            return .init(descriptions: [], providingSource: nil, timestamp: date)
        }
        let during = Task { @MainActor in await interrupted.sample() }
        assertFailure(await during.value, .cancelled)
    }

    func testAppleSiliconChargingFillsAdapterSubtitleAndTimeToFull() throws {
        let reading = try parseSnapshot([battery([
            kIOPSTimeToFullChargeKey: 38,
            kIOPSTimeToEmptyKey: -1
        ])], properties: [
            "PowerTelemetryData": [
                "BatteryPower": 42_100,
                "SystemPowerIn": 65_000,
                "SystemLoad": 22_900
            ],
            "AdapterDetails": [
                "Watts": 96,
                "Description": "pd charger",
                "Current": 4_800,
                "AdapterVoltage": 20_000,
                "IsWireless": false,
                "FamilyCode": -536_854_518,
                "SharedSource": false
            ]
        ])

        XCTAssertEqual(reading.batteryState, .charging)
        XCTAssertEqual(try XCTUnwrap(reading.watts), 42.1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.chargerWatts), 65, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 22.9, accuracy: 0.001)
        XCTAssertEqual(reading.adapterRatedWatts, 96)
        XCTAssertEqual(reading.adapterName, "USB-C charger")
        XCTAssertEqual(reading.adapterSubtitle, "96 W USB-C charger")
        XCTAssertEqual(reading.detail, "full in about 38 min")
        let panel = StatusPanelModel(reading: reading)
        XCTAssertEqual(panel.charger, "65.0 W")
        XCTAssertEqual(panel.battery, "+42.1 W")
        XCTAssertEqual(panel.chargerSubtitle, "96 W charger")
        XCTAssertEqual(panel.subtitle, "64% · full in about 38 min")
        XCTAssertEqual(panel.accessibilityRows.first?.subtitle, "96 W charger")
        XCTAssertNotEqual(panel.charger, "96.0 W")
        XCTAssertNotEqual(panel.charger, "0.0 W")
        let presented = reading.presenting(nil)
        XCTAssertEqual(presented.adapterRatedWatts, 96)
        XCTAssertEqual(presented.adapterName, "USB-C charger")
        XCTAssertEqual(presented.detail, reading.detail)
        let fixture = StatusPanelModel(reading: reading, chargerDescription: "67 W USB-C charger")
        XCTAssertEqual(fixture.chargerSubtitle, "67 W USB-C charger")
        try reading.validate()
    }

    func testIntelRawAdapterNameKeepsMeasuredChargeRate() throws {
        let details = NSMutableDictionary()
        details["Watts"] = 87
        details["Description"] = ""
        details["Name"] = "Apple 87W USB-C Power Adapter"
        details["IsWireless"] = false
        details["Current"] = 4_300
        let reading = try parseSnapshot([battery([kIOPSTimeToFullChargeKey: 90])], properties: [
            "PowerTelemetryData": [
                "BatteryPower": 20_000,
                "SystemPowerIn": 60_000,
                "SystemLoad": 40_000
            ],
            "AppleRawAdapterDetails": details
        ])

        XCTAssertEqual(try XCTUnwrap(reading.watts), 20, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.chargerWatts), 60, accuracy: 0.001)
        XCTAssertEqual(reading.adapterSubtitle, "Apple 87 W USB-C Power Adapter")
        XCTAssertEqual(reading.detail, "full in about 1 h 30 min")
        let panel = StatusPanelModel(reading: reading)
        XCTAssertEqual(panel.charger, "60.0 W")
        XCTAssertEqual(panel.battery, "+20.0 W")
        XCTAssertEqual(panel.chargerSubtitle, reading.adapterSubtitle)
        try reading.validate()
    }

    func testOnBatteryShowsTimeToEmptyAndHidesLingeringAdapter() throws {
        let reading = try parseSnapshot([battery([
            kIOPSIsChargingKey: false,
            kIOPSIsChargedKey: false,
            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
            kIOPSTimeToEmptyKey: 250,
            kIOPSTimeToFullChargeKey: 12
        ])], source: kIOPSBatteryPowerValue, properties: [
            "PowerTelemetryData": [
                "BatteryPower": 18_400,
                "SystemPowerIn": 0,
                "SystemLoad": 18_400
            ],
            "AdapterDetails": ["Watts": 96, "Description": "pd charger"]
        ])

        XCTAssertEqual(reading.batteryState, .discharging)
        XCTAssertEqual(try XCTUnwrap(reading.watts), -18.4, accuracy: 0.001)
        XCTAssertNil(reading.chargerWatts)
        XCTAssertEqual(reading.capabilities.charger, .disconnected)
        XCTAssertEqual(reading.detail, "about 4 h 10 min left")
        XCTAssertFalse(reading.detail?.contains("12") ?? true)
        let panel = StatusPanelModel(reading: reading)
        XCTAssertEqual(panel.charger, "Unplugged")
        XCTAssertNil(panel.chargerSubtitle)
        XCTAssertEqual(panel.battery, "−18.4 W")
        XCTAssertEqual(panel.subtitle, "64% · about 4 h 10 min left")
        try reading.validate()
    }

    func testFullChargeAndUnfinishedEstimatesOmitTime() throws {
        let full = try parseSnapshot([battery([
            kIOPSIsChargingKey: false,
            kIOPSIsChargedKey: true,
            kIOPSCurrentCapacityKey: 100,
            kIOPSTimeToFullChargeKey: 0,
            kIOPSTimeToEmptyKey: -1
        ])], properties: [
            "PowerTelemetryData": [
                "BatteryPower": 0,
                "SystemPowerIn": 19_800,
                "SystemLoad": 19_800
            ],
            "AdapterDetails": ["Watts": 96.0, "Description": "usb-c"]
        ])
        XCTAssertEqual(full.batteryState, .full)
        XCTAssertEqual(full.detail, "Power source: AC")
        XCTAssertEqual(full.adapterSubtitle, "96 W USB-C charger")
        let fullPanel = StatusPanelModel(reading: full)
        XCTAssertEqual(fullPanel.subtitle, "100% · running straight off the charger")
        XCTAssertEqual(fullPanel.charger, "19.8 W")
        XCTAssertEqual(fullPanel.chargerSubtitle, "96 W charger")
        XCTAssertFalse(fullPanel.subtitle?.contains("0 min") ?? false)

        let calculating = try parseSnapshot([battery([
            kIOPSTimeToFullChargeKey: -1,
            kIOPSTimeToEmptyKey: "Calculating"
        ])], properties: chargingTelemetry())
        XCTAssertEqual(calculating.detail, "Power source: AC")
        XCTAssertNil(calculating.detail.flatMap { $0.contains("min") ? $0 : nil })

        let unknown = try parseSnapshot([battery([
            kIOPSIsChargingKey: false,
            kIOPSIsChargedKey: false,
            kIOPSTimeToFullChargeKey: 38
        ])], properties: chargingTelemetry())
        XCTAssertEqual(unknown.batteryState, .unknown)
        XCTAssertEqual(unknown.detail, "Power source: AC")
        try full.validate()
    }

    func testMissingAndOddAdapterKeysNeverBecomeZeroOrATime() throws {
        let missing = try parseSnapshot([battery()], properties: [
            "PowerTelemetryData": [
                "BatteryPower": 42_100,
                "SystemPowerIn": 65_000,
                "SystemLoad": 22_900
            ]
        ])
        XCTAssertNil(missing.adapterRatedWatts)
        XCTAssertNil(missing.adapterName)
        XCTAssertNil(missing.adapterSubtitle)
        XCTAssertNil(StatusPanelModel(reading: missing).chargerSubtitle)
        XCTAssertEqual(missing.detail, "Power source: AC")
        XCTAssertEqual(try XCTUnwrap(missing.chargerWatts), 65, accuracy: 0.001)

        let longName = String(repeating: "USB-C ", count: 20)
        let long = try parseSnapshot([battery()], properties: [
            "PowerTelemetryData": [
                "BatteryPower": 42_100,
                "SystemPowerIn": 65_000,
                "SystemLoad": 22_900
            ],
            "AdapterDetails": ["Watts": 96, "Description": longName + "\u{0001}"]
        ])
        XCTAssertEqual(long.adapterRatedWatts, 96)
        XCTAssertNil(long.adapterName)
        XCTAssertEqual(long.adapterSubtitle, "96 W charger")
        XCTAssertEqual(try XCTUnwrap(long.chargerWatts), 65, accuracy: 0.001)
        try long.validate()

        let measured: [String: Any] = [
            "BatteryPower": 42_100,
            "SystemPowerIn": 65_000,
            "SystemLoad": 22_900
        ]
        let oddWatts: [Any] = ["96", true, false, -1, 0, 501, 96.5, Double.nan, Double.infinity]
        for watts in oddWatts {
            let reading = try parseSnapshot([battery()], properties: [
                "PowerTelemetryData": measured,
                "AdapterDetails": [
                    "Watts": watts,
                    "Current": 4_800,
                    "AdapterVoltage": 20_000,
                    "Description": watts,
                    "AdapterWattage": 96
                ],
                "LegacyBatteryInfo": ["Watts": 96],
                "DesignCapacity": 5_000
            ])
            XCTAssertNil(reading.adapterRatedWatts, "\(watts)")
            XCTAssertNil(reading.adapterSubtitle, "\(watts)")
            XCTAssertEqual(reading.detail, "Power source: AC", "\(watts)")
            XCTAssertEqual(try XCTUnwrap(reading.chargerWatts), 65, accuracy: 0.001, "\(watts)")
            XCTAssertEqual(StatusPanelModel(reading: reading).charger, "65.0 W", "\(watts)")
            try reading.validate()
        }

        let hiddenMinutes: [Any] = [-1, -2, 0, 65_535, 2_881, "38", true, 38.5, Double.nan]
        for minutes in hiddenMinutes {
            let reading = try parseSnapshot([battery([
                kIOPSTimeToFullChargeKey: minutes,
                kIOPSTimeToEmptyKey: minutes
            ])], properties: chargingTelemetry(description: "   \n  "))
            XCTAssertEqual(reading.detail, "Power source: AC", "\(minutes)")
            XCTAssertEqual(reading.adapterSubtitle, "96 W charger", "\(minutes)")
            XCTAssertFalse(reading.detail?.contains("0 min") ?? false, "\(minutes)")
            try reading.validate()
        }

        let blank = try parseSnapshot([battery([kIOPSTimeToFullChargeKey: 38.0])], properties: chargingTelemetry(description: "charger"))
        XCTAssertEqual(blank.detail, "full in about 38 min")
        XCTAssertEqual(blank.adapterSubtitle, "96 W charger")
        let hour = try parseSnapshot([battery([kIOPSTimeToFullChargeKey: 60])])
        XCTAssertEqual(hour.detail, "full in about 1 h")
        let mixed = try parseSnapshot([battery([kIOPSTimeToFullChargeKey: 70])])
        XCTAssertEqual(mixed.detail, "full in about 1 h 10 min")
        let minute = try parseSnapshot([battery([
            kIOPSIsChargingKey: false,
            kIOPSIsChargedKey: false,
            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue,
            kIOPSTimeToEmptyKey: 1
        ])], source: kIOPSBatteryPowerValue)
        XCTAssertEqual(minute.detail, "about 1 min left")
        XCTAssertNil(PowerReading.sampleCharging.adapterSubtitle)
        XCTAssertNil(StatusPanelModel(reading: .sampleCharging).chargerSubtitle)
    }

    func testDesktopAndUPSOmitTimeToFull() throws {
        var absent = battery([kIOPSIsPresentKey: false, kIOPSTimeToFullChargeKey: 40])
        absent["Watts"] = 900
        let desktop = try parseSnapshot([
            absent
        ], properties: [
            "PowerTelemetryData": ["SystemLoad": 38_200]
        ], external: ["Watts": 96, "Description": "pd charger", "Source": "External"])
        XCTAssertEqual(desktop.batteryState, .noBattery)
        XCTAssertNil(desktop.watts)
        XCTAssertNil(desktop.batteryPercentage)
        XCTAssertEqual(try XCTUnwrap(desktop.systemWatts), 38.2, accuracy: 0.001)
        XCTAssertEqual(desktop.adapterSubtitle, "96 W USB-C charger")
        XCTAssertEqual(desktop.detail, "96 W USB-C charger")
        XCTAssertFalse(desktop.detail?.contains("min") ?? true)
        let panel = StatusPanelModel(reading: desktop)
        XCTAssertTrue(panel.isDesktop)
        XCTAssertEqual(panel.headlineValue, "38.2 W")
        XCTAssertEqual(panel.subtitle, "96 W USB-C charger")
        XCTAssertFalse(panel.accessibilityRows.contains { $0.label == "Charger input" })
        try desktop.validate()

        let bareDesktop = try parseSnapshot([], properties: [
            "PowerTelemetryData": ["SystemLoad": 12_500]
        ])
        XCTAssertEqual(bareDesktop.batteryState, .noBattery)
        XCTAssertNil(bareDesktop.adapterSubtitle)
        XCTAssertEqual(bareDesktop.detail, "Power source: AC")

        var upsDescription: [String: Any] = [
            kIOPSTypeKey: kIOPSUPSType,
            kIOPSIsPresentKey: true,
            kIOPSTimeToFullChargeKey: 38,
            kIOPSTimeToEmptyKey: 120
        ]
        upsDescription["Watts"] = 4_000
        upsDescription["Description"] = "pd charger"
        let ups = try parseSnapshot([upsDescription], source: kIOPMUPSPowerKey, properties: [
            "AdapterDetails": ["Watts": "nope", "Current": 9_000],
            "LegacyBatteryInfo": ["Watts": 96]
        ], external: ["Watts": 0, "Source": "Internal"])
        XCTAssertEqual(ups.batteryState, .noBattery)
        XCTAssertNil(ups.watts)
        XCTAssertNil(ups.adapterSubtitle)
        XCTAssertEqual(ups.detail, "Power source: UPS")
        XCTAssertFalse(ups.detail?.contains("min") ?? false)

        let upsAdapter = try parseSnapshot([[
            kIOPSTypeKey: kIOPSUPSType,
            kIOPSIsPresentKey: true,
            kIOPSTimeToEmptyKey: 90
        ]], source: kIOPMUPSPowerKey, external: [
            "Watts": 150,
            "Description": "magsafe 3"
        ])
        XCTAssertEqual(upsAdapter.batteryState, .noBattery)
        XCTAssertNil(upsAdapter.watts)
        XCTAssertEqual(upsAdapter.adapterSubtitle, "150 W MagSafe charger")
        XCTAssertEqual(upsAdapter.detail, "150 W MagSafe charger")
        XCTAssertFalse(upsAdapter.detail?.contains("min") ?? true)
        try upsAdapter.validate()
    }

    func testAdapterSourcesPreferTheFirstRealWattsAndName() throws {
        let reading = try parseSnapshot([battery()], properties: [
            "PowerTelemetryData": [
                "BatteryPower": 42_100,
                "SystemPowerIn": 65_000,
                "SystemLoad": 22_900
            ],
            "AdapterDetails": ["Watts": 0, "Description": "", "Current": 4_800],
            "AppleRawAdapterDetails": ["Name": "magsafe 3", "Manufacturer": "Apple Inc."]
        ], external: [
            "Watts": 140,
            "Description": "pd charger",
            "AdapterID": 0,
            "FamilyCode": 1
        ])
        XCTAssertEqual(reading.adapterRatedWatts, 140)
        XCTAssertEqual(reading.adapterName, "MagSafe charger")
        XCTAssertEqual(reading.adapterSubtitle, "140 W MagSafe charger")
        XCTAssertEqual(try XCTUnwrap(reading.chargerWatts), 65, accuracy: 0.001)

        let externalOnly = try parseSnapshot([battery()], properties: [
            "PowerTelemetryData": [
                "BatteryPower": 42_100,
                "SystemPowerIn": 65_000,
                "SystemLoad": 22_900
            ]
        ], external: ["Watts": 67])
        XCTAssertEqual(externalOnly.adapterSubtitle, "67 W charger")
        XCTAssertEqual(externalOnly.detail, "Power source: AC")
        XCTAssertEqual(StatusPanelModel(reading: externalOnly).charger, "65.0 W")

        let trailing = try parseSnapshot([battery()], properties: [
            "AdapterDetails": ["Watts": 30, "Name": "USB-C Port 2"]
        ])
        XCTAssertEqual(trailing.adapterSubtitle, "30 W USB-C Port 2")
        let suffixed = try parseSnapshot([battery()], properties: [
            "AdapterDetails": ["Watts": 96, "Name": "Compact 96W"]
        ])
        XCTAssertEqual(suffixed.adapterSubtitle, "Compact 96 W")
        try trailing.validate()
        try suffixed.validate()

        let conflicting = try parseSnapshot([battery()], properties: [
            "PowerTelemetryData": [
                "BatteryPower": 42_100,
                "SystemPowerIn": 65_000,
                "SystemLoad": 22_900
            ],
            "AdapterDetails": ["Watts": 67, "Name": "96W USB-C Power Adapter"]
        ])
        XCTAssertEqual(conflicting.adapterSubtitle, "67 W charger")
        let conflicted = StatusPanelModel(reading: conflicting)
        XCTAssertEqual(conflicted.charger, "65.0 W")
        XCTAssertEqual(conflicted.chargerSubtitle, "67 W charger")
        XCTAssertEqual(conflicted.battery, "+42.1 W")
        try reading.validate()
    }

    func testAppleUSBCKitUsesTheMacPortAndKeepsLiveWattsSeparate() throws {
        // Shape of the observed Apple USB-C brick plus USB-C to MagSafe cable.
        // The values identifying individual hardware are synthetic.
        let adapter: [String: Any] = [
            "Manufacturer": "Apple Inc.", "SerialString": "Fixture-Ab12",
            "SerialNumber": 12345, "Watts": 96, "Description": "pd charger",
            "Name": "96W USB-C Power Adapter", "FamilyCode": -536_854_518
        ]
        let magSafe = try chargerReading(adapter, ports: [Self.magSafePowerIn])
        XCTAssertEqual(magSafe.chargerConnector, .magSafe)
        XCTAssertEqual(magSafe.adapterSerial, "Fixture-Ab12")
        XCTAssertEqual(magSafe.adapterName, "USB-C charger")
        XCTAssertEqual(magSafe.adapterRatedWatts, 96)
        XCTAssertEqual(magSafe.chargerWatts, 65)
        let presented = magSafe.presenting(nil)
        XCTAssertEqual(presented.adapterSerial, "Fixture-Ab12")
        XCTAssertEqual(presented.chargerConnector, .magSafe)

        let usbC = try chargerReading(adapter, ports: [Self.usbCPowerIn], measuredInput: nil)
        XCTAssertEqual(usbC.chargerConnector, .usbC)
        XCTAssertEqual(usbC.adapterSerial, "Fixture-Ab12")
        XCTAssertEqual(usbC.adapterRatedWatts, 96)
        XCTAssertNil(usbC.chargerWatts)
        let unrated = try chargerReading(["Manufacturer": "Apple", "SerialNumber": 12345],
                                         ports: [Self.usbCPowerIn])
        XCTAssertEqual(unrated.adapterSerial, "12345")
        XCTAssertEqual(unrated.chargerConnector, .usbC)
        XCTAssertEqual(unrated.chargerWatts, 65)
        XCTAssertNil(unrated.adapterRatedWatts)
    }

    func testAComponentOnlySampleCannotRefreshCachedChargerIdentity() {
        let reading = PowerReading(
            mode: .noReading,
            watts: nil,
            observation: .init(timestamp: .distantPast, freshness: .stale, source: .system),
            charger: .init(adapterSerial: "Fixture-Stale", chargerConnector: .magSafe)
        )
        let pair = ComponentEstimatePair(acquisitionID: UUID(), startedAt: time, duration: 1,
                                         cpuWatts: 9.8, gpuWatts: 4.1, provenance: "fixture")
        let presented = reading.presenting(pair)
        XCTAssertEqual(presented.mode, .perComponent)
        XCTAssertNil(presented.adapterSerial)
        XCTAssertNil(presented.chargerConnector)
    }

    func testOnlyCoherentCurrentAppleDetailsCanProvideTheSerial() throws {
        let adapter: [String: Any] = ["Manufacturer": "Apple Inc.", "SerialString": "Fixture-Apple"]
        XCTAssertEqual(try chargerReading(adapter).adapterSerial, "Fixture-Apple")
        XCTAssertEqual(try chargerReading(nil, external: adapter).adapterSerial, "Fixture-Apple")
        XCTAssertEqual(try chargerReading(adapter, external: ["Watts": 96]).adapterSerial, "Fixture-Apple")
        XCTAssertNil(try chargerReading(adapter, external: ["Manufacturer": "Other", "Watts": 96]).adapterSerial)
        XCTAssertNil(try chargerReading(adapter, external: ["Manufacturer": "Apple", "SerialNumber": 0]).adapterSerial)
        XCTAssertNil(try chargerReading(["Manufacturer": "Other", "SerialString": "Fixture-Other"],
                                        external: adapter).adapterSerial)
        XCTAssertNil(try chargerReading(["Manufacturer": "Apple", "SerialString": "Fixture-Replacement"],
                                        external: adapter).adapterSerial)
        XCTAssertNil(try chargerReading(["Manufacturer": "Apple"],
                                        external: ["SerialString": "Fixture-Other"]).adapterSerial)
        XCTAssertNil(try chargerReading(["Manufacturer": "Apple", "CableSerialNumber": "Fixture-Cable"],
                                        raw: [adapter, adapter] as [[String: Any]]).adapterSerial)
        XCTAssertNil(try chargerReading(["Manufacturer": 1, "SerialString": "Fixture-Unknown"]).adapterSerial)
        for invalid: Any in ["", "  ", "unknown", "0000", "Fixture\nSerial", String(repeating: "A", count: 100), true, 123] {
            XCTAssertNil(try chargerReading(["Manufacturer": "Apple", "SerialString": invalid]).adapterSerial)
        }
        for invalid: Any in [0, -1, 1.5, true, "12345"] {
            XCTAssertNil(try chargerReading(["Manufacturer": "Apple", "SerialNumber": invalid]).adapterSerial)
        }
    }

    func testChargerSerialWaitsForAdapterMetadataToAgreeDuringASwap() throws {
        let old: [String: Any] = ["Manufacturer": "Apple", "SerialString": "Fixture-Old", "Watts": 140]
        let new: [String: Any] = ["Manufacturer": "Apple", "SerialString": "Fixture-New", "Watts": 96]
        let oldSerial = try chargerReading(old, external: ["Watts": 96], ports: [Self.usbCPowerIn])
        let newSerial = try chargerReading(["Watts": 140], external: new, ports: [Self.usbCPowerIn])
        for pending in [oldSerial, newSerial] {
            XCTAssertNil(pending.adapterSerial)
            XCTAssertEqual(pending.adapterRatedWatts, 140)
            XCTAssertEqual(pending.chargerConnector, .usbC)
            XCTAssertEqual(pending.chargerWatts, 65)
        }
        XCTAssertEqual(try chargerReading(new, external: ["Watts": 96]).adapterSerial, "Fixture-New")
        XCTAssertNil(try chargerReading(new.merging(["Name": "First adapter"]) { _, value in value },
                                        external: ["Name": "Replacement adapter"]).adapterSerial)
        XCTAssertNil(try chargerReading(new.merging(["AdapterID": 123]) { _, value in value },
                                        external: ["AdapterID": 456]).adapterSerial)
    }

    func testVerifiedSerialIgnoresAnUnrepresentableSecondaryRating() throws {
        let primary: [String: Any] = ["Manufacturer": "Apple", "SerialString": "Fixture-Apple", "Watts": 96]
        let reading = try chargerReading(["Watts": NSNumber(value: Int64.max)], external: primary,
                                         ports: [Self.usbCPowerIn])
        XCTAssertEqual(reading.adapterRatedWatts, 96)
        XCTAssertEqual(reading.adapterSerial, "Fixture-Apple")
        XCTAssertEqual(reading.adapterSerialRatedWatts, 96)
        XCTAssertEqual(reading.chargerWatts, 65)
    }

    func testVerifiedSerialKeepsAnUnrelatedAdapterRatingGeneric() throws {
        let reading = try chargerReading(nil, external: ["Manufacturer": "Apple", "SerialString": "Fixture-Unrated"],
                                         raw: ["Watts": 140], ports: [Self.magSafePowerIn])
        XCTAssertEqual(reading.adapterSerial, "Fixture-Unrated")
        XCTAssertNil(reading.adapterSerialRatedWatts)
        XCTAssertEqual(reading.adapterRatedWatts, 140)
        XCTAssertEqual(StatusPanelModel(reading: reading).chargerSubtitle, "140 W charger · MagSafe")
    }

    func testConflictingBatterySourceSuppressesChargerIdentityWithoutChangingWatts() throws {
        let batterySource = battery([kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue])
        let details: [String: Any] = ["Manufacturer": "Apple", "SerialString": "Fixture-On-Battery", "Watts": 96]
        let withWatts = try parseSnapshot([batterySource], properties: [
            "AdapterDetails": details, "PowerTelemetryData": ["SystemLoad": 22_900, "SystemPowerIn": 65_000]
        ], ports: [Self.magSafePowerIn])
        XCTAssertEqual(withWatts.batteryState, .unknown)
        XCTAssertEqual(withWatts.chargerWatts, 65)
        XCTAssertEqual(withWatts.systemWatts, 22.9)
        let withoutWatts = try parseSnapshot([batterySource], properties: ["AdapterDetails": details],
                                             ports: [Self.magSafePowerIn])
        for reading in [withWatts, withoutWatts] {
            XCTAssertNil(reading.adapterSerial)
            XCTAssertNil(reading.adapterSerialRatedWatts)
            XCTAssertNil(reading.chargerConnector)
        }
    }

    func testCurrentVerifiedIdentityRemainsVisibleWithoutAnyWattSamples() throws {
        let reading = try parseSnapshot([battery([kIOPSIsChargingKey: false])], properties: [
            "AdapterDetails": ["Manufacturer": "Apple", "SerialString": "Fixture-Without-Watts", "Watts": 96]
        ])
        XCTAssertEqual(reading.mode, .noReading)
        let panel = StatusPanelModel(reading: reading)
        XCTAssertTrue(panel.hasNoReading)
        XCTAssertTrue(panel.showsPowerRows)
        XCTAssertEqual(panel.accessibilityRows.map(\.label), ["Charger input"])
        XCTAssertEqual(panel.chargerAccessibilityRow.spokenValue, "Unavailable, 96 W charger, Serial Fixture-Without-Watts")
        XCTAssertFalse(StatusPanelModel(reading: .unavailable).showsPowerRows)
    }

    @MainActor func testChargerIdentityDisappearsOnReplacementDisconnectAndExpiry() throws {
        let adapter: [String: Any] = ["Manufacturer": "Apple", "SerialString": "Fixture-First"]
        let connected = try chargerReading(adapter, ports: [Self.magSafePowerIn])
        let clock = FakeWattClock(now: connected.timestamp)
        let store = PowerReadingStore(currentReading: connected, clock: clock)
        XCTAssertEqual(store.statusReading.adapterSerial, "Fixture-First")
        XCTAssertEqual(store.statusReading.chargerConnector, .magSafe)
        clock.advance(by: PowerReadingStore.statusMaximumAge + 1)
        XCTAssertNil(store.statusReading.adapterSerial)
        XCTAssertNil(store.statusReading.chargerConnector)

        let replacement = try chargerReading(["Watts": 65], ports: [Self.usbCPowerIn], timestamp: clock.now)
        XCTAssertTrue(store.accept(replacement, generation: store.generation))
        // The new reading has its own identity even when it has no serial.
        XCTAssertNil(store.statusReading.adapterSerial)
        XCTAssertEqual(store.statusReading.chargerConnector, .usbC)

        clock.advance(by: 1)
        let unplugged = try chargerReading(adapter, ports: [Self.magSafePowerIn], source: kIOPSBatteryPowerValue,
                                           timestamp: clock.now)
        XCTAssertTrue(store.accept(unplugged, generation: store.generation))
        XCTAssertNil(store.statusReading.adapterSerial)
        XCTAssertNil(store.statusReading.chargerConnector)
    }

    func testChargerConnectorNeedsOneCurrentTypedMacInput() throws {
        let adapter: [String: Any] = ["Description": "magsafe 3", "FamilyCode": -536_854_518, "Watts": 140]
        XCTAssertNil(try chargerReading(adapter).chargerConnector)
        let ambiguous = try chargerReading(adapter, ports: [Self.magSafePowerIn, Self.usbCPowerIn])
        XCTAssertNil(ambiguous.chargerConnector)
        XCTAssertEqual(StatusPanelModel(reading: ambiguous).chargerAccessibilityRow.spokenValue, "65.0 W, 140 W charger")
        XCTAssertNil(try chargerReading(adapter, ports: [
            Self.magSafePowerIn, SystemChargerInput(portType: "USB-C", connectionActive: true, hasPowerOption: false)
        ]).chargerConnector)
        XCTAssertNil(try chargerReading(adapter, ports: [
            SystemChargerInput(portType: "Thunderbolt", connectionActive: true, hasPowerOption: true)
        ]).chargerConnector)
        XCTAssertNil(try chargerReading(adapter, ports: [
            SystemChargerInput(portType: "MagSafe 3", connectionActive: false, hasPowerOption: true)
        ]).chargerConnector)
        XCTAssertNil(try chargerReading(adapter, ports: [
            SystemChargerInput(portType: "MagSafe 3", connectionActive: true, hasPowerOption: false)
        ]).chargerConnector)
    }

    func testLiveDrawAndSmoothingPreserveTheCurrentPhysicalChargerIdentity() throws {
        let oldAdapter: [String: Any] = ["Manufacturer": "Apple", "SerialString": "Fixture-Old", "Watts": 140]
        let currentAdapter: [String: Any] = ["Manufacturer": "Apple", "SerialString": "Fixture-New", "Watts": 96]
        let previous = try chargerReading(oldAdapter, ports: [Self.magSafePowerIn])
        let current = try chargerReading(currentAdapter, ports: [Self.usbCPowerIn],
                                         timestamp: time.addingTimeInterval(1))
        let usingHelper = SystemDrawResolver.applyingHelperPackage(34, to: current)
        XCTAssertEqual(usingHelper.systemDrawOrigin, .helper)
        XCTAssertEqual(usingHelper.systemWatts, 34)
        XCTAssertEqual(usingHelper.chargerConnector, .usbC)
        XCTAssertEqual(usingHelper.adapterSerial, "Fixture-New")
        XCTAssertEqual(usingHelper.adapterSerialRatedWatts, 96)

        var smoother = ReadingSmoother()
        _ = smoother.apply(previous, enabled: true)
        let smoothed = smoother.apply(usingHelper, enabled: true)
        XCTAssertEqual(try XCTUnwrap(smoothed.systemWatts), (22.9 + 34) / 2, accuracy: 0.001)
        XCTAssertEqual(smoothed.systemDrawOrigin, .helper)
        XCTAssertEqual(smoothed.chargerConnector, .usbC)
        XCTAssertEqual(smoothed.adapterSerial, "Fixture-New")
        XCTAssertEqual(smoothed.adapterSerialRatedWatts, 96)
    }

    func testChargerConnectorCoalescesSourceEntriesForOnePhysicalPort() throws {
        let adapter: [String: Any] = ["Description": "magsafe 3", "Watts": 140]
        let winning = SystemChargerInput(portType: "MagSafe 3", connectionActive: true,
                                         hasPowerOption: true, physicalPortID: 1)
        var sibling = SystemChargerInput(portType: "MagSafe 3", connectionActive: true,
                                        hasPowerOption: false, physicalPortID: 1)
        XCTAssertEqual(try chargerReading(adapter, ports: [winning, sibling]).chargerConnector, .magSafe)
        sibling.physicalPortID = 2
        XCTAssertNil(try chargerReading(adapter, ports: [winning, sibling]).chargerConnector)
    }

    private static let magSafePowerIn = SystemChargerInput(
        portType: "MagSafe 3", connectionActive: true, hasPowerOption: true)
    private static let usbCPowerIn = SystemChargerInput(
        portType: "USB-C", connectionActive: true, hasPowerOption: true)

    private func chargerReading(_ adapter: [String: Any]?, external: [String: Any]? = nil,
                                raw: Any? = nil, ports: [SystemChargerInput] = [],
                                measuredInput: Int? = 65_000, source: String = kIOPSACPowerValue,
                                timestamp: Date? = nil) throws -> PowerReading {
        var telemetry = ["BatteryPower": 42_100, "SystemLoad": 22_900]
        telemetry["SystemPowerIn"] = measuredInput
        var properties: [String: Any] = ["PowerTelemetryData": telemetry]
        properties["AdapterDetails"] = adapter
        properties["AppleRawAdapterDetails"] = raw
        return try SystemPowerSourceParser.parse(.init(
            descriptions: [battery()], providingSource: source, timestamp: timestamp ?? time,
            batteryProperties: properties, externalAdapter: external, chargerInputs: ports))
    }

    func testReleaseChargerCopyIsNotAFixtureString() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let menu = try String(contentsOf: root.appendingPathComponent("Features/MenuBar/Views/MenuBarRootView.swift"), encoding: .utf8)
        let release = menu.components(separatedBy: "#else").dropFirst().joined(separator: "#else")
        XCTAssertFalse(release.contains("USB-C charger"))
        XCTAssertTrue(release.contains("nil"))
        let service = try String(contentsOf: root.appendingPathComponent("Services/SystemPowerSourceTelemetryService.swift"), encoding: .utf8)
        XCTAssertTrue(service.contains("IOPSCopyExternalPowerAdapterDetails"))
        XCTAssertTrue(service.contains("AdapterDetails"))
        XCTAssertTrue(service.contains("kIOPSTimeToFullChargeKey"))
        XCTAssertTrue(service.contains("kIOPSTimeToEmptyKey"))
        XCTAssertTrue(service.contains("kIOPSPowerAdapterWattsKey"))
        for forbidden in ["Timer(", "Timer.", "Task.sleep", "scheduledTimer", "asyncAfter"] {
            XCTAssertFalse(service.contains(forbidden), forbidden)
        }
    }

    func testOnBatteryGaugeReplacesStaleSystemLoadWithoutChangingBatteryWatts() throws {
        let reading = try onBattery(properties: [
            "PowerTelemetryData": [
                "BatteryPower": 12_000,
                "SystemPowerIn": 0,
                "SystemLoad": 18_400
            ],
            "Voltage": 12_000,
            "InstantAmperage": -2_000,
            "Amperage": -1_500
        ])
        XCTAssertEqual(reading.batteryState, .discharging)
        XCTAssertEqual(try XCTUnwrap(reading.watts), -12, accuracy: 0.001)
        XCTAssertNil(reading.chargerWatts)
        XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 24, accuracy: 0.001)
        XCTAssertEqual(reading.capabilities.systemDraw, .available)
        XCTAssertEqual(try XCTUnwrap(reading.value(for: .draw)), 24, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.value(for: .delta)), -12, accuracy: 0.001)
        try reading.validate()
    }

    func testZeroInstantCurrentUsesAverageAmperage() throws {
        let reading = try onBattery(properties: [
            "PowerTelemetryData": ["BatteryPower": 18_400, "SystemLoad": 18_400],
            "Voltage": 11_000,
            "InstantAmperage": 0,
            "Amperage": -1_500
        ])
        XCTAssertEqual(try XCTUnwrap(reading.watts), -18.4, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 16.5, accuracy: 0.001)
    }

    func testPositiveGaugeCurrentStillUsesMagnitude() throws {
        let reading = try onBattery(properties: [
            "PowerTelemetryData": ["SystemLoad": 5_000],
            "Voltage": 12_000,
            "InstantAmperage": 1_800
        ])
        XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 21.6, accuracy: 0.001)
    }

    func testStuckZeroGaugeKeepsSystemLoad() throws {
        let stuck = try onBattery(properties: [
            "PowerTelemetryData": ["BatteryPower": 18_400, "SystemLoad": 18_400],
            "Voltage": 12_000,
            "InstantAmperage": 0,
            "Amperage": 0
        ])
        XCTAssertEqual(try XCTUnwrap(stuck.systemWatts), 18.4, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(stuck.watts), -18.4, accuracy: 0.001)

        let atThreshold = try onBattery(properties: [
            "PowerTelemetryData": ["SystemLoad": 500],
            "Voltage": 12_000,
            "InstantAmperage": 0,
            "Amperage": 0
        ])
        XCTAssertEqual(try XCTUnwrap(atThreshold.systemWatts), 0.5, accuracy: 0.001)

        let quiet = try onBattery(properties: [
            "PowerTelemetryData": ["SystemLoad": 0],
            "Voltage": 12_000,
            "InstantAmperage": 0,
            "Amperage": 0
        ])
        XCTAssertEqual(try XCTUnwrap(quiet.systemWatts), 0, accuracy: 0.001)
    }

    func testImplausibleGaugeFallsBackToSystemLoad() throws {
        let volts = try onBattery(properties: [
            "PowerTelemetryData": ["SystemLoad": 18_400],
            "Voltage": 12,
            "InstantAmperage": -2_000
        ])
        XCTAssertEqual(try XCTUnwrap(volts.systemWatts), 18.4, accuracy: 0.001)

        let microamps = try onBattery(properties: [
            "PowerTelemetryData": ["SystemLoad": 18_400],
            "Voltage": 12_000,
            "InstantAmperage": -40_000
        ])
        XCTAssertEqual(try XCTUnwrap(microamps.systemWatts), 18.4, accuracy: 0.001)

        let missingVoltage = try onBattery(properties: [
            "PowerTelemetryData": ["SystemLoad": 18_400],
            "Amperage": -2_000
        ])
        XCTAssertEqual(try XCTUnwrap(missingVoltage.systemWatts), 18.4, accuracy: 0.001)

        let namedVoltage = try onBattery(properties: [
            "PowerTelemetryData": ["SystemLoad": 18_400],
            "Voltage": "12000",
            "Amperage": -2_000
        ])
        XCTAssertEqual(try XCTUnwrap(namedVoltage.systemWatts), 18.4, accuracy: 0.001)

        let booleanInstant = try onBattery(properties: [
            "PowerTelemetryData": ["SystemLoad": 18_400],
            "Voltage": 12_000,
            "InstantAmperage": true,
            "Amperage": -2_000
        ])
        XCTAssertEqual(try XCTUnwrap(booleanInstant.systemWatts), 24, accuracy: 0.001)

        let notANumber = try onBattery(properties: [
            "PowerTelemetryData": ["SystemLoad": 9_000],
            "Voltage": Double.nan,
            "InstantAmperage": -1_000
        ])
        XCTAssertEqual(try XCTUnwrap(notANumber.systemWatts), 9, accuracy: 0.001)
    }

    func testGaugeWithoutSystemLoadStillPublishesOnBatteryDraw() throws {
        let reading = try onBattery(properties: [
            "PowerTelemetryData": ["BatteryPower": 10_000],
            "Voltage": 12_000,
            "InstantAmperage": -900
        ])
        XCTAssertEqual(try XCTUnwrap(reading.watts), -10, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 10.8, accuracy: 0.001)
        XCTAssertEqual(reading.capabilities.systemDraw, .available)
        XCTAssertEqual(reading.mode, .onBattery)
    }

    func testAlternatingCurrentIgnoresPackCurrent() throws {
        let reading = try parseSnapshot([battery()], properties: [
            "PowerTelemetryData": [
                "BatteryPower": 42_100,
                "SystemPowerIn": 65_000,
                "SystemLoad": 22_900
            ],
            "Voltage": 12_000,
            "InstantAmperage": 3_500,
            "Amperage": 3_200
        ])
        XCTAssertEqual(reading.batteryState, .charging)
        XCTAssertEqual(try XCTUnwrap(reading.watts), 42.1, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.chargerWatts), 65, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 22.9, accuracy: 0.001)
    }

    func testDischargingOnACKeepsSystemLoad() throws {
        let reading = try parseSnapshot([battery([
            kIOPSIsChargingKey: false,
            kIOPSIsChargedKey: false,
            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue
        ])], source: kIOPSACPowerValue, properties: [
            "PowerTelemetryData": [
                "BatteryPower": 12_000,
                "SystemPowerIn": 20_000,
                "SystemLoad": 40_000
            ],
            "Voltage": 12_000,
            "InstantAmperage": -2_000
        ])
        XCTAssertEqual(reading.batteryState, .discharging)
        XCTAssertEqual(try XCTUnwrap(reading.watts), -12, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.systemWatts), 40, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(reading.chargerWatts), 20, accuracy: 0.001)
    }

    func testPackPowerFormulaRejectsOutOfRangeGaugeValues() throws {
        XCTAssertEqual(try XCTUnwrap(SystemDrawResolver.packWatts([
            "Voltage": 12_000, "InstantAmperage": -2_000
        ])), 24, accuracy: 0.001)
        XCTAssertNil(SystemDrawResolver.packWatts(["Voltage": 12_000]))
        XCTAssertNil(SystemDrawResolver.packWatts([
            "Voltage": 2_999, "InstantAmperage": -2_000
        ]))
        XCTAssertNil(SystemDrawResolver.packWatts([
            "Voltage": 20_001, "InstantAmperage": -1
        ]))
        XCTAssertNil(SystemDrawResolver.packWatts([
            "Voltage": 12_000, "InstantAmperage": -30_001
        ]))
        XCTAssertEqual(try XCTUnwrap(SystemDrawResolver.systemWatts(
            systemLoad: 18.4,
            batteryProperties: ["Voltage": 12_000, "InstantAmperage": -2_000],
            onBattery: false)), 18.4, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(SystemDrawResolver.systemWatts(
            systemLoad: nil,
            batteryProperties: ["Voltage": 12_000, "InstantAmperage": -2_000],
            onBattery: true)), 24, accuracy: 0.001)
    }

    @MainActor func testPhysicalHostPublicAPISmoke() async throws {
        guard ProcessInfo.processInfo.environment["WATT_P01_HOST_PROBE"] == "1" else {
            throw XCTSkip("Opt-in physical-host metadata probe; not fixture evidence")
        }
        let service = SystemPowerSourceTelemetryService()
        guard case .success(let reading) = await service.sample() else { return XCTFail("Host snapshot unavailable") }
        try reading.validate()
        XCTAssertEqual(reading.source, .system)
        if reading.batteryState != .noBattery {
            XCTAssertEqual(reading.capabilities.battery, .available)
            XCTAssertNotNil(reading.watts)
        }
        XCTAssertEqual(reading.capabilities.systemDraw, .available)
        XCTAssertNotNil(reading.systemWatts)
        if reading.capabilities.charger == .available {
            XCTAssertNotNil(reading.chargerWatts)
        }
        print("P01 HOST: connector=\(String(describing: reading.chargerConnector)) drawSource=\(String(describing: reading.systemDrawOrigin)) battery=\(reading.batteryState.rawValue) percentage=\(String(describing: reading.batteryPercentage)) batteryWatts=\(String(describing: reading.watts)) chargerWatts=\(String(describing: reading.chargerWatts)) systemWatts=\(String(describing: reading.systemWatts)) adapter=\(reading.adapterSubtitle ?? "none") detail=\(reading.detail ?? "none") observedAt=\(reading.timestamp)")
    }

    func testSensorWattsMoveEverySampleWhileSystemLoadAndPackCurrentStayPut() throws {
        let properties: [String: Any] = [
            "PowerTelemetryData": ["BatteryPower": 18_400, "SystemPowerIn": 0, "SystemLoad": 18_400],
            "Voltage": 12_000,
            "InstantAmperage": -2_000,
            "Amperage": -1_500
        ]
        let samples = [10.0, 18.5, 11.25]
        var published: [Double] = []
        for watts in samples {
            let onAC = try parseSnapshot([battery()], properties: properties, draw: .init(systemTotal: watts))
            let onBattery = try onBattery(properties: properties, systemTotal: watts)
            XCTAssertEqual(onAC.systemDrawOrigin, .smc)
            XCTAssertEqual(onBattery.systemDrawOrigin, .smc)
            XCTAssertEqual(try XCTUnwrap(onAC.systemWatts), watts, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(onBattery.systemWatts), watts, accuracy: 0.001)
            XCTAssertEqual(try XCTUnwrap(onBattery.watts), -18.4, accuracy: 0.001)
            published.append(try XCTUnwrap(onBattery.systemWatts))
        }
        XCTAssertEqual(Set(published).count, samples.count)
        XCTAssertNotEqual(published, [18.4, 18.4, 18.4])
    }

    @MainActor
    func testSlowSourcesDoNotFreezeTheDisplayWhenTheSensorChanges() async throws {
        let clock = FakeWattClock(now: time)
        let telemetry = FakeTelemetryService()
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, telemetry: telemetry)
        store.setSmoothReadings { false }
        let stuck: [String: Any] = [
            "PowerTelemetryData": ["BatteryPower": 12_000, "SystemLoad": 18_400],
            "Voltage": 12_000, "InstantAmperage": -1_000
        ]
        for (offset, watts) in [10.0, 22.0, 11.0].enumerated() {
            if offset > 0 { clock.advance(by: 2) }
            telemetry.outcome = .success(try onBattery(properties: stuck, systemTotal: watts, at: clock.now))
            await store.refresh()
            XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), watts, accuracy: 0.001, "sample \(offset)")
            XCTAssertEqual(store.currentReading.systemDrawOrigin, .smc)
            XCTAssertNotEqual(store.currentReading.systemWatts, 18.4)
            XCTAssertEqual(try XCTUnwrap(store.currentReading.watts), -12, accuracy: 0.001)
        }
    }

    @MainActor
    func testSmoothSensorStillMovesEverySampleAndDropsAOneSampleSpike() async throws {
        let clock = FakeWattClock(now: time)
        let telemetry = FakeTelemetryService()
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, telemetry: telemetry)
        store.setSmoothReadings { true }
        let stuck: [String: Any] = ["PowerTelemetryData": ["SystemLoad": 18_400]]
        let raw = [10.0, 30.0, 12.0]
        var shown: [Double] = []
        for (offset, watts) in raw.enumerated() {
            if offset > 0 { clock.advance(by: 2) }
            telemetry.outcome = .success(try parseSnapshot([battery()], properties: stuck, draw: .init(systemTotal: watts), at: clock.now))
            await store.refresh()
            shown.append(try XCTUnwrap(store.currentReading.systemWatts))
        }
        XCTAssertEqual(shown[0], 10, accuracy: 0.001)
        XCTAssertEqual(shown[1], 20, accuracy: 0.001)
        XCTAssertEqual(shown[2], (10 + 30 + 12) / 3, accuracy: 0.001)
        XCTAssertNotEqual(shown[1], raw[1])
        XCTAssertEqual(Set(shown.map { $0 }).count, shown.count)
    }

    func testSystemDrawFallbackOrder() throws {
        let load = 18.4
        let gauge: [String: Any] = [
            "PowerTelemetryData": ["SystemLoad": 18_400],
            "Voltage": 12_000, "InstantAmperage": -2_000
        ]
        let sensor = SystemDrawResolver.choose(
            systemLoad: load, batteryProperties: gauge, onBattery: true,
            systemTotal: 12, dcInput: 40, helperPackage: 9, hasBattery: true)
        XCTAssertEqual(sensor.origin, .smc)
        XCTAssertEqual(try XCTUnwrap(sensor.watts), 12, accuracy: 0.001)

        for absent in [nil, 0, -1, Double.nan, 2_001] as [Double?] {
            let helper = SystemDrawResolver.choose(
                systemLoad: load, batteryProperties: gauge, onBattery: true,
                systemTotal: absent, helperPackage: 9, hasBattery: true)
            XCTAssertEqual(helper.origin, .helper, "\(String(describing: absent))")
            XCTAssertEqual(try XCTUnwrap(helper.watts), 9, accuracy: 0.001)
        }

        let gaugeOnly = SystemDrawResolver.choose(
            systemLoad: load, batteryProperties: gauge, onBattery: true, hasBattery: true)
        XCTAssertEqual(gaugeOnly.origin, .gauge)
        XCTAssertEqual(try XCTUnwrap(gaugeOnly.watts), 24, accuracy: 0.001)

        let onAC = SystemDrawResolver.choose(
            systemLoad: load, batteryProperties: gauge, onBattery: false, hasBattery: true)
        XCTAssertEqual(onAC.origin, .systemLoad)
        XCTAssertEqual(try XCTUnwrap(onAC.watts), load, accuracy: 0.001)

        let laptopDC = try parseSnapshot(
            [battery()],
            properties: [
            "PowerTelemetryData": ["SystemLoad": 10_000]
        ],
            draw: .init(systemTotal: nil, dcInput: 40)
        )
        XCTAssertEqual(laptopDC.systemDrawOrigin, .systemLoad)
        XCTAssertEqual(try XCTUnwrap(laptopDC.systemWatts), 10, accuracy: 0.001)

        var absent = battery([kIOPSIsPresentKey: false])
        absent["Watts"] = 0
        let desktopDC = try parseSnapshot(
            [absent],
            properties: [
            "PowerTelemetryData": ["SystemLoad": 10_000]
        ],
            draw: .init(dcInput: 40)
        )
        XCTAssertEqual(desktopDC.batteryState, .noBattery)
        XCTAssertEqual(desktopDC.systemDrawOrigin, .smc)
        XCTAssertEqual(try XCTUnwrap(desktopDC.systemWatts), 40, accuracy: 0.001)

        let desktopSensor = try parseSnapshot(
            [absent],
            properties: [
            "PowerTelemetryData": ["SystemLoad": 10_000]
        ],
            draw: .init(systemTotal: 15, dcInput: 40)
        )
        XCTAssertEqual(try XCTUnwrap(desktopSensor.systemWatts), 15, accuracy: 0.001)
    }

    @MainActor
    func testHelperPackageReplacesStuckSystemLoadAndGauge() async throws {
        let clock = FakeWattClock(now: time)
        let system = FakeTelemetryService()
        let components = PackageComponentTelemetry(pair: packagePair(at: clock.now, watts: 9))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock,
                                      telemetry: system, componentTelemetry: components)
        store.setSmoothReadings { false }
        await store.refreshComponents()
        let stuck: [String: Any] = [
            "PowerTelemetryData": ["BatteryPower": 18_400, "SystemLoad": 18_400],
            "Voltage": 12_000, "InstantAmperage": -2_000
        ]
        system.outcome = .success(try onBattery(properties: stuck, at: clock.now))
        await store.refresh()
        XCTAssertEqual(store.currentReading.systemDrawOrigin, .helper)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 9, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.watts), -18.4, accuracy: 0.001)

        clock.advance(by: 3)
        components.pair = packagePair(at: clock.now, watts: 14)
        await store.refreshComponents()
        system.outcome = .success(try onBattery(properties: stuck, at: clock.now))
        await store.refresh()
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 14, accuracy: 0.001)
        XCTAssertNotEqual(store.currentReading.systemWatts, 18.4)

        clock.advance(by: 3)
        components.pair = packagePair(at: clock.now, watts: 9)
        await store.refreshComponents()
        system.outcome = .success(try onBattery(properties: stuck, systemTotal: 21, at: clock.now))
        await store.refresh()
        XCTAssertEqual(store.currentReading.systemDrawOrigin, .smc)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 21, accuracy: 0.001)
    }

    func testSMCPowerDecoderReadsFloatAndFixedPointWatts() {
        XCTAssertEqual(SMCSystemPowerReader.wireBytes, 80)
        XCTAssertEqual(SMCSystemPowerReader.wireStride, 80)
        XCTAssertEqual(SMCSystemPowerReader.dataSizeOffset, 28)
        XCTAssertEqual(SMCSystemPowerReader.data8Offset, 42)
        XCTAssertEqual(SMCSystemPowerReader.bytesOffset, 48)

        let twelvePointFiveLE: [UInt8] = [0x00, 0x00, 0x48, 0x41]
        let twelvePointFiveBE: [UInt8] = [0x41, 0x48, 0x00, 0x00]
        XCTAssertEqual(try XCTUnwrap(SMCPowerDecoder.watts(dataType: SMCPowerDecoder.fourCC("flt "), bytes: twelvePointFiveLE)), 12.5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(SMCPowerDecoder.watts(dataType: SMCPowerDecoder.fourCC("flt "), bytes: twelvePointFiveBE)), 12.5, accuracy: 0.001)
        let sp78 = [UInt8(0x0C), UInt8(0x80)]
        XCTAssertEqual(try XCTUnwrap(SMCPowerDecoder.watts(dataType: SMCPowerDecoder.fourCC("sp78"), bytes: sp78)), 12.5, accuracy: 0.001)

        for bytes in [[UInt8](repeating: 0, count: 4), [UInt8(0x00), 0x00, 0x80, 0xBF]] {
            XCTAssertNil(SMCPowerDecoder.watts(dataType: SMCPowerDecoder.fourCC("flt "), bytes: bytes))
        }
        XCTAssertNil(SMCPowerDecoder.watts(dataType: SMCPowerDecoder.fourCC("flt "), bytes: [0x00, 0x00, 0x00, 0x45]))
        XCTAssertNil(SMCPowerDecoder.watts(dataType: SMCPowerDecoder.fourCC("ui32"), bytes: twelvePointFiveLE))
        XCTAssertNil(SMCPowerDecoder.watts(dataType: SMCPowerDecoder.fourCC("flt "), bytes: [0x00, 0x00]))
        XCTAssertNil(SMCPowerDecoder.plausible(0))
        XCTAssertEqual(SMCPowerDecoder.fourCC("PSTR"), 0x5053_5452)
    }

    private func onBattery(properties: [String: Any], systemTotal: Double? = nil, at timestamp: Date? = nil) throws -> PowerReading {
        try parseSnapshot(
            [battery([
            kIOPSIsChargingKey: false,
            kIOPSIsChargedKey: false,
            kIOPSPowerSourceStateKey: kIOPSBatteryPowerValue
        ])],
            source: kIOPSBatteryPowerValue,
            properties: properties,
            draw: .init(systemTotal: systemTotal),
            at: timestamp
        )
    }

    private func packagePair(at now: Date, watts: Double) -> ComponentEstimatePair {
        ComponentEstimatePair(acquisitionID: UUID(), startedAt: now.addingTimeInterval(-1.2),
                              duration: 1, cpuWatts: watts / 2, gpuWatts: watts / 2,
                              provenance: "test package", packageWatts: watts)
    }

    func testUnknownPositiveBatteryPowerAndNegativeSystemLoadStayHidden() throws {
        var unclassified = battery()
        unclassified[kIOPSIsChargingKey] = false
        unclassified[kIOPSIsChargedKey] = false
        unclassified[kIOPSPowerSourceStateKey] = "Unknown"
        let positive = try parseSnapshot([unclassified], source: "Other", properties: [
            "PowerTelemetryData": ["BatteryPower": 18_400, "SystemLoad": -5, "SystemPowerIn": 1_000]
        ])
        XCTAssertNil(positive.watts, "A positive magnitude without a classified state is not a rate")
        XCTAssertNil(positive.systemWatts, "A negative system load is not a draw")
        XCTAssertNil(positive.chargerWatts, "Charger input is recorded only while the source is AC")
        XCTAssertEqual(positive.batteryState, .unknown)
        XCTAssertNotEqual(positive.capabilities.battery, .unsupported)
        var over = battery()
        over[kIOPSCurrentCapacityKey] = 5
        over[kIOPSMaxCapacityKey] = 8
        XCTAssertEqual(try parse([over]).batteryPercentage, 63)
        over[kIOPSCurrentCapacityKey] = 9
        over[kIOPSMaxCapacityKey] = 8
        XCTAssertNil(try parse([over]).batteryPercentage)
    }

    private func assertFailure(_ outcome: ServiceOutcome<PowerReading>, _ expected: ServiceFailure, file: StaticString = #filePath, line: UInt = #line) {
        guard case .failure(let failure) = outcome else { return XCTFail("Expected failure", file: file, line: line) }
        XCTAssertEqual(failure, expected, file: file, line: line)
    }
}

@MainActor
private final class PackageComponentTelemetry: ComponentTelemetryService {
    var pair: ComponentEstimatePair
    init(pair: ComponentEstimatePair) { self.pair = pair }
    func sampleComponents() async -> ServiceOutcome<ComponentEstimatePair> { .success(pair) }
}

@MainActor
final class ReadingSmoothingTests: XCTestCase {
    func testSmoothReadingsAveragesTheLastFiveSeconds() async {
        let clock = FakeWattClock()
        let telemetry = FakeTelemetryService(outcome: .success(sample(at: clock.now, system: 10, battery: -10)))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, telemetry: telemetry)
        var smooth = true
        store.setSmoothReadings { smooth }
        await store.refresh()
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 10, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.watts), -10, accuracy: 0.001)

        clock.advance(by: 2)
        telemetry.outcome = .success(sample(at: clock.now, system: 20, battery: -20))
        await store.refresh()
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 15, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.watts), -15, accuracy: 0.001)

        clock.advance(by: 4)
        telemetry.outcome = .success(sample(at: clock.now, system: 40, battery: -40))
        await store.refresh()
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 30, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.watts), -30, accuracy: 0.001)
    }

    func testSampleAtTheWindowEdgeStaysInTheAverage() async {
        let clock = FakeWattClock()
        let telemetry = FakeTelemetryService(outcome: .success(sample(at: clock.now, system: 10, battery: -10)))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, telemetry: telemetry)
        store.setSmoothReadings { true }
        await store.refresh()
        clock.advance(by: ReadingSmoother.window)
        telemetry.outcome = .success(sample(at: clock.now, system: 30, battery: -30))
        await store.refresh()
        XCTAssertEqual(ReadingSmoother.window, 5, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 20, accuracy: 0.001)
    }

    func testSmoothReadingsOffPublishesEachSample() async {
        let clock = FakeWattClock()
        let telemetry = FakeTelemetryService(outcome: .success(sample(at: clock.now, system: 10, battery: -10)))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, telemetry: telemetry)
        var smooth = true
        store.setSmoothReadings { smooth }
        await store.refresh()
        clock.advance(by: 2)
        telemetry.outcome = .success(sample(at: clock.now, system: 20, battery: -20))
        await store.refresh()
        smooth = false
        clock.advance(by: 2)
        telemetry.outcome = .success(sample(at: clock.now, system: 30, battery: -30))
        await store.refresh()
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 30, accuracy: 0.001)
        smooth = true
        clock.advance(by: 2)
        telemetry.outcome = .success(sample(at: clock.now, system: 50, battery: -50))
        await store.refresh()
        // t=2 (20), t=4 (30) and t=6 (50) are inside five seconds. t=0 has aged out.
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 100.0 / 3.0, accuracy: 0.001)
    }

    func testSmoothingDoesNotMixBatteryStatesOrChargerWithDraw() async {
        let clock = FakeWattClock()
        let telemetry = FakeTelemetryService(outcome: .success(sample(at: clock.now, system: 10, battery: -10)))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, telemetry: telemetry)
        store.setSmoothReadings { true }
        await store.refresh()
        clock.advance(by: 2)
        telemetry.outcome = .success(sample(at: clock.now, system: 22, battery: 40, state: .charging, charger: 60))
        await store.refresh()
        XCTAssertEqual(store.currentReading.batteryState, .charging)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.watts), 40, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 22, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.chargerWatts), 60, accuracy: 0.001)
        clock.advance(by: 2)
        telemetry.outcome = .success(sample(at: clock.now, system: 28, battery: 20, state: .charging, charger: 80))
        await store.refresh()
        XCTAssertEqual(try XCTUnwrap(store.currentReading.watts), 30, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 25, accuracy: 0.001)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.chargerWatts), 70, accuracy: 0.001)
    }

    func testMissingSystemWattsStayMissing() async {
        let clock = FakeWattClock()
        let telemetry = FakeTelemetryService(outcome: .success(sample(at: clock.now, system: 10, battery: -10)))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, telemetry: telemetry)
        store.setSmoothReadings { true }
        await store.refresh()
        clock.advance(by: 2)
        telemetry.outcome = .success(sample(at: clock.now, system: nil, battery: -12))
        await store.refresh()
        XCTAssertNil(store.currentReading.systemWatts)
        XCTAssertEqual(try XCTUnwrap(store.currentReading.watts), -11, accuracy: 0.001)
    }

    func testRestartDropsTheSmoothingWindow() async {
        let clock = FakeWattClock()
        let telemetry = FakeTelemetryService(outcome: .success(sample(at: clock.now, system: 10, battery: -10)))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, telemetry: telemetry)
        store.setSmoothReadings { true }
        await store.refresh()
        clock.advance(by: 2)
        telemetry.outcome = .success(sample(at: clock.now, system: 20, battery: -20))
        await store.refresh()
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 15, accuracy: 0.001)
        store.restart()
        clock.advance(by: 2)
        telemetry.outcome = .success(sample(at: clock.now, system: 40, battery: -40))
        await store.refresh()
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 40, accuracy: 0.001)
    }

    func testRejectedSampleDoesNotEnterTheAverage() async {
        let clock = FakeWattClock()
        let telemetry = FakeTelemetryService(outcome: .success(sample(at: clock.now, system: 10, battery: -10)))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, telemetry: telemetry)
        store.setSmoothReadings { true }
        await store.refresh()
        clock.advance(by: 2)
        telemetry.outcome = .success(sample(at: clock.now, system: 20, battery: -20))
        await store.refresh()
        let stale = clock.now.addingTimeInterval(-1)
        telemetry.outcome = .success(sample(at: stale, system: 100, battery: -100))
        await store.refresh()
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 15, accuracy: 0.001)
        clock.advance(by: 4)
        telemetry.outcome = .success(sample(at: clock.now, system: 40, battery: -40))
        await store.refresh()
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 30, accuracy: 0.001)
    }

    func testWakeClearsTheSmoothingWindow() async {
        let clock = FakeWattClock()
        let telemetry = FakeTelemetryService(outcome: .success(sample(at: clock.now, system: 10, battery: -10)))
        let store = PowerReadingStore(currentReading: .unavailable, clock: clock, telemetry: telemetry)
        store.setSmoothReadings { true }
        await store.refresh()
        clock.advance(by: 2)
        telemetry.outcome = .success(sample(at: clock.now, system: 20, battery: -20))
        await store.refresh()
        store.handleWake()
        clock.advance(by: 1)
        telemetry.outcome = .success(sample(at: clock.now, system: 8, battery: -8))
        await store.refresh()
        XCTAssertEqual(try XCTUnwrap(store.currentReading.systemWatts), 8, accuracy: 0.001)
    }

    func testSmoothingWindowMatchesTheSettingsCopy() throws {
        XCTAssertEqual(ReadingSmoother.window, 5, accuracy: 0.001)
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let settings = try String(contentsOf: root.appendingPathComponent("Features/Settings/Views/SettingsRootView.swift"), encoding: .utf8)
        XCTAssertTrue(settings.contains("averages the last 5 seconds"))
        let app = try String(contentsOf: root.appendingPathComponent("App/WattApp.swift"), encoding: .utf8)
        XCTAssertTrue(app.contains("setSmoothReadings { appPreferences.smoothReadings }"))
        let store = try String(contentsOf: root.appendingPathComponent("Services/PowerReadingStore.swift"), encoding: .utf8)
        XCTAssertTrue(store.contains("userInitiatedAllowingIdleSystemSleep"))
        XCTAssertTrue(store.contains("beginActivity"))
        XCTAssertTrue(store.contains("endActivity"))
    }

    func testAppNapExemptionAllowsIdleSleep() {
        let options = ProcessMenuBarSamplingActivity.options
        XCTAssertEqual(options, .userInitiatedAllowingIdleSystemSleep)
        XCTAssertFalse(options.contains(.idleSystemSleepDisabled))
        XCTAssertFalse(options.contains(.idleDisplaySleepDisabled))
        XCTAssertFalse(options.contains(.latencyCritical))
        let token = ProcessMenuBarSamplingActivity().begin()
        token.end()
        token.end()
    }

    private func sample(at date: Date, system: Double?, battery: Double,
                        state: BatteryState = .discharging, charger: Double? = nil) -> PowerReading {
        PowerReading(
            mode: state == .discharging ? .onBattery : .charging,
            watts: battery,
            battery: .init(batteryPercentage: 64, batteryState: state),
            telemetry: .init(chargerWatts: charger, systemWatts: system),
            observation: .init(timestamp: date, capabilities: .init(battery: .available,
                                charger: charger == nil ? .disconnected : .available,
                                systemDraw: system == nil ? .unsupported : .available), freshness: .fresh, source: .system)
        )
    }
}
