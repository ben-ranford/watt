import Foundation
import XCTest
@testable import Watt

@MainActor
final class CarbonGridTests: XCTestCase {
    private func date(_ value: String) -> Date { ISO8601DateFormatter().date(from: value)! }
    private func hours(at start: Date, count: Int = 24, flat: Bool = false) -> [CarbonIntensityInterval] {
        (0..<(count * 2)).map { index in
            let from = start.addingTimeInterval(Double(index) * 1_800)
            return .init(start: from, end: from.addingTimeInterval(1_800),
                         gramsPerKWh: flat ? 42 : Double(index + 1))
        }
    }
    private func snapshot(at start: Date, forecasts: [CarbonIntensityInterval]) -> CarbonGridSnapshot {
        .init(region: .greatBritain, actuals: [], forecasts: forecasts,
              forecastFetchedAt: start, fetchedAt: start)
    }

    func testAEMOHeaderUnitsRegionAndFixedSettlementDate() throws {
        let csv = """
        C,SETP.WORLD,CO2EII_RESULTS_SUMMARY,AEMO,PUBLIC,2026/12/16,09:20:45
        I,CO2EII,PUBLISHING,1,CONTRACTYEAR,WEEKNO,SETTLEMENTDATE,REGIONID,TOTAL_SENT_OUT_ENERGY,TOTAL_EMISSIONS,CO2E_INTENSITY_INDEX
        D,CO2EII,PUBLISHING,1,2026,50,"2026/12/12 00:00:00",NSW1,182980.95189174,104509.06097805,0.571100
        D,CO2EII,PUBLISHING,1,2026,50,"2026/12/12 00:00:00",QLD1,182980.95,104509.06,0.6
        D,CO2EII,PUBLISHING,1,2026,50,"2026/12/13 00:00:00",NSW1,1,0,0
        """
        let series = try ProductionCarbonGridProvider.parseAEMO(Data(csv.utf8), region: .nsw)
        XCTAssertEqual(series.count, 2)
        XCTAssertEqual(series[0].gramsPerKWh, 571.1, accuracy: 1e-9)
        XCTAssertEqual(series[0].start, date("2026-12-11T14:00:00Z"))
        XCTAssertEqual(series[0].end.timeIntervalSince(series[0].start), 86_400)
        XCTAssertEqual(series[1].gramsPerKWh, 0)
        XCTAssertEqual(CarbonRegion.nsw.bucketStart(containing: date("2026-01-03T20:00:00Z")), date("2026-01-03T14:00:00Z"))
        XCTAssertFalse(CarbonRegion.nsw.supportsForecast)
        XCTAssertEqual(CarbonRegion.nsw.intensityUnit, "gCO₂e/kWh")
    }

    func testNESOActualNullZeroAndDuplicateConflict() throws {
        let json = """
        {"data":[
          {"from":"2025-01-01T00:00Z","to":"2025-01-01T00:30Z","intensity":{"forecast":49,"actual":55,"index":"low"}},
          {"from":"2025-01-01T00:30Z","to":"2025-01-01T01:00Z","intensity":{"forecast":52,"actual":null}},
          {"from":"2025-01-01T01:00Z","to":"2025-01-01T01:30Z","intensity":{"forecast":0,"actual":0}},
          {"from":"2025-01-01T00:00Z","to":"2025-01-01T00:30Z","intensity":{"forecast":49,"actual":55}}
        ]}
        """
        let parsed = try ProductionCarbonGridProvider.parseNESO(Data(json.utf8))
        XCTAssertEqual(parsed.actuals.map(\.gramsPerKWh), [55, 0])
        XCTAssertEqual(parsed.forecasts.map(\.gramsPerKWh), [49, 52, 0])
        XCTAssertThrowsError(try ProductionCarbonGridProvider.parseNESO(Data(json.replacingOccurrences(of: "\"actual\":55}}", with: "\"actual\":56}}").utf8)))
        XCTAssertThrowsError(try ProductionCarbonGridProvider.parseNESO(Data(json.replacingOccurrences(of: "\"forecast\":52", with: "\"forecast\":-1").utf8)))
        XCTAssertEqual(CarbonRegion.greatBritain.intensityUnit, "gCO₂/kWh")
    }

