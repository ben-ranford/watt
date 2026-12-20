import SwiftUI
import Charts

struct CarbonSettingsView: View {
    @ObservedObject var session: CarbonSession
    @State private var setup = false
    @State private var delete = false
    @State private var failed = false
    @Environment(\.wattTheme) private var theme

    var body: some View {
        Section("Carbon-aware Use") {
            toggle("Carbon-aware use", value: Binding(get: { session.enabled }, set: { enabled in
                if enabled { setup = true }
                else { failed = !session.disable() }
            }))
            if session.enabled, let region = session.region {
                VStack(alignment: .leading, spacing: 4) {
                    regionPicker(region)
                    HStack {
                        Text(region.carbonCapability).font(.caption).foregroundStyle(.secondary)
                        Spacer()
                        if theme == .platinum {
                            PlatinumPushButton(title: "Find My Region…") { setup = true }
                        } else {
                            Button("Find My Region…") { setup = true }.controlSize(.small)
                        }
                    }
                }
                VStack(alignment: .leading, spacing: 4) {
                    toggle("Record estimated carbon impact", value: Binding(get: { session.historyEnabled }, set: { failed = !session.setHistoryEnabled($0) }))
                    Text("Local AC charger energy only · 30-day retention").font(.caption).foregroundStyle(.secondary)
                }
            } else {
                HStack {
                    Text("Look up regional grid intensity and show lower-carbon hours where forecasts are available.").foregroundStyle(.secondary)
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
        .confirmationDialog("Clear carbon history?", isPresented: $delete, titleVisibility: .visible) {
            Button("Clear History", role: .destructive) { failed = !session.clearHistory() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This removes all saved carbon estimates and pending energy history on this Mac. New history can still be recorded while enabled.")
        }

        if session.enabled, let region = session.region {
            Section("Grid data") {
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
            .wattThemedFont(.body, role: .application)
        }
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
    @State private var carbon = false
    @State private var powerWindow = PowerHistoryWindow.hours
    var body: some View {
        if session.enabled || session.hasHistory {
            Picker("Metric", selection: $carbon) {
                Text("Power (W)").tag(false)
                Text("Carbon impact").tag(true)
            }.pickerStyle(.segmented)
        }
        if carbon && (session.enabled || session.hasHistory) {
            CarbonHistoryChartView(session: session)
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

struct CarbonHistoryChartView: View {
    @ObservedObject var session: CarbonSession
    @Environment(\.wattPalette) private var palette
    @State private var days: Int
    init(session: CarbonSession) {
        self.session = session
        _days = State(initialValue: session.region?.supportsForecast == false ? 30 : 7)
    }

    private struct Day: Identifiable {
        let id: Date
        let end: Date
        let grams: Double
    }

    private func windowStart(region: CarbonRegion) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = region.timeZone
        let today = calendar.startOfDay(for: session.now)
        return calendar.date(byAdding: .day, value: 1 - days, to: today) ?? today
    }

    private func dayLabel(_ date: Date, region: CarbonRegion) -> String {
        let formatter = DateFormatter()
        formatter.timeZone = region.timeZone
        formatter.dateFormat = "d MMM"
        return formatter.string(from: date)
    }

    private func dayPoints(_ buckets: [CarbonEnergyBucket], region: CarbonRegion) -> [Day] {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = region.timeZone
        let grouped = Dictionary(grouping: buckets) { calendar.startOfDay(for: $0.start) }
        return grouped.compactMap { day, samples in
            guard let end = calendar.date(byAdding: .day, value: 1, to: day) else { return nil }
            let grams = samples.compactMap(\.estimatedGrams).reduce(0, +)
            return Day(id: day, end: end, grams: grams)
        }.sorted { $0.id < $1.id }
    }

    var body: some View {
        Picker("Range", selection: $days) {
            Text("7 days").tag(7)
            Text("30 days").tag(30)
        }
        if let region = session.region ?? session.historyBuckets.first?.region {
            let start = windowStart(region: region)
            let buckets = session.historyBuckets.filter { $0.region == region && $0.start >= start }
            let matched = buckets.filter { $0.estimatedGrams != nil }
            if matched.isEmpty {
                if !buckets.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        let energy = buckets.map(\.wattHours).reduce(0, +)
                        Text("\(energy.formatted(.number.precision(.fractionLength(1)))) Wh recorded")
                            .font(.title2.bold())
                        Text(session.historyEnabled ? "Waiting for published grid intensity" : "Recorded energy has no matching grid intensity")
                            .font(.headline)
                        Text("No carbon estimate yet").foregroundStyle(.secondary)
                    }
                    .frame(minHeight: 90, alignment: .leading)
                } else {
                    Text("No carbon estimates yet").font(.headline)
                    Text(emptyHistoryMessage)
                        .foregroundStyle(.secondary).frame(minHeight: 90)
                }
            } else {
                let total = matched.compactMap(\.estimatedGrams).reduce(0, +)
                let coverage = buckets.map(\.coveredSeconds).reduce(0, +)
                let matchedTime = matched.map(\.coveredSeconds).reduce(0, +)
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("\(total.formatted(.number.precision(.fractionLength(1)))) \(region.massUnit)").font(.title2.bold())
                        Spacer()
                        Text("Estimated · matched intervals only").font(.caption).foregroundStyle(.secondary)
                    }
                    Chart(dayPoints(matched, region: region)) { day in
                        RectangleMark(xStart: .value("Start", day.id),
                                      xEnd: .value("End", day.end),
                                      yStart: .value(region.massUnit, 0),
                                      yEnd: .value(region.massUnit, day.grams))
                            .foregroundStyle(palette.accent)
                    }
                    .chartXScale(domain: start...session.now)
                    .chartXAxis {
                        AxisMarks(values: .automatic(desiredCount: 5)) { value in
                            AxisGridLine()
                            AxisTick()
                            AxisValueLabel {
                                if let date = value.as(Date.self) { Text(dayLabel(date, region: region)) }
                            }
                        }
                    }
                    .frame(height: 100)
                    Text("Coverage: \((coverage > 0 ? matchedTime / coverage : 0).formatted(.percent.precision(.fractionLength(0)))) of measured AC time matched · gaps are unestimated.")
                    Text("\(region.providerName) · \(region.basis)")
                    Text("Daily \(region.massUnit) · \(region.supportsForecast ? region.timeZone.identifier : "AEST")")
                }
                .font(.caption)
                .foregroundStyle(WattColors.primaryLabel)

            }
        } else {
            Text("No carbon estimates yet").foregroundStyle(.secondary)
            Text(emptyHistoryMessage).foregroundStyle(.secondary)
        }
    }

    private var emptyHistoryMessage: String {
        if !session.enabled { return "Carbon-aware use is off. Saved estimates remain on this Mac until cleared or expired." }
        if !session.historyEnabled { return "Turn on Record estimated carbon impact to collect new AC charger energy." }
        return "Watt? will match new AC charger energy with published intensity. Delayed data may take several days."
    }
}
