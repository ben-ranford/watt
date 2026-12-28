import Foundation

protocol CarbonGridProvider: Sendable {
    func fetch(region: CarbonRegion, now: Date, cached: CarbonGridSnapshot?) async throws -> CarbonGridSnapshot
    func fetch(region: CarbonRegion, source: CarbonDataSource, now: Date,
               cached: CarbonGridSnapshot?) async throws -> CarbonGridSnapshot
}

extension CarbonGridProvider {
    func fetch(region: CarbonRegion, source: CarbonDataSource, now: Date,
               cached: CarbonGridSnapshot?) async throws -> CarbonGridSnapshot {
        guard source == region.defaultSource else { throw CarbonProviderError.unavailable }
        return try await fetch(region: region, now: now, cached: cached)
    }
}

enum CarbonProviderError: Error, Equatable, Sendable {
    case invalidData
    case unavailable
    case accessDenied
    case retryAfter(TimeInterval)
    case oversizedResponse
}

struct CarbonHTTPResponse: Sendable {
    let data: Data
    let status: Int
    let retryAfter: String?
}

protocol CarbonGridTransport: Sendable {
    func get(_ url: URL, limit: Int) async throws -> CarbonHTTPResponse
}

/// No cookies, credentials, redirect or persistent HTTP cache. Bound network work
/// before collecting the complete payload.
struct URLSessionCarbonGridTransport: CarbonGridTransport {
    func get(_ url: URL, limit: Int) async throws -> CarbonHTTPResponse {
        try Task.checkCancellation()
        guard ProductionCarbonGridProvider.allowedURL(url) else { throw CarbonProviderError.invalidData }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieStorage = nil
        configuration.urlCredentialStorage = nil
        configuration.urlCache = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        let session = URLSession(configuration: configuration, delegate: NoCarbonRedirects(), delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let (bytes, response) = try await session.bytes(from: url)
        guard let http = response as? HTTPURLResponse, http.url == url else {
            throw CarbonProviderError.invalidData
        }
        let retryAfter = http.value(forHTTPHeaderField: "Retry-After")
        guard http.statusCode == 200 else {
            bytes.task.cancel()
            return CarbonHTTPResponse(data: Data(), status: http.statusCode, retryAfter: retryAfter)
        }
        guard response.expectedContentLength <= limit else {
            bytes.task.cancel()
            throw CarbonProviderError.oversizedResponse
        }
        var data = Data()
        data.reserveCapacity(min(limit, max(0, Int(response.expectedContentLength))))
        for try await byte in bytes {
            if data.count == limit {
                bytes.task.cancel()
                throw CarbonProviderError.oversizedResponse
            }
            data.append(byte)
        }
        return CarbonHTTPResponse(data: data, status: http.statusCode, retryAfter: retryAfter)
    }
}

private final class NoCarbonRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(_ _: URLSession, task _: URLSessionTask, willPerformHTTPRedirection _: HTTPURLResponse,
                    newRequest _: URLRequest) async -> URLRequest? { nil }
}

struct ProductionCarbonGridProvider: CarbonGridProvider {
    static let aemoURL = AppLinks.aemoCSV
    static let responseLimit = 2 * 1024 * 1024
    private let transport: any CarbonGridTransport

    init(transport: any CarbonGridTransport = URLSessionCarbonGridTransport()) {
        self.transport = transport
    }

    static func allowedURL(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              url.fragment == nil, url.port == nil else { return false }
        if url.host == "api.openelectricity.org.au" { return allowedLiveURL(url) }
        guard url.query == nil else { return false }
        return url == aemoURL || (url.host == "api.carbonintensity.org.uk" &&
            url.pathComponents.count == 4 && url.pathComponents[1] == "intensity" &&
            parseISO(url.pathComponents[2]) != nil &&
            (url.pathComponents[3] == "fw48h" || parseISO(url.pathComponents[3]) != nil))
    }

    func fetch(region: CarbonRegion, now: Date, cached: CarbonGridSnapshot?) async throws -> CarbonGridSnapshot {
        try await fetch(region: region, source: region.defaultSource, now: now, cached: cached)
    }

