import SwiftUI
import Charts

struct CarbonSettingsView: View {
    @ObservedObject var session: CarbonSession
    @State private var setup = false
    @State private var delete = false
    @State private var failed = false
    @State private var liveConsent = false
    @State private var acceptedCommunityTerms = false
    @Environment(\.wattTheme) private var theme

    var body: some View {
        Section("Carbon-aware Use") {
            toggle("Carbon-aware use", value: Binding(get: { session.enabled }, set: { enabled in
                if enabled { setup = true }
                else { failed = !session.disable() }
            }))
            if session.enabled, let region = session.region, let source = session.source {
                HStack {
                    regionPicker(region)
                    Spacer(minLength: 4)
                    if theme == .platinum {
                        PlatinumPushButton(title: "Find My Region…") { setup = true }
                    } else {
                        Button("Find My Region…") { setup = true }.controlSize(.small)
                    }
                }
                if region != .greatBritain { sourcePicker(source) }
                VStack(alignment: .leading, spacing: 4) {
                    toggle("Record estimated carbon impact", value: Binding(get: { session.historyEnabled }, set: { failed = !session.setHistoryEnabled($0) }))
                    Text("Local AC charger energy only · 30-day retention").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                HStack {
                    Text("Get regional lower-carbon guidance and estimate charger emissions.").foregroundStyle(.secondary)
                    Spacer()
                    if theme == .platinum {
                        PlatinumPushButton(title: "Set Up…", prominent: true) { setup = true }
                    } else {
                        Button("Set Up…") { setup = true }
                    }
                }
                Text("No grid lookups or new carbon history while off.").foregroundStyle(.secondary)
            }
            if session.hasHistory || session.historyFailure != nil {
                HStack {
                    Text("Saved history stays on this Mac for up to 30 days.").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    if theme == .platinum {
                        PlatinumPushButton(title: "Clear Carbon History…", destructive: true) { delete = true }
                    } else {
                        Button("Clear Carbon History…", role: .destructive) { delete = true }.controlSize(.small)
                    }
                }
            }
            if failed { Text("Couldn’t save your changes. Try again.").foregroundStyle(.secondary) }
            if session.historyFailure != nil {
                Text("Couldn’t read or save carbon history.").foregroundStyle(.secondary)
                    .accessibilityIdentifier("carbon.history.persistenceFailure")
            }
        }
        .wattThemedFont(.body, role: .application)
        .sheet(isPresented: $setup) {
            CarbonSetupView(session: session, startsWithOffer: false) { setup = false; return true }
        }
        .sheet(isPresented: $liveConsent) {
            VStack(alignment: .leading, spacing: 14) {
                Text("Enable live carbon data").wattThemedFont(.title2.bold(), role: .systemEmphasized)
                Text("Open Electricity publishes five-minute operational CO₂ data. Only the selected region and fixed date ranges are sent. Existing carbon estimates remain separate.")
                    .fixedSize(horizontal: false, vertical: true)
                CarbonCommunityConsent(accepted: $acceptedCommunityTerms)
                HStack {
                    Spacer()
                    if theme == .platinum {
                        PlatinumPushButton(title: "Cancel") { liveConsent = false }
                        PlatinumPushButton(title: "Enable", prominent: true, enabled: acceptedCommunityTerms, action: enableLive)
                    } else {
                        Button("Cancel") { liveConsent = false }
                        Button("Enable", action: enableLive).buttonStyle(.borderedProminent)
                            .disabled(!acceptedCommunityTerms)
                    }
                }
            }
            .padding(24).frame(width: WattSpacing.onboardingWidth)
            .wattThemedFont(.body, role: .application)
        }
        .confirmationDialog("Clear carbon history?", isPresented: $delete, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { failed = !session.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all saved carbon estimates and pending energy history on this Mac. New history can still be recorded while enabled.")
        }

        if session.enabled, let region = session.region, let source = session.source {
            Section("Grid data") {
                if source == .openElectricity {
                    liveAttribution(region)
                } else {
                VStack(alignment: .leading, spacing: 4) {
                if region.supportsForecast {
                    let availability = session.snapshot?.forecastAvailability(at: session.now)
                    if availability == .available, let fetched = session.snapshot?.forecastFetchedAt {
                        Text("Forecast updated \(formatted(fetched, region: region))")
                    } else if availability == .flat {
                        Text("No lower-carbon hours identified")
                    } else if availability == .stale, session.snapshot?.forecastFetchedAt != nil {
                        Text("Forecast out of date")
                    } else {
                        Text(session.fetching ? "Checking forecast…" : "Forecast unavailable")
                    }
                    if let fetched = session.snapshot?.actualFetchedAt {
                        Text("Estimated actuals updated \(formatted(fetched, region: region))")
                    }
                }
                if let latest = session.snapshot?.latestHistoricalActual(at: session.now) {
                    Text((region.supportsForecast ? "Last estimated actual · " : "Latest published intensity · ")
                         + CarbonHistoricalLabel.value(latest, region: region))
                    Text(CarbonHistoricalLabel.period(latest, region: region)).foregroundStyle(.secondary)
                } else {
                    Text(session.fetching ? "Checking historical data…" : "Historical data unavailable")
                }
                Text(region.basis).foregroundStyle(.secondary)
                if region.supportsForecast {
                    Link("NESO · Carbon Intensity API (CC BY 4.0)", destination: URL(string: "https://api.carbonintensity.org.uk/")!)
                } else {
                    Link("AEMO · Carbon Dioxide Equivalent Intensity Index", destination: URL(string: "https://www.aemo.com.au/energy-systems/electricity/national-electricity-market-nem/market-operations/settlements-and-payments/settlements/carbon-dioxide-equivalent-intensity-index")!)
                }
                Text(region.supportsForecast ? "Forecast and estimated actuals kept separate" : "Daily factors published weekly").foregroundStyle(.secondary)
                }
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .wattThemedFont(.body, role: .application)
        }
    }

    @ViewBuilder private func liveAttribution(_ region: CarbonRegion) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("Open Electricity (The Superpower Institute) · CC BY-NC 4.0").fontWeight(.semibold)
            if let latest = session.snapshot?.latestHistoricalActual(at: session.now) {
                Text(CarbonObservedLabel.timestamp(latest.end, region: region) + " · " + CarbonObservedLabel.age(latest.end, now: session.now))
                    .foregroundStyle(.secondary)
            }
            Text("Watt? calculates operational CO₂ from local generation emissions and energy, excluding interconnector flows.")
                .foregroundStyle(.secondary)
            CarbonCommunityLinks()
            if session.accessDenied {
                Text("Live access denied. Automatic requests are paused.").foregroundStyle(.secondary)
                if theme == .platinum {
                    PlatinumPushButton(title: "Retry Live Source") { failed = !session.retryLiveSource() }
                } else {
                    Button("Retry Live Source") { failed = !session.retryLiveSource() }
                }
            }
        }
        .wattThemedFont(.caption, role: .small)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private func sourcePicker(_ source: CarbonDataSource) -> some View {
        let selection = Binding(get: { source }, set: { chosen in
            guard chosen != source else { return }
            if chosen == .openElectricity {
                acceptedCommunityTerms = false
                liveConsent = true
            } else {
                failed = !session.changeSource(chosen)
            }
        })
        let options: [CarbonDataSource] = [.openElectricity, .aemo]
        if theme == .platinum {
            PlatinumSettingRow(title: "Data source") {
                PlatinumPopup(selection: selection, options: options, label: { $0.displayTitle }, width: 234)
            }
        } else {
            Picker("Data source", selection: selection) {
                ForEach(options, id: \.self) { Text($0.displayTitle).tag($0) }
            }
        }
    }

    private func enableLive() {
        guard acceptedCommunityTerms, session.changeSource(.openElectricity, acceptedCommunityTerms: true) else {
            failed = true
            liveConsent = false
            return
        }
        failed = false
        liveConsent = false
    }

    @ViewBuilder private func regionPicker(_ region: CarbonRegion) -> some View {
        let selection = Binding(get: { region }, set: { failed = !session.changeRegion($0) })
        if theme == .platinum {
            PlatinumSettingRow(title: "Grid region") {
                PlatinumPopup(selection: selection, options: CarbonRegion.allCases, label: { $0.displayName })
            }
        } else {
            Picker("Grid region", selection: selection) {
                ForEach(CarbonRegion.allCases) { Text($0.displayName).tag($0) }
            }
        }
    }

    @ViewBuilder private func toggle(_ title: String, value: Binding<Bool>) -> some View {
        if theme == .platinum {
            PlatinumSettingRow(title: title) {
                PlatinumCheckbox(title: "", isOn: value).accessibilityLabel(title)
            }
        } else {
            Toggle(title, isOn: value)
        }
    }

    private func formatted(_ date: Date, region: CarbonRegion) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = region.timeZone
        formatter.dateFormat = "d MMM yyyy, HH:mm z"
        return formatter.string(from: date)
    }
}

struct CarbonHistorySwitcher: View {
    @ObservedObject var session: CarbonSession
    @ObservedObject var powerStore: PowerReadingStore
    @State private var metric: Metric = .power
    @State private var powerWindow = PowerHistoryWindow.hours

    private enum Metric: String, CaseIterable {
        case power = "Power"
        case carbon = "Carbon impact"
        case grid = "Grid intensity"
    }

    var body: some View {
        let available = session.enabled || session.hasHistory
        let options: [Metric] = session.enabled ? Metric.allCases : [.power, .carbon]
        if available {
            Picker("Metric", selection: $metric) {
                ForEach(options, id: \.self) { Text($0.rawValue).tag($0) }
            }.pickerStyle(.segmented)
                .onChange(of: session.enabled) { enabled in
                    if !enabled && metric == .grid { metric = .carbon }
                }
        }
        if metric == .carbon && available {
            CarbonHistoryChartView(session: session)
        } else if metric == .grid && session.enabled {
            CarbonGridHistoryView(session: session)
        } else {
            Picker(PowerHistoryCopy.range, selection: $powerWindow) {
                ForEach(PowerHistoryWindow.allCases) { Text($0.title).tag($0) }
            }
            .accessibilityIdentifier("settings.history.range")
            PowerHistoryChartView(samples: powerStore.history?.samples ?? [], window: powerWindow, failure: powerStore.history?.failure)
            Text(PowerHistoryCopy.footer).foregroundStyle(.secondary).accessibilityIdentifier("settings.history.privacy")
        }
    }
}

struct CarbonHistorySeries: Hashable {
    let region: CarbonRegion
    let source: CarbonDataSource

    var title: String {
        let label: String
        switch source {
        case .aemo: label = "AEMO daily CO₂e"
        case .neso: label = "NESO CO₂"
        case .openElectricity: label = "Open Electricity CO₂"
        }
        return label + " · " + region.displayName
    }
}

/// Aggregate only the selected source's measured energy. Zero energy is a valid observation.
struct CarbonImpactSummary {
    let matchedWh: Double
    let pendingWh: Double
    let grams: Double?
    var coverage: Double? {
        let total = matchedWh + pendingWh
        return total > 0 ? matchedWh / total : nil
    }

    init(buckets: [CarbonEnergyBucket]) {
        let matched = buckets.filter { $0.estimatedGrams != nil }
        matchedWh = matched.map(\.wattHours).reduce(0, +)
        pendingWh = buckets.filter { $0.estimatedGrams == nil }.map(\.wattHours).reduce(0, +)
        grams = matched.isEmpty ? nil : matched.compactMap(\.estimatedGrams).reduce(0, +)
    }
}

struct CarbonHistoryChartView: View {
    @ObservedObject var session: CarbonSession
    @Environment(\.wattPalette) private var palette
    @Environment(\.wattTheme) private var theme
    @State private var days = 1
    @State private var selected: CarbonHistorySeries?

    private struct Bin: Identifiable {
        let id: Date
        let end: Date
        let grams: Double
    }

    private var series: [CarbonHistorySeries] {
        var options = Set(session.historyBuckets.map { CarbonHistorySeries(region: $0.region, source: $0.source) })
        if session.enabled, let region = session.region, let source = session.source {
            options.insert(CarbonHistorySeries(region: region, source: source))
        }
        return options.sorted { $0.title < $1.title }
    }

    private var currentSeries: CarbonHistorySeries? {
        if let selected, series.contains(selected) { return selected }
        if session.enabled, let region = session.region, let source = session.source {
            return CarbonHistorySeries(region: region, source: source)
        }
        return series.first
    }

    var body: some View {
        if let current = currentSeries {
            if series.count > 1 {
                let selection = Binding(get: { current }, set: { selected = $0 })
                if theme == .platinum {
                    PlatinumSettingRow(title: "Source") {
                        PlatinumPopup(selection: selection, options: series, label: { $0.title }, width: 280)
                    }
                } else {
                    Picker("Source", selection: selection) {
                        ForEach(series, id: \.self) { Text($0.title).tag($0) }
                    }
                }
            }
            let hourly = current.source != .aemo && days == 1
            let range = current.source == .aemo && days == 1 ? 7 : days
            let selection = Binding(get: { range }, set: { days = $0 })
            Picker("Range", selection: selection) {
                if current.source != .aemo { Text("24h").tag(1) }
                Text("7d").tag(7)
                Text("30d").tag(30)
            }.pickerStyle(.segmented)
            let calendar = calendar(for: current.region)
            let start = windowStart(calendar: calendar, source: current.source, range: range, hourly: hourly)
            let buckets = session.historyBuckets.filter {
                $0.region == current.region && $0.source == current.source && $0.start >= start && $0.start <= session.now
            }
            details(buckets: buckets, series: current, calendar: calendar, start: start, hourly: hourly)
        } else {
            Text("No carbon estimates yet").foregroundStyle(.secondary)
            Text(emptyHistoryMessage).foregroundStyle(.secondary)
        }
    }

    private func calendar(for region: CarbonRegion) -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = region.timeZone
        return calendar
    }

    private func windowStart(calendar: Calendar, source: CarbonDataSource, range: Int, hourly: Bool) -> Date {
        if hourly {
            let cutoff = session.now.addingTimeInterval(-86_400)
            let boundary = source.bucketStart(containing: cutoff)
            return boundary == cutoff ? boundary : boundary.addingTimeInterval(source.bucketDuration)
        }
        let today = calendar.startOfDay(for: session.now)
        return calendar.date(byAdding: .day, value: 1 - range, to: today) ?? today
    }

    private func bins(_ buckets: [CarbonEnergyBucket], calendar: Calendar, hourly: Bool) -> [Bin] {
        let component: Calendar.Component = hourly ? .hour : .day
        let grouped = Dictionary(grouping: buckets) { calendar.dateInterval(of: component, for: $0.start)?.start ?? $0.start }
        return grouped.compactMap { start, samples in
            guard let end = calendar.dateInterval(of: component, for: start)?.end,
                  let grams = CarbonImpactSummary(buckets: samples).grams else { return nil }
            return Bin(id: start, end: min(end, session.now), grams: grams)
        }.sorted { $0.id < $1.id }
    }

    private func details(buckets: [CarbonEnergyBucket], series: CarbonHistorySeries, calendar: Calendar,
                         start: Date, hourly: Bool) -> some View {
        let summary = CarbonImpactSummary(buckets: buckets)
        let unit = series.source.massUnit
        return VStack(alignment: .leading, spacing: 6) {
            if let grams = summary.grams {
                Text(grams.formatted(.number.precision(.fractionLength(0...2))) + " " + unit + " estimated")
                    .wattThemedFont(.title2.bold(), role: .applicationEmphasized)
            } else {
                Text("No carbon estimate yet").wattThemedFont(.headline, role: .applicationEmphasized)
            }
            if !buckets.isEmpty {
                Text(summary.matchedWh.formatted(.number.precision(.fractionLength(0...1))) + " Wh matched · "
                     + summary.pendingWh.formatted(.number.precision(.fractionLength(0...1))) + " Wh pending"
                     + (summary.coverage.map { " · " + $0.formatted(.percent.precision(.fractionLength(0))) + " energy coverage" } ?? " · Zero measured energy"))
                    .foregroundStyle(.secondary)
                if summary.grams != nil {
                    Chart(bins(buckets, calendar: calendar, hourly: hourly)) { point in
                        RectangleMark(xStart: .value("Start", max(point.id, start)), xEnd: .value("End", point.end),
                                      yStart: .value(unit, 0), yEnd: .value(unit, point.grams))
                            .foregroundStyle(palette.accent)
                        if point.grams == 0 {
                            PointMark(x: .value("Time", point.id), y: .value(unit, 0))
                                .foregroundStyle(palette.accent).symbolSize(12)
                        }
                    }
                    .chartXScale(domain: start...max(session.now, start.addingTimeInterval(1)))
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 4)) { value in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel {
                                if let date = value.as(Date.self) { Text(dayLabel(date, region: series.region, hourly: hourly)) }
                            }
                        }
                    }
                    .frame(height: 100)
                    Text((hourly ? "Hourly " : "Daily ") + unit + " · measured AC charger energy"
                         + (series.region == .greatBritain ? "" : " · AEST"))
                    if hourly {
                        Text("24h aligned to " + (series.source == .openElectricity ? "5-minute" : "30-minute") + " intervals.")
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Recorded energy has no matching grid intensity yet.").foregroundStyle(.secondary)
                }
            } else {
                Text(emptyHistoryMessage).foregroundStyle(.secondary)
            }
            Text(series.title + " · " + series.source.basis).foregroundStyle(.secondary)
            if buckets.contains(where: { $0.estimatedGrams == nil }) && series.source == .aemo && session.source != .aemo {
                Text("Pending AEMO estimates can update when you select AEMO again.").foregroundStyle(.secondary)
            }
            Text(series.source == .openElectricity ? "Unmatched intervals older than 48 hours remain unestimated." : "Gaps are unestimated.")
                .foregroundStyle(.secondary)
        }
        .wattThemedFont(.caption, role: .small)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dayLabel(_ date: Date, region: CarbonRegion, hourly: Bool) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = region.timeZone
        formatter.dateFormat = hourly ? (region == .greatBritain ? "HH:mm z" : "HH:mm") : "d MMM"
        return formatter.string(from: date)
    }

    private var emptyHistoryMessage: String {
        if !session.enabled { return "Carbon-aware use is off. Saved estimates remain on this Mac until cleared or expired." }
        if !session.historyEnabled { return "Turn on Record estimated carbon impact to collect new AC charger energy." }
        return "Estimates start with new measured AC charger energy."
    }
}

