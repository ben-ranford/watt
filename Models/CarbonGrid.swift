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

    init(region: CarbonRegion, actuals: [CarbonIntensityInterval], forecasts: [CarbonIntensityInterval],
         forecastFetchedAt: Date?, fetchedAt: Date, actualFetchedAt: Date? = nil,
         retryAfter: TimeInterval? = nil) {
        self.region = region
        self.actuals = actuals
        self.forecasts = forecasts
        self.forecastFetchedAt = forecastFetchedAt
        self.fetchedAt = fetchedAt
        self.actualFetchedAt = actualFetchedAt
        self.retryAfter = retryAfter
    }

    var latestActualEnd: Date? { actuals.map(\.end).max() }

    func latestHistoricalActual(at now: Date) -> CarbonIntensityInterval? {
        let cutoff = now.addingTimeInterval(-Self.retention)
        return actuals.filter { $0.isValid && $0.end <= now && $0.end > cutoff }
            .max { $0.end < $1.end }
    }

    static let retention: TimeInterval = 30 * 86_400
    static let forecastFreshness: TimeInterval = 3_600

    func forecastIsFresh(at now: Date) -> Bool {
        guard region.supportsForecast, let forecastFetchedAt else { return false }
        let age = now.timeIntervalSince(forecastFetchedAt)
        return age >= 0 && age <= Self.forecastFreshness
    }

    func current(at now: Date) -> CarbonCurrentIntensity? {
        guard region.supportsForecast else { return nil }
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
        guard region.supportsForecast else { return .unsupported }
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
        rankedHours(at: now).contains { $0.contains(now) }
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