    func fetch(region: CarbonRegion, source: CarbonDataSource, now: Date,
               cached: CarbonGridSnapshot?) async throws -> CarbonGridSnapshot {
        try Task.checkCancellation()
        guard source.supports(region), now.timeIntervalSince1970.isFinite else { throw CarbonProviderError.invalidData }
        let previous = cached.flatMap { $0.region == region && $0.source == source ? $0 : nil }
        if source == .openElectricity {
            return try await fetchLive(region: region, now: now, cached: previous)
        }
        if source == .neso {
            return try await fetchBritain(now: now, cached: previous)
        }
        let body = try await data(from: Self.aemoURL, now: now)
        let actuals = try Self.parseAEMO(body, region: region)
        return CarbonGridSnapshot(
            region: region,
            actuals: Self.mergeActuals(previous?.actuals ?? [], actuals, region: region, now: now),
            forecasts: [],
            forecastFetchedAt: nil,
            fetchedAt: now,
            metadata: .init(actualFetchedAt: now)
        )
    }

    static func liveRange(now: Date, cached: CarbonGridSnapshot?) -> (start: Date, end: Date, reconcile: Bool) {
        let end = CarbonDataSource.openElectricity.bucketStart(containing: now).addingTimeInterval(-300)
        let reconciliationAge = cached?.reconciliationFetchedAt.map { now.timeIntervalSince($0) }
        let actualAge = cached?.latestActualEnd.map { now.timeIntervalSince($0) }
        let useTail = reconciliationAge.map { $0 >= 0 && $0 < 86_400 } == true &&
            actualAge.map { $0 >= 0 && $0 <= 2 * 3_600 } == true
        return (end.addingTimeInterval(useTail ? -2 * 3_600 : -48 * 3_600), end, !useTail)
    }