private struct CarbonGridHistoryView: View {
    @ObservedObject var session: CarbonSession
    @Environment(\.wattPalette) private var palette

    var body: some View {
        if let region = session.region, let source = session.source {
            let snapshot = session.snapshot
            if let latest = snapshot?.latestHistoricalActual(at: session.now) {
                Text(CarbonHistoricalLabel.value(latest, region: region, source: source))
                    .wattThemedFont(.title2.bold(), role: .applicationEmphasized)
                if source == .openElectricity {
                    let guidance = session.accessDenied ? nil : snapshot?.observedGuidance(at: session.now)
                    let end = latest.end
                    let recent = snapshot?.actuals.filter { $0.end > end.addingTimeInterval(-86_400) && $0.end <= end } ?? []
                    Text(guidance.map(CarbonObservedLabel.comparison) ?? "Last observation · " + CarbonObservedLabel.age(end, now: session.now))
                    CarbonIntensityTrend(intervals: recent, median: guidance?.median, end: end)
                    Text("Observed five-minute " + source.intensityUnit + " · gaps unavailable")
                } else {
                    Text(CarbonHistoricalLabel.period(latest, region: region))
                    Chart(snapshot?.actuals.sorted { $0.start < $1.start } ?? [], id: \.start) { interval in
                        RectangleMark(xStart: .value("Start", interval.start), xEnd: .value("End", interval.end),
                                      yStart: .value(source.intensityUnit, 0), yEnd: .value(source.intensityUnit, interval.gramsPerKWh))
                            .foregroundStyle(palette.accent)
                    }
                    .frame(height: 100)
                    Text("Published actuals · " + source.intensityUnit)
                }
                Text(source.basis).foregroundStyle(.secondary)
            } else {
                Text(session.fetching ? "Checking grid data…" : "Grid data unavailable").foregroundStyle(.secondary)
            }
        }
    }
}