    func testForecastCompletenessFreshnessAndElapsedHalfHour() {
        let start = date("2025-01-01T00:00:00Z")
        let now = start.addingTimeInterval(2_500)
        let full = snapshot(at: start, forecasts: hours(at: start, count: 12))
        XCTAssertEqual(full.rankedHours(at: now).map(\.gramsPerKWh), [1.5, 3.5, 5.5])
        XCTAssertTrue(full.isLowerCarbonWindow(at: now))
        XCTAssertEqual(full.forecastAvailability(at: now), .available)
        let short = snapshot(at: start, forecasts: hours(at: start, count: 11))
        XCTAssertEqual(short.forecastAvailability(at: now), .insufficient)
        let missingHalf = snapshot(at: start, forecasts: Array(hours(at: start, count: 13).dropFirst()))
        XCTAssertFalse(missingHalf.isLowerCarbonWindow(at: now))
        XCTAssertEqual(missingHalf.rankedHours(at: now).count, 3)
        XCTAssertEqual(full.rankedHours(at: start.addingTimeInterval(3_601)), [])
        XCTAssertFalse(full.isLowerCarbonWindow(at: start.addingTimeInterval(3_601)))
        XCTAssertEqual(snapshot(at: start, forecasts: hours(at: start, flat: true)).forecastAvailability(at: now), .flat)
    }

    func testLondonRepeatedAndSkippedHoursAreAbsolute() {
        for start in [date("2025-03-30T00:00:00Z"), date("2025-10-26T00:00:00Z")] {
            let model = snapshot(at: start, forecasts: hours(at: start))
            XCTAssertEqual(model.rankedHours(at: start).map(\.start), [start, start.addingTimeInterval(3_600), start.addingTimeInterval(7_200)])
            XCTAssertTrue(model.isLowerCarbonWindow(at: start))
        }
    }