    private static func liveDateFormatter() -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 36_000)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        formatter.isLenient = false
        return formatter
    }

    static func liveURL(region: CarbonRegion, start: Date, end: Date) -> URL {
        let formatter = liveDateFormatter()
        var components = URLComponents(url: AppLinks.openElectricityNetwork, resolvingAgainstBaseURL: false)!
        components.queryItems = [
            .init(name: "metrics", value: "energy"), .init(name: "metrics", value: "emissions"),
            .init(name: "interval", value: "5m"), .init(name: "network_region", value: region.rawValue),
            .init(name: "date_start", value: formatter.string(from: start)),
            .init(name: "date_end", value: formatter.string(from: end))
        ]
        return components.url!
    }

    private static func allowedLiveURL(_ url: URL) -> Bool {
        guard url.path == AppLinks.openElectricityNetwork.path,
              let query = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems,
              query.count == 6 else { return false }
        let grouped = Dictionary(grouping: query, by: \.name)
        let formatter = liveDateFormatter()
        func sole(_ key: String) -> String? {
            guard let items = grouped[key], items.count == 1 else { return nil }
            return items.first?.value
        }
        guard Set(grouped["metrics"]?.compactMap(\.value) ?? []) == ["energy", "emissions"],
              sole("interval") == "5m", let code = sole("network_region"),
              let region = CarbonRegion(rawValue: code), CarbonDataSource.openElectricity.supports(region),
              let from = sole("date_start"), let to = sole("date_end"),
              let start = formatter.date(from: from), let end = formatter.date(from: to),
              formatter.string(from: start) == from, formatter.string(from: end) == to,
              CarbonDataSource.openElectricity.bucketStart(containing: start) == start,
              CarbonDataSource.openElectricity.bucketStart(containing: end) == end else { return false }
        return [2 * 3_600.0, 48 * 3_600.0].contains(end.timeIntervalSince(start))
    }

    private func fetchLive(region: CarbonRegion, now: Date, cached: CarbonGridSnapshot?) async throws -> CarbonGridSnapshot {
        let range = Self.liveRange(now: now, cached: cached)
        let body = try await data(from: Self.liveURL(region: region, start: range.start, end: range.end), now: now)
        let observed = try Self.parseOpenElectricity(body, region: region, start: range.start, end: range.end)
        guard !observed.isEmpty else { throw CarbonProviderError.unavailable }
        // Replace the requested window, including gaps; retain only trustworthy older observations.
        let cutoff = range.end.addingTimeInterval(-48 * 3_600)
        let older = (cached?.actuals ?? []).filter { $0.start >= cutoff && $0.end <= range.start &&
            CarbonDataSource.openElectricity.validates($0) }
        let actuals = try Self.validated(older + observed, region: region, source: .openElectricity)
        return .init(
            region: region,
            actuals: actuals,
            forecasts: [],
            forecastFetchedAt: nil,
            fetchedAt: now,
            metadata: .init(actualFetchedAt: now, source: .openElectricity, reconciliationFetchedAt: range.reconcile ? now : cached?.reconciliationFetchedAt)
        )
    }

    private struct LiveResponse: Decodable {
        struct Series: Decodable {
            struct Result: Decodable {
                struct Columns: Decodable { let region: String }
                struct Point: Decodable {
                    let time: String
                    let value: Double?
                    init(from decoder: Decoder) throws {
                        var row = try decoder.unkeyedContainer()
                        guard row.count == 2 else { throw CarbonProviderError.invalidData }
                        time = try row.decode(String.self)
                        value = try row.decodeIfPresent(Double.self)
                        guard row.isAtEnd else { throw CarbonProviderError.invalidData }
                    }
                }
                let columns: Columns
                let data: [Point]
            }
            let networkCode: String
            private enum CodingKeys: String, CodingKey {
                case networkCode = "network_code"
                case metric, unit, interval, results
            }
            let metric: String
            let unit: String
            let interval: String
            let results: [Result]
        }
        let success: Bool
        let data: [Series]
    }

    static func parseOpenElectricity(_ data: Data, region: CarbonRegion, start: Date,
                                     end: Date) throws -> [CarbonIntensityInterval] {
        let response = try JSONDecoder().decode(LiveResponse.self, from: data)
        let source = CarbonDataSource.openElectricity
        guard response.success, source.supports(region), response.data.count == 2 else {
            throw CarbonProviderError.invalidData
        }
        var byMetric: [String: [Date: Double?]] = [:]
        let formatter = ISO8601DateFormatter()
        for series in response.data {
            guard series.networkCode == "NEM", series.interval == "5m", series.results.count == 1,
                  let result = series.results.first, result.columns.region == region.rawValue,
                  byMetric[series.metric] == nil,
                  (series.metric == "energy" && series.unit == "MWh") ||
                    (series.metric == "emissions" && series.unit == "t") else {
                throw CarbonProviderError.invalidData
            }
            var points: [Date: Double?] = [:]
            for point in result.data {
                guard let date = formatter.date(from: point.time), date >= start, date < end,
                      source.bucketStart(containing: date) == date,
                      point.value.map({ $0.isFinite && $0 >= 0 }) ?? true else { throw CarbonProviderError.invalidData }
                if let prior = points[date], prior != point.value { throw CarbonProviderError.invalidData }
                points.updateValue(point.value, forKey: date)
            }
            byMetric[series.metric] = points
        }
        guard let energy = byMetric["energy"], let emissions = byMetric["emissions"] else {
            throw CarbonProviderError.invalidData
        }
        var intervals: [CarbonIntensityInterval] = []
        for (date, value) in energy {
            guard let mwh = value, mwh > 0, let tonnes = emissions[date] ?? nil else { continue }
            let factor = tonnes / mwh * 1_000
            guard factor.isFinite else { throw CarbonProviderError.invalidData }
            intervals.append(.init(start: date, end: date.addingTimeInterval(source.bucketDuration), gramsPerKWh: factor))
        }
        return try validated(intervals, region: region, source: source)
    }

    // Request one recent or backfill chunk per cycle, independent of local
    // readings. The API limits dated ranges to 14 days. Rotate five 7-day chunks
    // on alternate half-hour slots; query today/yesterday on the remaining slots.
    static func historicalRange(now: Date) -> (start: Date, end: Date) {
        let slot = Int(floor(now.timeIntervalSince1970 / 1_800))
        if slot.isMultiple(of: 2) { return recentHistoricalRange(now: now) }
        return backfillRange(now: now)
    }

    private static func recentHistoricalRange(now: Date) -> (start: Date, end: Date) {
        let day = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 86_400) * 86_400)
        return (day.addingTimeInterval(-86_400), day.addingTimeInterval(86_400))
    }

    private static func backfillRange(now: Date) -> (start: Date, end: Date) {
        let slot = Int(floor(now.timeIntervalSince1970 / 1_800))
        let day = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 86_400) * 86_400)
        let index = ((slot / 2) % 5 + 5) % 5
        let end = day.addingTimeInterval(-Double(index * 7) * 86_400)
        let start = max(day.addingTimeInterval(-30 * 86_400), end.addingTimeInterval(-7 * 86_400))
        return (start, end)
    }

    private func fetchBritain(now: Date, cached: CarbonGridSnapshot?) async throws -> CarbonGridSnapshot {
        let region = CarbonRegion.greatBritain
        var actuals = cached?.actuals ?? []
        var forecasts = cached?.forecasts ?? []
        var forecastFetchedAt = cached?.forecastFetchedAt
        var actualFetchedAt = cached?.actualFetchedAt
        var succeeded = false
        var failure: Error?
        var retryAfter: TimeInterval?

        let hour = Date(timeIntervalSince1970: floor(now.timeIntervalSince1970 / 3_600) * 3_600)
        let from = hour.addingTimeInterval(-1_800)
        let forecastURL = Self.nesoURL(from: from, to: "fw48h")
        do {
            let parsed = try Self.parseNESO(try await data(from: forecastURL, now: now))
            let next = parsed.forecasts.filter { $0.start >= from && $0.end <= from.addingTimeInterval(48 * 3_600) }
            guard !next.isEmpty else { throw CarbonProviderError.unavailable }
            forecasts = next
            forecastFetchedAt = now
            if !parsed.actuals.isEmpty {
                actuals = Self.mergeActuals(actuals, parsed.actuals, region: region, now: now)
                actualFetchedAt = now
            }
            succeeded = true
        } catch {
            try Task.checkCancellation()
            failure = error
            if case CarbonProviderError.retryAfter(let seconds) = error { retryAfter = seconds }
        }

        // Respect server throttling across requests. Preserve partial success, but
        // never move the fetch time of a failed series.
        // On a cold cache, seek today's and yesterday's actuals before rotating
        // the backfill. If that feed is empty, attempt a single dated chunk so
        // a current-data outage does not prevent historical display.
        let ranges = actuals.isEmpty
            ? [Self.recentHistoricalRange(now: now), Self.backfillRange(now: now)]
            : [Self.historicalRange(now: now)]
        for range in ranges where retryAfter == nil {
            let url = Self.nesoURL(from: range.start, to: Self.iso(range.end))
            do {
                let parsed = try Self.parseNESO(try await data(from: url, now: now))
                let observed = parsed.actuals.filter { $0.start >= range.start && $0.end <= range.end }
                guard !observed.isEmpty else { throw CarbonProviderError.unavailable }
                actuals = Self.mergeActuals(actuals, observed, region: region, now: now)
                actualFetchedAt = now
                succeeded = true
                break
            } catch {
                try Task.checkCancellation()
                failure = error
                if case CarbonProviderError.retryAfter(let seconds) = error { retryAfter = seconds }
            }
        }
        guard succeeded else { throw failure ?? CarbonProviderError.unavailable }
        return CarbonGridSnapshot(
            region: region,
            actuals: actuals,
            forecasts: forecasts,
            forecastFetchedAt: forecastFetchedAt,
            fetchedAt: now,
            metadata: .init(actualFetchedAt: actualFetchedAt, retryAfter: retryAfter)
        )
    }

    private func data(from url: URL, now: Date) async throws -> Data {
        try Task.checkCancellation()
        let result = try await transport.get(url, limit: Self.responseLimit)
        guard result.status != 401 && result.status != 403 else { throw CarbonProviderError.accessDenied }
        guard result.status != 429 else {
            throw CarbonProviderError.retryAfter(Self.retryDelay(result.retryAfter, now: now))
        }
        guard result.status == 200, !result.data.isEmpty else { throw CarbonProviderError.unavailable }
        guard result.data.count <= Self.responseLimit else { throw CarbonProviderError.oversizedResponse }
        return result.data
    }

    static func retryDelay(_ value: String?, now: Date) -> TimeInterval {
        guard let value else { return 3_600 }
        if let delay = TimeInterval(value), delay.isFinite, delay >= 0 { return min(delay, 7 * 86_400) }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        if let date = formatter.date(from: value) {
            return min(max(0, date.timeIntervalSince(now)), 7 * 86_400)
        }
        return 3_600
    }

    static func nesoURL(from: Date, to: String) -> URL {
        URL(string: "https://api.carbonintensity.org.uk/intensity/\(iso(from))/\(to)")!
    }

    private static func iso(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm'Z'"
        return formatter.string(from: date)
    }

    private static func parseISO(_ text: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let value = formatter.date(from: text) { return value }
        let minuteFormatter = DateFormatter()
        minuteFormatter.locale = Locale(identifier: "en_US_POSIX")
        minuteFormatter.timeZone = TimeZone(secondsFromGMT: 0)
        minuteFormatter.dateFormat = "yyyy-MM-dd'T'HH:mm'Z'"
        minuteFormatter.isLenient = false
        return minuteFormatter.date(from: text)
    }

    private struct NESOResponse: Decodable {
        struct Record: Decodable {
            struct Intensity: Decodable {
                let actual: Double?
                let forecast: Double?
            }
            let from: String
            let to: String
            let intensity: Intensity?
        }
        let data: [Record]
    }

    static func parseNESO(_ data: Data) throws -> (actuals: [CarbonIntensityInterval], forecasts: [CarbonIntensityInterval]) {
        let response = try JSONDecoder().decode(NESOResponse.self, from: data)
        var actuals: [CarbonIntensityInterval] = []
        var forecasts: [CarbonIntensityInterval] = []
        for row in response.data {
            guard let start = parseISO(row.from), let end = parseISO(row.to),
                  end == start.addingTimeInterval(1_800),
                  CarbonRegion.greatBritain.bucketStart(containing: start) == start else {
                throw CarbonProviderError.invalidData
            }
            if let value = row.intensity?.actual {
                actuals.append(CarbonIntensityInterval(start: start, end: end, gramsPerKWh: value))
            }
            if let value = row.intensity?.forecast {
                forecasts.append(CarbonIntensityInterval(start: start, end: end, gramsPerKWh: value))
            }
        }
        return (try validated(actuals, region: .greatBritain), try validated(forecasts, region: .greatBritain))
    }

    static func parseAEMO(_ data: Data, region: CarbonRegion) throws -> [CarbonIntensityInterval] {
        guard !region.supportsForecast, let text = String(data: data, encoding: .utf8) else {
            throw CarbonProviderError.invalidData
        }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = region.timeZone
        formatter.dateFormat = "yyyy/MM/dd HH:mm:ss"
        formatter.isLenient = false
        var indices: (date: Int, region: Int, intensity: Int)?
        var intervals: [CarbonIntensityInterval] = []
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = try csvFields(String(line))
            guard fields.count >= 4, fields[1] == "CO2EII", fields[2] == "PUBLISHING" else { continue }
            if fields[0] == "I" {
                guard let date = fields.firstIndex(of: "SETTLEMENTDATE"),
                      let region = fields.firstIndex(of: "REGIONID"),
                      let intensity = fields.firstIndex(of: "CO2E_INTENSITY_INDEX") else {
                    throw CarbonProviderError.invalidData
                }
                indices = (date, region, intensity)
            } else if fields[0] == "D" {
                guard let indices, fields.count > max(indices.date, indices.region, indices.intensity) else {
                    throw CarbonProviderError.invalidData
                }
                guard fields[indices.region] == region.rawValue else { continue }
                guard !fields[indices.intensity].isEmpty else { continue }
                guard let start = formatter.date(from: fields[indices.date]),
                      let factor = Double(fields[indices.intensity]) else { throw CarbonProviderError.invalidData }
                intervals.append(CarbonIntensityInterval(start: start, end: start.addingTimeInterval(86_400),
                                                         gramsPerKWh: factor * 1_000))
            }
        }
        guard !intervals.isEmpty else { throw CarbonProviderError.unavailable }
        return try validated(intervals, region: region)
    }

    private static func csvFields(_ line: String) throws -> [String] {
        var fields: [String] = []
        var field = ""
        var quoted = false
        var iterator = line.makeIterator()
        while let character = iterator.next() {
            if character == "\"" { quoted.toggle() }
            else if character == "," && !quoted {
                fields.append(field)
                field = ""
            } else { field.append(character) }
        }
        guard !quoted else { throw CarbonProviderError.invalidData }
        fields.append(field)
        return fields
    }

    static func validated(_ intervals: [CarbonIntensityInterval], region: CarbonRegion,
                          source: CarbonDataSource? = nil) throws -> [CarbonIntensityInterval] {
        let source = source ?? region.defaultSource
        guard source.supports(region) else { throw CarbonProviderError.invalidData }
        var result: [CarbonIntensityInterval] = []
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            guard source.validates(interval) else {
                throw CarbonProviderError.invalidData
            }
            if let previous = result.last, previous.end > interval.start {
                guard previous == interval else { throw CarbonProviderError.invalidData }
                continue
            }
            result.append(interval)
        }
        return result
    }

    private static func mergeActuals(_ old: [CarbonIntensityInterval], _ new: [CarbonIntensityInterval],
                                     region: CarbonRegion, now: Date) -> [CarbonIntensityInterval] {
        var byStart: [Date: CarbonIntensityInterval] = [:]
        let cutoff = now.addingTimeInterval(-CarbonGridSnapshot.retention)
        for interval in old + new where interval.isValid && interval.end > cutoff && interval.start <= now &&
            region.bucketStart(containing: interval.start) == interval.start &&
            interval.end == interval.start.addingTimeInterval(region.bucketDuration) {
            byStart[interval.start] = interval
        }
        return byStart.values.sorted { $0.start < $1.start }
    }
}
