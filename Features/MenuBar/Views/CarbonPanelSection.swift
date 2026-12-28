import SwiftUI
import Charts

struct CarbonPanelSection: View {
    @ObservedObject var session: CarbonSession
    @Environment(\.wattTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    /// The status icon may use system green; small foreground text needs stronger contrast on light surfaces.
    private var lowCarbonText: Color {
        scheme == .dark ? WattColors.success : Color(red: 0, green: 0.43, blue: 0.17)
    }

    var body: some View {
        if session.enabled, let region = session.region {
            VStack(alignment: .leading, spacing: 6) {
                Text("Carbon-aware Use").wattThemedFont(.headline, role: .applicationEmphasized)
                if theme == .platinum {
                    content(region)
                } else {
                    GroupBox { content(region) }
                }
            }
            .accessibilityIdentifier("panel.carbon")
        }
    }

    @ViewBuilder private func content(_ region: CarbonRegion) -> some View {
        if session.source == .openElectricity {
            liveContent(region)
        } else {
            legacyContent(region)
        }
    }

    private func legacyContent(_ region: CarbonRegion) -> some View {
        let snapshot = session.snapshot
        let hours = snapshot?.rankedHours(at: session.now) ?? []
        let availability = snapshot?.forecastAvailability(at: session.now)
        let sharedZone = CarbonForecastLabel.sharedZone(hours: hours, region: region)
        return VStack(alignment: .leading, spacing: 4) {
            Text(Self.title(region: region, availability: availability, hasHours: !hours.isEmpty, lowerCarbon: session.isLowerCarbonWindow))
                .fontWeight(.semibold)
                .foregroundStyle(session.isLowerCarbonWindow ? lowCarbonText : WattColors.primaryLabel)
            Text(region.displayName).foregroundStyle(.secondary)
            if region.supportsForecast {
                if let current = snapshot?.current(at: session.now) {
                    HStack {
                        Text(current.isForecast ? "Current · forecast" : "Current · estimated actual")
                        Spacer()
                        Text("\(current.interval.gramsPerKWh.formatted(.number.precision(.fractionLength(0)))) \(region.intensityUnit)")
                    }
                } else if let latest = snapshot?.latestHistoricalActual(at: session.now) {
                    Text("Last estimated actual · \(CarbonHistoricalLabel.value(latest, region: region))")
                    Text(CarbonHistoricalLabel.period(latest, region: region)).foregroundStyle(.secondary)
                }
                if hours.isEmpty {
                    let stale = snapshot?.forecastFetchedAt != nil && availability == .stale
                    let message = if stale {
                        "Grid data is out of date. No lower-carbon window can be confirmed."
                    } else if session.fetching {
                        "Checking grid data…"
                    } else {
                        "No lower-carbon window can be confirmed."
                    }
                    Text(message)
                        .foregroundStyle(.secondary)
                } else {
                    Text("Ranked forecasts · \(region.intensityUnit)" + (sharedZone.map { " · \($0)" } ?? "")).foregroundStyle(.secondary)
                    ForEach(Array(hours.enumerated()), id: \.offset) { index, hour in
                        let current = hour.start <= session.now && session.now < hour.end
                        HStack {
                            Text("\(index + 1). \(CarbonForecastLabel.interval(hour, region: region, sharedZone: sharedZone))\(current ? " · Now" : "")")
                            Spacer()
                            Text(hour.gramsPerKWh.formatted(.number.precision(.fractionLength(0))))
                        }
                        .foregroundStyle(current && session.isLowerCarbonWindow ? lowCarbonText : WattColors.primaryLabel)
                    }
                }
                if let fetched = snapshot?.forecastFetchedAt {
                    Text("\(region.providerName) · Updated \(date(fetched, region: region, format: "d MMM HH:mm z"))").foregroundStyle(.secondary)
                } else {
                    Text(region.providerName).foregroundStyle(.secondary)
                }
            } else {
                if let latest = snapshot?.latestHistoricalActual(at: session.now) {
                    Text(CarbonHistoricalLabel.value(latest, region: region))
                        .wattThemedFont(.headline, role: .applicationEmphasized)
                    Text(CarbonHistoricalLabel.period(latest, region: region) + " · Daily historical")
                        .foregroundStyle(.secondary)
                } else {
                    Text(session.fetching ? "Checking grid data…" : "Historical data unavailable")
                }
                Text("AEMO · Published weekly").foregroundStyle(.secondary)
            }
        }
        .wattThemedFont(.caption, role: .small)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func liveContent(_ region: CarbonRegion) -> some View {
        let guidance = session.accessDenied ? nil : session.snapshot?.observedGuidance(at: session.now)
        let latest = session.snapshot?.latestHistoricalActual(at: session.now)
        return VStack(alignment: .leading, spacing: 5) {
            Text(region.displayName + " · Live intensity").foregroundStyle(.secondary)
            if let guidance {
                Text(CarbonHistoricalLabel.value(guidance.interval, region: region, source: .openElectricity))
                    .wattThemedFont(.title2.bold(), role: .applicationEmphasized)
                Text(CarbonObservedLabel.comparison(guidance))
                    .fontWeight(.semibold)
                    .foregroundStyle(session.isLowerCarbonWindow ? lowCarbonText : WattColors.primaryLabel)
                CarbonIntensityTrend(intervals: guidance.trend, median: guidance.median,
                                     end: guidance.interval.end, compact: true)
                if let median = guidance.median {
                    Text("Dashed line: median " + median.formatted(.number.precision(.fractionLength(0))) + " · gaps unavailable")
                        .foregroundStyle(.secondary)
                } else {
                    Text("Gaps unavailable").foregroundStyle(.secondary)
                }
            } else if let latest {
                Text(CarbonHistoricalLabel.value(latest, region: region, source: .openElectricity))
                    .wattThemedFont(.headline, role: .applicationEmphasized)
                Text(session.accessDenied ? "Live access denied · last observation" : "Last observation · out of date")
                    .foregroundStyle(.secondary)
            } else {
                let message = if session.accessDenied {
                    "Live access denied"
                } else if session.fetching {
                    "Checking grid data…"
                } else {
                    "Live data unavailable"
                }
                Text(message)
                    .fontWeight(.semibold)
            }
            if let interval = guidance?.interval ?? latest {
                Text("Open Electricity · " + CarbonObservedLabel.timestamp(interval.end, region: region))
                    .foregroundStyle(.secondary)
                Text(CarbonObservedLabel.age(interval.end, now: session.now) + " · Local generation CO₂")
                    .foregroundStyle(.secondary)
            } else {
                Text("Open Electricity · Local generation CO₂").foregroundStyle(.secondary)
            }
        }
        .wattThemedFont(.caption, role: .small)
        .fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func date(_ date: Date, region: CarbonRegion, format: String) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = region.timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }
    static func title(region: CarbonRegion, availability: CarbonForecastAvailability?, hasHours: Bool, lowerCarbon: Bool) -> String {
        if !region.supportsForecast { return "Latest published intensity" }
        if availability == .flat { return "No lower-carbon hours identified" }
        if !hasHours { return "Forecast unavailable" }
        return lowerCarbon ? "Lower-carbon window now" : "Next lower-carbon hours"
    }
}

/// Forecast rows use the offset at each UTC boundary. During a clock change,
/// identical or skipped wall-clock hours remain distinguishable.
enum CarbonForecastLabel {
    static func sharedZone(hours: [CarbonForecastHour], region: CarbonRegion) -> String? {
        guard let first = hours.first else { return nil }
        let zone = region.timeZone
        let offset = zone.secondsFromGMT(for: first.start)
        guard hours.allSatisfy({ zone.secondsFromGMT(for: $0.start) == offset && zone.secondsFromGMT(for: $0.end) == offset }) else {
            return nil
        }
        return format(first.start, region: region, pattern: "z")
    }

    static func interval(_ hour: CarbonForecastHour, region: CarbonRegion, sharedZone: String?) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = region.timeZone
        let sameDay = calendar.isDate(hour.start, inSameDayAs: hour.end)
        let zonePattern = sharedZone == nil ? " z" : ""
        let start = format(hour.start, region: region, pattern: "d MMM HH:mm" + zonePattern)
        let end = format(hour.end, region: region, pattern: (sameDay ? "HH:mm" : "d MMM HH:mm") + zonePattern)
        return "\(start)–\(end)"
    }

    private static func format(_ date: Date, region: CarbonRegion, pattern: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = region.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

/// Historical factors are explicitly dated in their settlement timezone.
enum CarbonHistoricalLabel {
    static func value(_ interval: CarbonIntensityInterval, region: CarbonRegion, source: CarbonDataSource? = nil) -> String {
        interval.gramsPerKWh.formatted(.number.precision(.fractionLength(0...1))) + " " + (source ?? region.defaultSource).intensityUnit
    }

    static func period(_ interval: CarbonIntensityInterval, region: CarbonRegion) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = region.timeZone
        if !region.supportsForecast {
            formatter.dateFormat = "d MMM yyyy"
            return formatter.string(from: interval.start) + " (AEST)"
        }
        formatter.dateFormat = "yyyy"
        let year = formatter.string(from: interval.start)
        let hour = CarbonForecastHour(start: interval.start, end: interval.end, gramsPerKWh: interval.gramsPerKWh)
        let period = CarbonForecastLabel.interval(hour, region: region, sharedZone: CarbonForecastLabel.sharedZone(hours: [hour], region: region))
        // Keep the interval's zone explicit when both boundaries share it.
        let zone = CarbonForecastLabel.sharedZone(hours: [hour], region: region).map { " " + $0 } ?? ""
        return period + zone + " · " + year
    }
}


enum CarbonObservedLabel {
    static func comparison(_ guidance: CarbonObservedGuidance) -> String {
        if guidance.isLowerCarbonWindow { return "Lower-carbon now · lowest 25% observed" }
        guard let change = guidance.percentageChange else { return "Waiting for enough data to compare" }
        let rounded = abs(change).rounded()
        if rounded == 0 { return "Near past 24h median" }
        return rounded.formatted(.number.precision(.fractionLength(0)))
            + "% " + (change < 0 ? "below" : "above") + " past 24h median"
    }

    static func timestamp(_ date: Date, region: CarbonRegion) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = region.timeZone
        formatter.dateFormat = "d MMM, HH:mm"
        return formatter.string(from: date) + " AEST"
    }

    static func age(_ date: Date, now: Date) -> String {
        let minutes = max(0, Int(now.timeIntervalSince(date) / 60))
        if minutes < 1 { return "Just now" }
        if minutes < 60 { return "\(minutes) min ago" }
        let hours = minutes / 60
        return hours < 24 ? "\(hours) hr ago" : "\(hours / 24) d ago"
    }
}

/// Split at missing settlement intervals so sparse data never draws an invented connection.
struct CarbonIntensityTrend: View {
    let intervals: [CarbonIntensityInterval]
    let median: Double?
    let end: Date
    var compact = false
    @Environment(\.wattPalette) private var palette

