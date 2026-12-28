import XCTest
@testable import Watt

@MainActor
final class StatusPanelVoiceOverSummaryTests: XCTestCase {
    func testChargingPreservesJ111Phrase() {
        XCTAssertEqual(StatusPanelModel(reading: .sampleCharging).voiceOverSummary,
                       "Charging, +42.1 W, Into battery · 64% · full in 38 min")
    }

    func testChargerRowAnnouncesMeasuredPowerRatingConnectorAndSerial() {
        let panel = chargerPanel()
        XCTAssertEqual(panel.chargerSubtitle, "96 W Apple · MagSafe")
        XCTAssertEqual(panel.chargerConnector, .magSafe)
        let row = panel.accessibilityRows.first
        XCTAssertEqual(row?.label, "Charger input")
        XCTAssertEqual(row?.value, "65.0 W")
        XCTAssertEqual(row?.serialLine, "Serial Fixture-VoiceOver")
        XCTAssertEqual(row?.spokenValue, "65.0 W, 96 W Apple · MagSafe, Serial Fixture-VoiceOver")
    }

    func testChargerRowOmitsMissingIdentityAndSpellsOutUnavailableMeasuredPower() {
        let noIdentity = chargerPanel(connector: nil, serial: nil)
        XCTAssertNil(noIdentity.chargerConnector)
        XCTAssertEqual(noIdentity.chargerAccessibilityRow.spokenValue, "65.0 W, 96 W charger")
        let noSerial = chargerPanel(connector: .usbC, serial: nil)
        XCTAssertEqual(noSerial.chargerSubtitle, "96 W USB-C charger")
        XCTAssertEqual(noSerial.chargerConnector, .usbC)
        let noLiveWatts = chargerPanel(capability: .unsupported, watts: nil)
        XCTAssertEqual(noLiveWatts.chargerAccessibilityRow.spokenValue,
                       "Unavailable, 96 W Apple · MagSafe, Serial Fixture-VoiceOver")
        let noRating = chargerPanel(rating: nil)
        XCTAssertEqual(noRating.chargerAccessibilityRow.spokenValue,
                       "65.0 W, MagSafe, Serial Fixture-VoiceOver")
    }

    func testChargerRowOmitsCachedIdentityAfterDisconnectOrExpiry() {
        for panel in [chargerPanel(capability: .disconnected), chargerPanel(freshness: .stale)] {
            XCTAssertNil(panel.chargerConnector)
            XCTAssertNil(panel.chargerSubtitle)
            XCTAssertNil(panel.chargerSerial)
        }
    }

    private func chargerPanel(connector: ChargerConnector? = .magSafe, serial: String? = "Fixture-VoiceOver",
                              capability: Capability = .available, freshness: ReadingFreshness = .fresh,
                              watts: Double? = 65, rating: Int? = 96) -> StatusPanelModel {
        let reading = PowerReading(
            mode: .charging,
            watts: 42.1,
            battery: .init(batteryState: .charging),
            telemetry: .init(chargerWatts: watts, systemWatts: 22.9),
            observation: .init(capabilities: .init(battery: .available, charger: capability, systemDraw: .available), freshness: freshness, source: .fixture),
            charger: .init(adapterRatedWatts: rating, adapterName: "USB-C charger", adapterSerial: serial, chargerConnector: connector, adapterSerialRatedWatts: serial == nil ? nil : rating)
        )
        return StatusPanelModel(reading: reading)
    }

    #if DEBUG || SWIFT_PACKAGE
    func testDischargingPreservesOnBatteryPhrase() {
        XCTAssertEqual(StatusPanelModel(reading: .sampleOnBattery).voiceOverSummary,
                       "On battery, −18.4 W, From battery · 64% · about 4 h 10 min left")
    }

    func testDesktopDoesNotAnnounceBatteryFlow() {
        XCTAssertEqual(StatusPanelModel(reading: .sampleDesktopSystemDraw).voiceOverSummary,
                       "Drawing, 38.2 W, No battery, so it’s all draw")
    }

    func testFullOnAdapterDoesNotAnnounceBatteryFlow() {
        XCTAssertEqual(StatusPanelModel(reading: .sampleFullOnAdapter).voiceOverSummary,
                       "Full, 19.8 W, 100% · running straight off the charger")
    }

    func testLegacyFullDoesNotAnnounceBatteryFlow() {
        XCTAssertEqual(StatusPanelModel(reading: .sampleChargedOnAdapter).voiceOverSummary,
                       "Fully Charged, 0.0 W, 100%")
    }

    func testOptimisedHoldDoesNotAnnounceBatteryFlow() {
        XCTAssertEqual(StatusPanelModel(reading: .sampleChargingHold).voiceOverSummary,
                       "Holding at 80%, 0.0 W, Because Optimised Battery Charging is on. Charging resumes before you usually unplug.")
    }

    func testGenericHoldDoesNotAnnounceBatteryFlow() {
        let reading = PowerReading(
            mode: .charged,
            watts: 0,
            battery: .init(batteryPercentage: 80, batteryState: .chargingHold),
            telemetry: .init(chargerWatts: 21.4, systemWatts: 21.4),
            observation: .init(timestamp: PowerReading.sampleChargingHold.timestamp, capabilities: .init(battery: .available, charger: .available, systemDraw: .available), source: .fixture)
        )
        XCTAssertEqual(StatusPanelModel(reading: reading).voiceOverSummary,
                       "Charging Paused, 0.0 W, 80%")
    }
    #endif
}
