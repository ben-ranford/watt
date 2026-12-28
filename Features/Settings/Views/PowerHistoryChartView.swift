import Charts
import SwiftUI

/// User-facing history copy. History stays on this Mac.
enum PowerHistoryCopy {
    static let sectionTitle = "History"
    static let panelToggle = "Show battery history in the menu bar panel"
    static let range = "Range"
    static let empty = "No history yet. Watt? adds a sample about once a minute."
    static let saveFailed = "Couldn’t save history. Live readings are still updating."
    static let unreadable = "Couldn’t read history. Live readings are still updating."
    static let footer = "History stays on this Mac. Watt? keeps 7 days, then drops the oldest samples."
}

struct PowerHistoryControls: View {
    let samples: [PowerHistorySample]
    let failure: ServiceFailure?
    @Binding var window: PowerHistoryWindow
    var motionEnabled = false
    var accessibilityPrefix = "settings.history"

    var body: some View {
        Picker(PowerHistoryCopy.range, selection: $window) {
            ForEach(PowerHistoryWindow.allCases) { Text($0.title).tag($0) }
        }
        .accessibilityIdentifier("\(accessibilityPrefix).range")
        PowerHistoryChartView(samples: samples, window: window, failure: failure,
                              accessibilityPrefix: accessibilityPrefix)
            .wattFade(.reveal, when: window, enabled: motionEnabled)
    }
}

/// Hours and days charts. Colours, type, and motion come from the shared
/// tokens, so a later theme that retints those tokens retints the chart.
struct PowerHistoryChartView: View {
    var samples: [PowerHistorySample]
    var window: PowerHistoryWindow
    var failure: ServiceFailure?
    var now: Date = Date()
    var accessibilityPrefix = "settings.history"

    private var points: [PowerHistoryChartPoint] {
        PowerHistoryChartModel.points(samples: samples, window: window, now: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: WattSpacing.sm) {
            if let message = failureMessage {
                Text(message)
                    .font(WattTypography.subheadline)
                    .foregroundStyle(WattColors.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(accessibilityPrefix).status")
            }
            if points.isEmpty {
                Text(PowerHistoryCopy.empty)
                    .font(WattTypography.subheadline)
                    .foregroundStyle(WattColors.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("\(accessibilityPrefix).empty")
            } else {
                chart
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(PowerHistoryChartModel.accessibilitySummary(
                        samples: samples, window: window, now: now))
            }
        }
        .frame(maxWidth: .infinity, minHeight: 120, alignment: .leading)
    }

    private var chart: some View {
        Chart(points) { point in
            LineMark(
                x: .value("Time", point.date),
                y: .value("Watts", point.watts)
            )
            .foregroundStyle(by: .value("Channel", point.channel))
            .interpolationMethod(.linear)
            .lineStyle(StrokeStyle(lineWidth: 1.5))
        }
        .chartForegroundStyleScale([
            PowerHistoryChannel.system.rawValue: WattColors.primaryLabel,
            PowerHistoryChannel.charger.rawValue: WattColors.success,
            PowerHistoryChannel.battery.rawValue: WattColors.accent,
            PowerHistoryChannel.cpu.rawValue: WattColors.secondaryLabel,
            PowerHistoryChannel.gpu.rawValue: WattColors.disabledLabel
        ])
        .chartXScale(domain: now.addingTimeInterval(-window.duration)...now)
        .chartLegend(position: .bottom, alignment: .leading)
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 4))
        }
        .chartYAxis {
            AxisMarks(values: .automatic(desiredCount: 4))
        }
        .frame(height: 180)
        // Inserted points must not transition. A sample about once a minute
        // would otherwise animate, including while Settings is not on screen.
        // Reduce Motion is already the rule for every other Watt? transition.
        .transaction { transaction in
            transaction.disablesAnimations = true
        }
        .accessibilityIdentifier("\(accessibilityPrefix).chart")
    }

    private var failureMessage: String? {
        switch failure {
        case .invalidData: PowerHistoryCopy.unreadable
        case .persistence: PowerHistoryCopy.saveFailed
        case nil: nil
        default: PowerHistoryCopy.saveFailed
        }
    }
}

/// Settings and the menu bar use the same availability and freshness rules.
struct BatteryHealthView: View {
    let current: BatteryHealth?
    let samples: [BatteryHealthPoint]
    let failed: Bool
    let inPanel: Bool
    private var accessibilityPrefix: String { inPanel ? "panel.health" : "settings.health" }

    init?(powerStore: PowerReadingStore, inPanel: Bool = false) {
        guard powerStore.currentReading.batteryState != .noBattery else { return nil }
        current = powerStore.currentBatteryHealth
        samples = powerStore.batteryHealthHistory?.samples ?? []
        guard current != nil || !samples.isEmpty else { return nil }
        failed = powerStore.batteryHealthHistory?.failed ?? false
        self.inPanel = inPanel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let cycles = current?.cycleCount {
                LabeledContent("Cycle count", value: cycles.formatted())
                    .accessibilityIdentifier("\(accessibilityPrefix).cycles")
            }
            if let design = current?.designCapacity {
                LabeledContent("Design capacity", value: "\(design.formatted()) mAh")
            }
            if let full = current?.fullChargeCapacity {
                LabeledContent("Full-charge capacity", value: "\(full.formatted()) mAh")
                    .accessibilityIdentifier("\(accessibilityPrefix).capacity")
            }
            if let full = current?.fullChargeCapacity, let design = current?.designCapacity {
                LabeledContent("Capacity versus design", value: (Double(full) / Double(design)).formatted(.percent.precision(.fractionLength(0))))
            }
            if samples.contains(where: { $0.values.fullChargeCapacity != nil }) {
                trend("Full-charge capacity (mAh)", value: \.fullChargeCapacity)
            }
            if samples.contains(where: { $0.values.cycleCount != nil }) {
                trend("Cycle count", value: \.cycleCount)
            }
            if failed {
                Text("Couldn’t read or save battery health history.")
                    .foregroundStyle(.secondary)
            }
            if !inPanel {
                Text("Battery health stays on this Mac. Watt? keeps one sample per day for up to one year.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.health.privacy")
            }
        }
    }

    private func trend(_ title: String, value: KeyPath<BatteryHealth, Int?>) -> some View {
        let points = samples.filter { $0.values[keyPath: value] != nil }
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption)
            Chart(points) { point in
                if let number = point.values[keyPath: value] {
                    PointMark(x: .value("Date", point.timestamp), y: .value(title, number))
                }
            }
            .frame(height: 94)
            .accessibilityLabel(title)
            if let first = points.first, let last = points.last,
               let start = first.values[keyPath: value], let end = last.values[keyPath: value] {
                Text("\(first.timestamp.formatted(date: .abbreviated, time: .omitted)): \(start.formatted()) · \(last.timestamp.formatted(date: .abbreviated, time: .omitted)): \(end.formatted())")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
