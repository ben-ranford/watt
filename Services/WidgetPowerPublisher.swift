import Foundation
import WidgetKit

@MainActor
final class WidgetPowerPublisher {
    private let url: URL
    private let preferences: PreferencesStore
    private var lastAttempt: Date?
    private var isWriting = false
    private var lastReload: Date?

    init(url: URL, preferences: PreferencesStore) {
        self.url = url
        self.preferences = preferences
    }

    func record(_ reading: PowerReading, now: Date) {
        guard reading.source == .system, reading.freshness == .fresh, reading.hasCurrentObservation,
              reading.timestamp <= now, now.timeIntervalSince(reading.timestamp) < WidgetPowerSnapshot.maximumAge,
              !isWriting,
              lastAttempt.map({ $0 > now || now.timeIntervalSince($0) >= 60 }) ?? true else { return }
        let snapshot = Self.snapshot(reading, mode: preferences.displayMode, precision: preferences.precision)
        // At most one atomic write in flight. Sampling continues on the main
        // actor and there is no queue of old readings to publish afterwards.
        lastAttempt = now
        isWriting = true
        let url = self.url
        Task { [weak self] in
            let wrote = await Task.detached(priority: .utility) {
                (try? snapshot.write(to: url)) != nil
            }.value
            guard let self else { return }
            self.isWriting = false
            guard wrote else { return }
            if self.lastReload.map({ $0 > now || now.timeIntervalSince($0) >= 15 * 60 }) ?? true {
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetPowerSnapshot.kind)
                self.lastReload = now
            }
        }
    }

    static func snapshot(_ reading: PowerReading, mode: WattDisplayMode, precision: WattPrecision) -> WidgetPowerSnapshot {
        var display = mode == .components ? WattDisplayMode.draw : mode
        if display == .charger && reading.capabilities.charger != .available {
            display = .delta
        }
        let watts = reading.value(for: display)
        let value = watts.map { PowerFormatter.watts($0, signed: display == .delta, precision: precision) }
        let batteryStatus: String?
        switch reading.batteryState {
        case .charging: batteryStatus = "Charging"
        case .discharging: batteryStatus = "On battery"
        case .chargingHold: batteryStatus = "Charging on hold"
        case .full: batteryStatus = "Fully charged"
        case .noBattery, .unknown: batteryStatus = nil
        }
        let percentage = reading.batteryState == .noBattery ? nil : reading.batteryPercentage
        return WidgetPowerSnapshot(timestamp: reading.timestamp,
                                   title: display == .iconOnly ? "Power" : display.title,
                                   value: value, showsWatts: display != .iconOnly, batteryPercentage: percentage, batteryStatus: batteryStatus)
    }
}
