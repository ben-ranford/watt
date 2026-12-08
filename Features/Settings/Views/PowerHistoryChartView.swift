import Charts
import SwiftUI

/// User-facing history copy. History stays on this Mac.
enum PowerHistoryCopy {
    static let sectionTitle = "History"
    static let range = "Range"
    static let empty = "No history yet. Watt? adds a sample about once a minute."
    static let saveFailed = "Couldn’t save history. Live readings are still updating."
    static let unreadable = "Couldn’t read history. Live readings are still updating."
    static let footer = "History stays on this Mac. Watt? keeps 7 days, then drops the oldest samples."
}

/// Hours and days charts. Colours, type, and motion come from the shared
/// tokens, so a later theme that retints those tokens retints the chart.
struct PowerHistoryChartView: View {
    var samples: [PowerHistorySample]
    var window: PowerHistoryWindow
    var failure: ServiceFailure?
    var now: Date = Date()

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
                    .accessibilityIdentifier("settings.history.status")
            }
            if points.isEmpty {
                Text(PowerHistoryCopy.empty)
                    .font(WattTypography.subheadline)
                    .foregroundStyle(WattColors.secondaryLabel)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.history.empty")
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
        .chartForegroundStyleScale(scale)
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
        .accessibilityIdentifier("settings.history.chart")
    }

    private var scale: [String: Color] {
        var mapping: [String: Color] = [:]
        for channel in PowerHistoryChannel.allCases where points.contains(where: { $0.channel == channel.rawValue }) {
            mapping[channel.rawValue] = color(for: channel)
        }
        return mapping
    }

    private func color(for channel: PowerHistoryChannel) -> Color {
        switch channel {
        case .system: WattColors.primaryLabel
        case .charger: WattColors.success
        case .battery: WattColors.accent
        case .cpu: WattColors.secondaryLabel
        case .gpu: WattColors.disabledLabel
        }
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