    struct Point: Identifiable {
        let interval: CarbonIntensityInterval
        let segment: Int
        var id: Date { interval.start }
    }

    static func points(_ intervals: [CarbonIntensityInterval]) -> [Point] {
        var previousEnd: Date?
        var segment = 0
        return intervals.sorted { $0.start < $1.start }.map { interval in
            if previousEnd != interval.start { segment += 1 }
            previousEnd = interval.end
            return Point(interval: interval, segment: segment)
        }
    }

    var body: some View {
        let points = Self.points(intervals)
        let isolated = Dictionary(grouping: points, by: \.segment).filter { $0.value.count == 1 }.keys
        VStack(spacing: 3) {
            Chart {
                if let median {
                    RuleMark(y: .value("Median", median))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .foregroundStyle(palette.secondaryLabel.opacity(0.7))
                }
                ForEach(points) { point in
                    LineMark(x: .value("Time", point.interval.end),
                             y: .value("Intensity", point.interval.gramsPerKWh),
                             series: .value("Segment", point.segment))
                        .foregroundStyle(palette.accent)
                        .lineStyle(StrokeStyle(lineWidth: 1.5))
                    if isolated.contains(point.segment) {
                        PointMark(x: .value("Time", point.interval.end), y: .value("Intensity", point.interval.gramsPerKWh))
                            .foregroundStyle(palette.accent).symbolSize(12)
                    }
                }
                if let last = intervals.max(by: { $0.end < $1.end }) {
                    PointMark(x: .value("Time", last.end), y: .value("Intensity", last.gramsPerKWh))
                        .foregroundStyle(palette.accent).symbolSize(16)
                }
            }
            .chartXScale(domain: end.addingTimeInterval(-86_400)...end)
            .chartXAxis(.hidden)
            .chartYAxis(compact ? .hidden : .visible)
            .frame(height: compact ? 48 : 100)
            .accessibilityLabel("Grid intensity over the past 24 hours, gaps indicate unavailable data")
            HStack {
                Text("24h ago")
                Spacer()
                Text("Latest")
            }
            .wattThemedFont(.caption2, role: .small)
            .foregroundStyle(.secondary)
        }
    }
}
