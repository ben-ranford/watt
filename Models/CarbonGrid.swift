import Foundation

/// Only grids with a documented, account-free data source are selectable.
enum CarbonRegion: String, CaseIterable, Codable, Identifiable, Sendable {
    case greatBritain = "GB"
    case nsw = "NSW1"
    case qld = "QLD1"
    case vic = "VIC1"
    case sa = "SA1"
    case tas = "TAS1"

    var id: String { rawValue }
    var displayName: String {
        switch self {
        case .greatBritain: "Great Britain"
        case .nsw: "NSW / ACT"
        case .qld: "Queensland"
        case .vic: "Victoria"
        case .sa: "South Australia"
        case .tas: "Tasmania"
        }
    }
    var defaultSource: CarbonDataSource { self == .greatBritain ? .neso : .aemo }
    var supportsForecast: Bool { self == .greatBritain }
    var providerName: String { supportsForecast ? "NESO" : "AEMO" }
    var massUnit: String { supportsForecast ? "gCO₂" : "gCO₂e" }
    var intensityUnit: String { "\(massUnit)/kWh" }
    var basis: String {
        supportsForecast ? "National grid operational CO₂ · CC BY 4.0"
            : "Sent-out generation · direct + fugitive emissions"
    }
    var timeZone: TimeZone {
        // NEM settlement days are fixed AEST, even in daylight-saving states.
        supportsForecast ? TimeZone(identifier: "Europe/London")! : TimeZone(secondsFromGMT: 36_000)!
    }
    var bucketDuration: TimeInterval { supportsForecast ? 1_800 : 86_400 }
    var refreshInterval: TimeInterval { supportsForecast ? 1_800 : 86_400 }
    func bucketStart(containing date: Date) -> Date {
        let offset: TimeInterval = supportsForecast ? 0 : 36_000
        return Date(timeIntervalSince1970: floor((date.timeIntervalSince1970 + offset) / bucketDuration)
                    * bucketDuration - offset)
    }
}

/// Provider and measurement methodology together define the meaning of a factor.
enum CarbonDataSource: String, Codable, CaseIterable, Sendable, Identifiable {
    case neso, aemo, openElectricity

    var id: String { rawValue }
    static func legacyDefault(for region: CarbonRegion) -> Self { region.defaultSource }
    func supports(_ region: CarbonRegion) -> Bool {
        self == .neso ? region == .greatBritain : region != .greatBritain
    }
    var supportsForecast: Bool { self == .neso }
    var providerName: String {
        switch self {
        case .neso: "NESO"
        case .aemo: "AEMO"
        case .openElectricity: "Open Electricity"
        }
    }
    var massUnit: String { self == .aemo ? "gCO₂e" : "gCO₂" }
    var intensityUnit: String { "\(massUnit)/kWh" }
    var basis: String {
        switch self {
        case .neso: CarbonRegion.greatBritain.basis
        case .aemo: CarbonRegion.nsw.basis
        case .openElectricity: "Local generation · operational CO₂ · CC BY-NC 4.0"
        }
    }
    var bucketDuration: TimeInterval {
        switch self {
        case .neso: 1_800
        case .aemo: 86_400
        case .openElectricity: 300
        }
    }
    var refreshInterval: TimeInterval { self == .openElectricity ? 900 : bucketDuration }
    var retention: TimeInterval { self == .openElectricity ? 48 * 3_600 : CarbonGridSnapshot.retention }
    func bucketStart(containing date: Date) -> Date {
        let offset: TimeInterval = self == .aemo ? 36_000 : 0
        return Date(timeIntervalSince1970: floor((date.timeIntervalSince1970 + offset) / bucketDuration)
                    * bucketDuration - offset)
    }
    func validates(_ interval: CarbonIntensityInterval) -> Bool {
        interval.isValid && bucketStart(containing: interval.start) == interval.start &&
            interval.end == interval.start.addingTimeInterval(bucketDuration)
    }
}

struct CarbonObservedGuidance: Equatable, Sendable {
    let interval: CarbonIntensityInterval
    let median: Double?
    let lowerQuartile: Double?
    let percentageChange: Double?
    let isLowerCarbonWindow: Bool
    let trend: [CarbonIntensityInterval]
}

