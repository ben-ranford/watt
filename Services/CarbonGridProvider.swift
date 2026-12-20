import Foundation

protocol CarbonGridProvider: Sendable {
    func fetch(region: CarbonRegion, now: Date, cached: CarbonGridSnapshot?) async throws -> CarbonGridSnapshot
}

enum CarbonProviderError: Error, Equatable, Sendable {
    case invalidData
    case unavailable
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
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest) async -> URLRequest? { nil }
}

struct ProductionCarbonGridProvider: CarbonGridProvider {
    static let aemoURL = URL(string: "https://www.nemweb.com.au/Reports/Current/CDEII/CO2EII_SUMMARY_RESULTS.CSV")!
    static let responseLimit = 2 * 1024 * 1024
    private let transport: any CarbonGridTransport

    init(transport: any CarbonGridTransport = URLSessionCarbonGridTransport()) {
        self.transport = transport
    }

    static func allowedURL(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil,
              url.query == nil, url.fragment == nil, url.port == nil else { return false }
        return url == aemoURL || (url.host == "api.carbonintensity.org.uk" &&
            url.pathComponents.count == 4 && url.pathComponents[1] == "intensity" &&
            parseISO(url.pathComponents[2]) != nil &&
            (url.pathComponents[3] == "fw48h" || parseISO(url.pathComponents[3]) != nil))
    }

    func fetch(region: CarbonRegion, now: Date, cached: CarbonGridSnapshot?) async throws -> CarbonGridSnapshot {
        let previous = cached.flatMap { $0.region == region ? $0 : nil }
        if region.supportsForecast {
            return try await fetchBritain(now: now, cached: previous)
        }
        let body = try await data(from: Self.aemoURL, now: now)
        let actuals = try Self.parseAEMO(body, region: region)
        return CarbonGridSnapshot(region: region,
                                  actuals: Self.mergeActuals(previous?.actuals ?? [], actuals, region: region, now: now),
                                  forecasts: [], forecastFetchedAt: nil, fetchedAt: now, actualFetchedAt: now)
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
        return CarbonGridSnapshot(region: region, actuals: actuals, forecasts: forecasts,
                                  forecastFetchedAt: forecastFetchedAt, fetchedAt: now,
                                  actualFetchedAt: actualFetchedAt, retryAfter: retryAfter)
    }

    private func data(from url: URL, now: Date) async throws -> Data {
        let result = try await transport.get(url, limit: Self.responseLimit)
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

    static func validated(_ intervals: [CarbonIntensityInterval], region: CarbonRegion) throws -> [CarbonIntensityInterval] {
        var result: [CarbonIntensityInterval] = []
        for interval in intervals.sorted(by: { $0.start < $1.start }) {
            guard interval.isValid, region.bucketStart(containing: interval.start) == interval.start,
                  interval.end == interval.start.addingTimeInterval(region.bucketDuration) else {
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
