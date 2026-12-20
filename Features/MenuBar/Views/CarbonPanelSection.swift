import SwiftUI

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

    private func content(_ region: CarbonRegion) -> some View {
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
                    Text(stale ? "Grid data is out of date. No lower-carbon window can be confirmed." : session.fetching ? "Checking grid data…" : "No lower-carbon window can be confirmed.")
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
    static func value(_ interval: CarbonIntensityInterval, region: CarbonRegion) -> String {
        interval.gramsPerKWh.formatted(.number.precision(.fractionLength(0...1))) + " " + region.intensityUnit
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