/// The provider's half-open settlement interval. The region determines the mass unit.
struct CarbonIntensityInterval: Codable, Equatable, Sendable {
    let start: Date
    let end: Date
    let gramsPerKWh: Double

    var isValid: Bool {
        start.timeIntervalSince1970.isFinite && end.timeIntervalSince1970.isFinite &&
            start < end && gramsPerKWh.isFinite && gramsPerKWh >= 0
    }
    func contains(_ date: Date) -> Bool { start <= date && date < end }
}

struct CarbonCurrentIntensity: Equatable, Sendable {
    let interval: CarbonIntensityInterval
    let isForecast: Bool
}

struct CarbonForecastHour: Equatable, Identifiable, Sendable {
    let start: Date
    let end: Date
    let gramsPerKWh: Double
    var id: Date { start }
    func contains(_ date: Date) -> Bool { start <= date && date < end }
}

enum CarbonForecastAvailability: Equatable, Sendable {
    case unsupported, stale, insufficient, flat, available
}

struct CarbonGridSnapshot: Codable, Equatable, Sendable {
    let region: CarbonRegion
    let actuals: [CarbonIntensityInterval]
    let forecasts: [CarbonIntensityInterval]
    let forecastFetchedAt: Date?
    let fetchedAt: Date
    let actualFetchedAt: Date?
    let retryAfter: TimeInterval?
    private let storedSource: CarbonDataSource?
    var source: CarbonDataSource { storedSource ?? region.defaultSource }
    let reconciliationFetchedAt: Date?

    struct FetchMetadata {
        var actualFetchedAt: Date? = nil
        var retryAfter: TimeInterval? = nil
        var source: CarbonDataSource? = nil
        var reconciliationFetchedAt: Date? = nil
    }

    init(region: CarbonRegion, actuals: [CarbonIntensityInterval], forecasts: [CarbonIntensityInterval],
         forecastFetchedAt: Date?, fetchedAt: Date, metadata: FetchMetadata = .init()) {
        self.region = region
        self.actuals = actuals
        self.forecasts = forecasts
        self.forecastFetchedAt = forecastFetchedAt
        self.fetchedAt = fetchedAt
        self.actualFetchedAt = metadata.actualFetchedAt
        self.retryAfter = metadata.retryAfter
        self.storedSource = metadata.source
        self.reconciliationFetchedAt = metadata.reconciliationFetchedAt
    }

    private enum CodingKeys: String, CodingKey {
        case region, actuals, forecasts, forecastFetchedAt, fetchedAt, actualFetchedAt, retryAfter
        case storedSource = "source"
        case reconciliationFetchedAt
    }

    static let observedFreshness: TimeInterval = 20 * 60

    func observedGuidance(at now: Date) -> CarbonObservedGuidance? {
        guard source == .openElectricity, source.supports(region),
              let latest = latestHistoricalActual(at: now), source.validates(latest),
              now.timeIntervalSince(latest.end) <= Self.observedFreshness else { return nil }
        let start = latest.start.addingTimeInterval(-86_400)
        let intervals = actuals.filter { source.validates($0) && $0.start >= start && $0.end <= latest.start }
        let trend = (intervals + [latest]).sorted { $0.start < $1.start }
        var counts = Array(repeating: 0, count: 24)
        var unique: [Date: CarbonIntensityInterval] = [:]
        var conflict = false
        for interval in intervals {
            if let prior = unique[interval.start] {
                conflict = conflict || prior != interval
                continue
            }
            unique[interval.start] = interval
            counts[Int(interval.start.timeIntervalSince(start) / 3_600)] += 1
        }
        guard !conflict, unique.count >= 260, counts.allSatisfy({ $0 >= 8 }) else {
            return .init(interval: latest, median: nil, lowerQuartile: nil, percentageChange: nil,
                         isLowerCarbonWindow: false, trend: trend)
        }
        let values = unique.values.map(\.gramsPerKWh).sorted()
        // Linear interpolation at rank (n - 1) × p, including even-sample medians.
        func quantile(_ p: Double) -> Double {
            let rank = Double(values.count - 1) * p
            let lower = Int(rank.rounded(.down))
            let upper = Int(rank.rounded(.up))
            return values[lower] + (values[upper] - values[lower]) * (rank - Double(lower))
        }
        let median = quantile(0.5)
        let lower = quantile(0.25)
        let percent = median > 0 ? (latest.gramsPerKWh / median - 1) * 100 : nil
        let low = median > 0 && values.first != values.last && latest.gramsPerKWh < median && latest.gramsPerKWh <= lower
        return .init(interval: latest, median: median, lowerQuartile: lower,
                     percentageChange: percent.flatMap { $0.isFinite ? $0 : nil },
                     isLowerCarbonWindow: low, trend: trend)
    }

