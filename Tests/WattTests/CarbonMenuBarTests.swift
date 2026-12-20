import AppKit
import XCTest
@testable import Watt

@MainActor
final class CarbonMenuBarTests: XCTestCase {
    func testOnlyVisibleResolvedBoltShowsLowerCarbon() {
        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.displayMode = .draw
        preferences.menuBarIcon = .bolt
        preferences.showSymbol = true
        func label(_ lowerCarbon: Bool = true, reading: PowerReading = .sampleCharging) -> MenuBarStatusLabel {
            MenuBarStatusLabel(reading: reading, preferences: preferences, lowerCarbonWindow: lowerCarbon)
        }
        XCTAssertFalse(label().showsLowerCarbonBolt)
        XCTAssertTrue(preferences.updateCarbon(CarbonPreferences(region: .greatBritain, consent: true)))
        XCTAssertTrue(label().showsLowerCarbonBolt)
        XCTAssertTrue(label().accessibilityAnnouncement.contains("lower-carbon grid window"))
        XCTAssertNotEqual(label().accessibilityStateKey, label(false).accessibilityStateKey)
        XCTAssertEqual(label().statusWidthReferences, label(false).statusWidthReferences)
        XCTAssertFalse(label(false).showsLowerCarbonBolt)
        XCTAssertFalse(label().statusSymbolImage()?.isTemplate ?? true)
        preferences.showSymbol = false
        XCTAssertFalse(label().showsLowerCarbonBolt)
        preferences.showSymbol = true
        preferences.displayMode = .delta
        XCTAssertFalse(label().showsLowerCarbonBolt)
        preferences.displayMode = .draw
        preferences.menuBarIcon = .battery
        XCTAssertFalse(label().showsLowerCarbonBolt)
        preferences.menuBarIcon = .bolt
        preferences.theme = .platinum
        XCTAssertTrue(label().showsLowerCarbonBolt)
        preferences.displayMode = .iconOnly
        XCTAssertFalse(label().showsLowerCarbonBolt)
    }
}
