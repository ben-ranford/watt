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
        XCTAssertEqual(urls[0].path, FixtureLocations.path("intensity", "2024-12-31T23:30Z", "fw48h"))
        XCTAssertTrue(urls.allSatisfy { ProductionCarbonGridProvider.allowedURL($0) })
        for index in 0..<48 {
            let time = now.addingTimeInterval(Double(index) * 1_800)
            let range = ProductionCarbonGridProvider.historicalRange(now: time)
            XCTAssertLessThanOrEqual(range.end.timeIntervalSince(range.start), 14 * 86_400)
            XCTAssertEqual(range.start.timeIntervalSince1970.truncatingRemainder(dividingBy: 86_400), 0)
        }
        XCTAssertFalse(ProductionCarbonGridProvider.allowedURL(URL(string: FixtureLocations.url(host: "api.carbonintensity.org.uk", path: ["other"]))!))
        XCTAssertFalse(ProductionCarbonGridProvider.allowedURL(URL(string: FixtureLocations.url(host: "evil.example", path: ["intensity", "2024-12-31T23:30Z", "fw48h"]))!))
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
        XCTAssertEqual(directURLs[1].path, FixtureLocations.path("intensity", "2024-12-31T00:00Z", "2025-01-02T00:00Z"))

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
        XCTAssertEqual(fallbackURLs[2].path, FixtureLocations.path("intensity", "2024-12-18T00:00Z", "2024-12-25T00:00Z"))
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

    private func liveFixture(energy: String, emissions: String, region: String = "NSW1") -> Data {
        Data("""
        {"success":true,"data":[
          {"network_code":"NEM","metric":"emissions","unit":"t","interval":"5m","results":[{"columns":{"region":"\(region)"},"data":[\(emissions)]}]},
          {"network_code":"NEM","metric":"energy","unit":"MWh","interval":"5m","results":[{"columns":{"region":"\(region)"},"data":[\(energy)]}]}
        ]}
        """.utf8)
    }

    func testOpenElectricityJoinsCompletedIntervalsWithoutFabricatingZeros() throws {
        let start = date("2026-12-20T00:00:00Z")
        let end = start.addingTimeInterval(1_200)
        let energy = """
        ["2026-12-20T10:00:00+10:00",500], ["2026-12-20T10:05:00+10:00",0],
        ["2026-12-20T10:10:00+10:00",100], ["2026-12-20T10:15:00+10:00",200]
        """
        let emissions = """
        ["2026-12-20T10:00:00+10:00",125], ["2026-12-20T10:05:00+10:00",0],
        ["2026-12-20T10:10:00+10:00",null], ["2026-12-20T10:15:00+10:00",0]
        """
        let parsed = try ProductionCarbonGridProvider.parseOpenElectricity(liveFixture(energy: energy, emissions: emissions),
                                                                           region: .nsw, start: start, end: end)
        XCTAssertEqual(parsed.map(\.gramsPerKWh), [250, 0])
        XCTAssertEqual(parsed.first?.start, start)
        XCTAssertEqual(parsed.first?.end, start.addingTimeInterval(300))
        XCTAssertThrowsError(try ProductionCarbonGridProvider.parseOpenElectricity(liveFixture(energy: energy, emissions: emissions, region: "VIC1"),
                                                                                    region: .nsw, start: start, end: end))
        let duplicate = emissions + ", [\"2026-12-20T10:10:00+10:00\",1]"
        XCTAssertThrowsError(try ProductionCarbonGridProvider.parseOpenElectricity(liveFixture(energy: energy, emissions: duplicate),
                                                                                    region: .nsw, start: start, end: end))
        let future = emissions + ", [\"2026-12-20T10:20:00+10:00\",1]"
        XCTAssertThrowsError(try ProductionCarbonGridProvider.parseOpenElectricity(liveFixture(energy: energy, emissions: future),
                                                                                    region: .nsw, start: start, end: end))
    }

    func testObservedComparisonQuartileAndFreshness() throws {
        let now = date("2026-12-20T00:00:00Z")
        let latestStart = now.addingTimeInterval(-300)
        let baseline = (0..<288).map { index in
            let start = latestStart.addingTimeInterval(Double(index - 288) * 300)
            return CarbonIntensityInterval(start: start, end: start.addingTimeInterval(300), gramsPerKWh: Double(index + 1))
        }
        func snapshot(_ value: Double, baseline: [CarbonIntensityInterval]) -> CarbonGridSnapshot {
            .init(
                region: .nsw,
                actuals: baseline + [.init(start: latestStart, end: now, gramsPerKWh: value)],
                forecasts: [],
                forecastFetchedAt: nil,
                fetchedAt: now,
                metadata: .init(source: .openElectricity)
            )
        }
        let low = snapshot(72.75, baseline: baseline)
        let comparison = try XCTUnwrap(low.observedGuidance(at: now))
        XCTAssertEqual(comparison.median, 144.5)
        XCTAssertEqual(comparison.lowerQuartile, 72.75)
        XCTAssertTrue(comparison.isLowerCarbonWindow)
        XCTAssertEqual(try XCTUnwrap(comparison.percentageChange), (72.75 / 144.5 - 1) * 100, accuracy: 1e-9)
        XCTAssertFalse(snapshot(100, baseline: baseline).isLowerCarbonWindow(at: now))
        XCTAssertFalse(low.isLowerCarbonWindow(at: now.addingTimeInterval(1_201)))
        XCTAssertNotNil(low.observedGuidance(at: now.addingTimeInterval(1_200)))
        XCTAssertNil(snapshot(0, baseline: Array(baseline.dropFirst(5))).observedGuidance(at: now)?.median)
        // Remove one interval per hour and a second one in four hours: 260 observations.
        let adequate = baseline.enumerated().filter { index, _ in
            index % 12 != 0 && !(index < 48 && index % 12 == 1)
        }.map(\.element)
        XCTAssertEqual(adequate.count, 260)
        XCTAssertNotNil(snapshot(0, baseline: adequate).observedGuidance(at: now)?.median)
        XCTAssertNil(snapshot(0, baseline: Array(adequate.dropFirst())).observedGuidance(at: now)?.median)
        let flat = baseline.map { CarbonIntensityInterval(start: $0.start, end: $0.end, gramsPerKWh: 100) }
        XCTAssertFalse(snapshot(0, baseline: flat).isLowerCarbonWindow(at: now))
        XCTAssertEqual(low.forecastAvailability(at: now), .unsupported)
        let roundTrip = try JSONDecoder().decode(CarbonGridSnapshot.self, from: JSONEncoder().encode(low))
        XCTAssertEqual(roundTrip, low)
    }

    func testLiveRangesAreFixedAndReconcileDaily() async throws {
        let now = date("2026-12-20T00:22:30Z")
        let range = ProductionCarbonGridProvider.liveRange(now: now, cached: nil)
        XCTAssertEqual(range.end, date("2026-12-20T00:15:00Z"))
        XCTAssertEqual(range.end.timeIntervalSince(range.start), 48 * 3_600)
        let fixture = liveFixture(energy: "[\"2026-12-20T10:10:00+10:00\",100]", emissions: "[\"2026-12-20T10:10:00+10:00\",30]")
        let revised = liveFixture(energy: "[\"2026-12-20T10:10:00+10:00\",100]", emissions: "[\"2026-12-20T10:10:00+10:00\",40]")
        let transport = CarbonTestTransport(responses: [fixture, revised].map { .init(data: $0, status: 200, retryAfter: nil) })
        let provider = ProductionCarbonGridProvider(transport: transport)
        let first = try await provider.fetch(region: .nsw, source: .openElectricity, now: now, cached: nil)
        XCTAssertEqual(first.reconciliationFetchedAt, now)
        let later = now.addingTimeInterval(900)
        let second = try await provider.fetch(region: .nsw, source: .openElectricity, now: later, cached: first)
        XCTAssertEqual(second.actuals.map(\.gramsPerKWh), [400])
        XCTAssertEqual(second.reconciliationFetchedAt, now)
        let tail = ProductionCarbonGridProvider.liveRange(now: later, cached: first)
        XCTAssertEqual(tail.end.timeIntervalSince(tail.start), 2 * 3_600)
        XCTAssertTrue(ProductionCarbonGridProvider.liveRange(now: now.addingTimeInterval(86_400), cached: first).reconcile)
        let urls = await transport.urls
        XCTAssertTrue(urls.allSatisfy { ProductionCarbonGridProvider.allowedURL($0) })
        XCTAssertFalse(ProductionCarbonGridProvider.allowedURL(URL(string: urls[0].absoluteString + "&private_reading=10")!))
        let denied = CarbonTestTransport(responses: [.init(data: Data(), status: 403, retryAfter: nil)])
        do {
            _ = try await ProductionCarbonGridProvider(transport: denied).fetch(region: .nsw, source: .openElectricity, now: now, cached: nil)
            XCTFail("Denied request accepted")
        } catch let error as CarbonProviderError { XCTAssertEqual(error, .accessDenied) }
    }

    func testLiveRequestTraceIsIndependentOfPrivateHistoryAndRecording() async throws {
        let now = date("2026-12-20T00:22:30Z")
        let fixture = liveFixture(energy: "[\"2026-12-20T10:10:00+10:00\",100]",
                                  emissions: "[\"2026-12-20T10:10:00+10:00\",30]")
        var traces: [[URL]] = []
        for populated in [false, true] {
            for recording in [false, true] {
                let history = CarbonHistoryStore()
                if populated {
                    let start = now.addingTimeInterval(-600)
                    let end = start.addingTimeInterval(60)
                    for timestamp in [start, end] {
                        let reading = PowerReading(
                            mode: .chargerInput,
                            watts: nil,
                            battery: .init(batteryState: .charging),
                            telemetry: .init(chargerWatts: 60),
                            observation: .init(timestamp: timestamp, capabilities: .init(charger: .available), source: .fixture)
                        )
                        history.record(reading: reading, region: .nsw, source: .openElectricity, at: timestamp)
                    }
                    XCTAssertFalse(history.buckets.isEmpty)
                }
                let clock = FakeWattClock(now: now)
                let transport = CarbonTestTransport(responses: Array(repeating: .init(data: fixture, status: 200, retryAfter: nil), count: 2))
                let session = CarbonSession(preferences: PreferencesStore(storage: InMemoryStorage()),
                                            provider: ProductionCarbonGridProvider(transport: transport),
                                            history: history, clock: clock, schedules: false)
                XCTAssertTrue(session.enable(region: .nsw, source: .openElectricity, acceptedCommunityTerms: true,
                                             recordHistory: recording))
                session.refreshIfDue()
                for _ in 0..<10_000 where session.fetching { await Task.yield() }
                XCTAssertNotNil(session.snapshot)
                clock.advance(by: 900)
                session.refreshIfDue()
                for _ in 0..<10_000 where session.fetching { await Task.yield() }
                let urls = await transport.urls
                XCTAssertEqual(urls.count, 2)
                traces.append(urls)
            }
        }
        XCTAssertTrue(traces.allSatisfy { $0 == traces.first })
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
    func get(_ url: URL, limit _: Int) async throws -> CarbonHTTPResponse {
        urls.append(url)
        guard !responses.isEmpty else { throw CarbonProviderError.unavailable }
        return responses.removeFirst()
    }
}