    var latestActualEnd: Date? { actuals.map(\.end).max() }

    func latestHistoricalActual(at now: Date) -> CarbonIntensityInterval? {
        let cutoff = now.addingTimeInterval(-source.retention)
        return actuals.filter { $0.isValid && $0.end <= now && $0.end > cutoff }
            .max { $0.end < $1.end }
    }

    static let retention: TimeInterval = 30 * 86_400
    static let forecastFreshness: TimeInterval = 3_600

    func forecastIsFresh(at now: Date) -> Bool {
        guard source.supportsForecast, let forecastFetchedAt else { return false }
        let age = now.timeIntervalSince(forecastFetchedAt)
        return age >= 0 && age <= Self.forecastFreshness
    }

    func current(at now: Date) -> CarbonCurrentIntensity? {
        if source == .openElectricity {
            return observedGuidance(at: now).map { .init(interval: $0.interval, isForecast: false) }
        }
        guard source.supportsForecast else { return nil }
        if let actual = actuals.first(where: { $0.isValid && $0.contains(now) }) {
            return CarbonCurrentIntensity(interval: actual, isForecast: false)
        }
        guard forecastIsFresh(at: now),
              let forecast = forecasts.first(where: { $0.isValid && $0.contains(now) }) else { return nil }
        return CarbonCurrentIntensity(interval: forecast, isForecast: true)
    }

    func rankedHours(at now: Date) -> [CarbonForecastHour] {
        let hours = completeHours(at: now)
        guard hours.count >= 12, let first = hours.first,
              hours.contains(where: { $0.gramsPerKWh != first.gramsPerKWh }) else { return [] }
        return Array(hours.sorted {
            if $0.gramsPerKWh == $1.gramsPerKWh { return $0.start < $1.start }
            return $0.gramsPerKWh < $1.gramsPerKWh
        }.prefix(3))
    }

    func forecastAvailability(at now: Date) -> CarbonForecastAvailability {
        guard source.supportsForecast else { return .unsupported }
        guard forecastIsFresh(at: now) else { return .stale }
        let hours = completeHours(at: now)
        guard hours.count >= 12, let first = hours.first else { return .insufficient }
        return hours.contains(where: { $0.gramsPerKWh != first.gramsPerKWh }) ? .available : .flat
    }

    private func completeHours(at now: Date) -> [CarbonForecastHour] {
        guard forecastIsFresh(at: now), now.timeIntervalSince1970.isFinite else { return [] }
        // GB's local hours share UTC boundaries, including the repeated autumn hour.
        // Absolute elapsed hours keep repeated local-hour labels unambiguous.
        let start = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 3_600) * 3_600)
        return (0..<24).compactMap { offset -> CarbonForecastHour? in
            let from = start.addingTimeInterval(Double(offset) * 3_600)
            let to = from.addingTimeInterval(3_600)
            guard let mean = forecastMean(from: from, to: to) else { return nil }
            return CarbonForecastHour(start: from, end: to, gramsPerKWh: mean)
        }
    }

    func isLowerCarbonWindow(at now: Date) -> Bool {
        if source == .openElectricity { return observedGuidance(at: now)?.isLowerCarbonWindow == true }
        return rankedHours(at: now).contains { $0.contains(now) }
    }

    private func forecastMean(from: Date, to: Date) -> Double? {
        let intervals = forecasts.filter { $0.end > from && $0.start < to }
            .sorted { $0.start < $1.start }
        var cursor = from
        var weighted = 0.0
        for interval in intervals {
            guard interval.isValid else { return nil }
            let start = max(from, interval.start)
            let end = min(to, interval.end)
            // Both overlaps and gaps invalidate comparison.
            guard start == cursor, end > start else { return nil }
            weighted += interval.gramsPerKWh * end.timeIntervalSince(start) / 3_600
            cursor = end
        }
        return cursor == to && weighted.isFinite ? weighted : nil
    }
}