    func testTransportRequestsBoundedAndPartialSuccess() async throws {
        let now = date("2025-01-01T00:45:00Z")
        let json = """
        {"data":[{"from":"2025-01-01T00:00Z","to":"2025-01-01T00:30Z","intensity":{"forecast":49,"actual":null}}]}
        """
        let recorder = CarbonTestTransport(responses: [
            .init(data: Data(json.utf8), status: 200, retryAfter: nil),
            .init(data: Data(), status: 429, retryAfter: "7200")
        ])
        let provider = ProductionCarbonGridProvider(transport: recorder)
        let result = try await provider.fetch(region: .greatBritain, now: now, cached: nil)
        XCTAssertEqual(result.forecastFetchedAt, now)
        XCTAssertNil(result.actualFetchedAt)
        XCTAssertEqual(result.retryAfter, 7_200)
        XCTAssertTrue(result.actuals.isEmpty)
        let urls = await recorder.urls
        XCTAssertEqual(urls.count, 2)
        XCTAssertEqual(urls[0].path, "/intensity/2024-12-31T23:30Z/fw48h")
        XCTAssertTrue(urls.allSatisfy { ProductionCarbonGridProvider.allowedURL($0) })
        for index in 0..<48 {
            let time = now.addingTimeInterval(Double(index) * 1_800)
            let range = ProductionCarbonGridProvider.historicalRange(now: time)
            XCTAssertLessThanOrEqual(range.end.timeIntervalSince(range.start), 14 * 86_400)
            XCTAssertEqual(range.start.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400), 0)
        }
        XCTAssertFalse(ProductionCarbonGridProvider.allowedURL(URL(string: "https://api.carbonintensity.org.uk/other")!))
        XCTAssertFalse(ProductionCarbonGridProvider.allowedURL(URL(string: "https://evil.example/intensity/2024-12-31T23:30Z/fw48h")!))
    }

    func testColdBritainFetchPrioritizesRecentActualsThenBackfillsOnEmptyFeed() async throws {
        // This half-hour is ordinarily assigned an older dated chunk.
        let now = date("2025-01-01T00:45:00Z")
        let recent = Data("""
        {"data":[{"from":"2025-01-01T00:00Z","to":"2025-01-01T00:30Z","intensity":{"actual":55}}]}
        """.utf8)
        let empty = CarbonHTTPResponse(data: Data("{\"data\":[]} ".utf8), status: 200, retryAfter: nil)
        let direct = CarbonTestTransport(responses: [empty, .init(data: recent, status: 200, retryAfter: nil)])
        let directResult = try await ProductionCarbonGridProvider(transport: direct)
            .fetch(region: .greatBritain, now: now, cached: nil)
        XCTAssertEqual(directResult.latestHistoricalActual(at: now)?.gramsPerKWh, 55)
        let directURLs = await direct.urls
        XCTAssertEqual(directURLs.count, 2)
        XCTAssertEqual(directURLs[1].path, "/intensity/2024-12-31T00:00Z/2025-01-02T00:00Z")

        let historical = Data("""
        {"data":[{"from":"2024-12-20T00:00Z","to":"2024-12-20T00:30Z","intensity":{"actual":209}}]}
        """.utf8)
        let fallback = CarbonTestTransport(responses: [empty, empty, .init(data: historical, status: 200, retryAfter: nil)])
        let fallbackResult = try await ProductionCarbonGridProvider(transport: fallback)
            .fetch(region: .greatBritain, now: now, cached: nil)
        XCTAssertEqual(fallbackResult.latestHistoricalActual(at: now)?.gramsPerKWh, 209)
        XCTAssertNil(fallbackResult.current(at: now))
        let fallbackURLs = await fallback.urls
        XCTAssertEqual(fallbackURLs.count, 3)
        XCTAssertEqual(fallbackURLs[1], directURLs[1])
        XCTAssertEqual(fallbackURLs[2].path, "/intensity/2024-12-18T00:00Z/2024-12-25T00:00Z")
    }

    func testLatestHistoricalActualUsesOnlyValidCompletedObservations() {
        let now = date("2026-12-20T08:00:00Z")
        let old = CarbonIntensityInterval(start: now.addingTimeInterval(-40 * 86_400),
                                          end: now.addingTimeInterval(-39 * 86_400), gramsPerKWh: 100)
        let latest = CarbonIntensityInterval(start: now.addingTimeInterval(-86_400), end: now, gramsPerKWh: 571.1)
        let future = CarbonIntensityInterval(start: now, end: now.addingTimeInterval(86_400), gramsPerKWh: 1)
        let invalid = CarbonIntensityInterval(start: now.addingTimeInterval(-1_800), end: now, gramsPerKWh: -1)
        let snapshot = CarbonGridSnapshot(region: .nsw, actuals: [future, invalid, old, latest],
                                          forecasts: [future], forecastFetchedAt: now, fetchedAt: now)
        XCTAssertEqual(snapshot.latestHistoricalActual(at: now), latest)
        XCTAssertNil(snapshot.latestHistoricalActual(at: now.addingTimeInterval(-2 * 86_400)))
        XCTAssertNil(snapshot.current(at: now))
    }

    func testCompleteFailureAndOversizeResponse() async throws {
        let now = date("2025-01-01T00:45:00Z")
        let transport = CarbonTestTransport(responses: [.init(data: Data(), status: 429, retryAfter: "900")])
        do {
            _ = try await ProductionCarbonGridProvider(transport: transport).fetch(region: .greatBritain, now: now, cached: nil)
            XCTFail("Throttle is not successful data")
        } catch let error as CarbonProviderError {
            XCTAssertEqual(error, .retryAfter(900))
        }
        let count = await transport.urls.count
        XCTAssertEqual(count, 1)
        let large = CarbonTestTransport(responses: [.init(data: Data(repeating: 1, count: ProductionCarbonGridProvider.responseLimit + 1), status: 200, retryAfter: nil)])
        do {
            _ = try await ProductionCarbonGridProvider(transport: large).fetch(region: .nsw, now: now, cached: nil)
            XCTFail("Oversized body accepted")
        } catch let error as CarbonProviderError { XCTAssertEqual(error, .oversizedResponse) }
    }
}

private actor CarbonTestTransport: CarbonGridTransport {
    private var responses: [CarbonHTTPResponse]
    private(set) var urls: [URL] = []
    init(responses: [CarbonHTTPResponse]) { self.responses = responses }
    func get(_ url: URL, limit: Int) async throws -> CarbonHTTPResponse {
        urls.append(url)
        guard !responses.isEmpty else { throw CarbonProviderError.unavailable }
        return responses.removeFirst()
    }
}
