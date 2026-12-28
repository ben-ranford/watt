import XCTest
@testable import Watt

@MainActor
final class CarbonHistoryMigrationTests: XCTestCase {
    private struct LegacyContents: Encodable {
        let buckets: [CarbonEnergyBucket]
        let grids: [CarbonRegion: CarbonGridSnapshot]
        let recordedThrough: [CarbonRegion: Date]
        let providerCooldowns: [String: CarbonHistoryStore.LookupCooldown]
    }

    private let day = CarbonRegion.nsw.bucketStart(containing: Date(timeIntervalSince1970: 1_800_000_000))

    private func withFiles(_ body: (URL, URL) throws -> Void) throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        try body(directory.appendingPathComponent("v1.json"), directory.appendingPathComponent("v2.json"))
    }

    private func legacyData() throws -> Data {
        let earlier = day.addingTimeInterval(-86_400)
        let buckets = [CarbonEnergyBucket(region: .nsw, start: earlier, end: day,
                                          wattHours: 5, coveredSeconds: 300, gramsPerKWh: 300),
                       CarbonEnergyBucket(region: .nsw, start: day, end: day.addingTimeInterval(86_400),
                                          wattHours: 10, coveredSeconds: 600, gramsPerKWh: nil)]
        let snapshot = CarbonGridSnapshot(region: .nsw, actuals: [.init(start: earlier, end: day, gramsPerKWh: 300)],
                                          forecasts: [], forecastFetchedAt: nil, fetchedAt: day)
        return try JSONEncoder().encode(LegacyContents(buckets: buckets, grids: [.nsw: snapshot],
                                                       recordedThrough: [.nsw: day.addingTimeInterval(600)],
                                                       providerCooldowns: ["AEMO": .init(until: day.addingTimeInterval(3_600), failures: 2)]))
    }

    private func reading(_ time: Date) -> PowerReading {
        PowerReading(
            mode: .chargerInput,
            watts: nil,
            battery: .init(batteryState: .charging),
            telemetry: .init(chargerWatts: 60),
            observation: .init(timestamp: time, capabilities: .init(battery: .unknown, charger: .available), source: .fixture)
        )
    }

    func testMigrationPreservesBucketsGridCooldownAndHighWater() throws {
        try withFiles { legacy, v2 in
            try legacyData().write(to: legacy)
            let store = CarbonHistoryStore(url: v2, legacyURL: legacy)
            XCTAssertNil(store.failure)
            XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
            XCTAssertEqual(store.buckets.map(\.source), [.aemo, .aemo])
            XCTAssertEqual(store.buckets.map(\.wattHours), [5, 10])
            XCTAssertEqual(store.buckets.map(\.coveredSeconds), [300, 600])
            XCTAssertEqual(store.buckets.map(\.estimatedGrams), [1.5, nil])
            XCTAssertEqual(store.cachedGrid(for: .nsw, source: .aemo)?.actuals.first?.gramsPerKWh, 300)
            XCTAssertEqual(store.cooldown(for: .nsw, source: .aemo)?.failures, 2)
            XCTAssertNil(store.cooldown(for: .nsw, source: .openElectricity))
            let before = day.addingTimeInterval(540)
            let cutoff = day.addingTimeInterval(600)
            store.record(reading: reading(before), region: .nsw, source: .openElectricity, at: cutoff)
            store.record(reading: reading(cutoff), region: .nsw, source: .openElectricity, at: cutoff)
            XCTAssertEqual(store.buckets.count, 2)
            let after = cutoff.addingTimeInterval(60)
            store.record(reading: reading(after), region: .nsw, source: .openElectricity, at: after)
            XCTAssertEqual(store.buckets.last?.wattHours, 1)
            XCTAssertTrue(store.flush(at: after))
            let restarted = CarbonHistoryStore(url: v2, legacyURL: legacy)
            XCTAssertEqual(restarted.buckets, store.buckets)
        }
    }

    func testUnreadableOrUnwritableMigrationDoesNotOverwriteLegacyAfterCooldownFlush() throws {
        try withFiles { legacy, v2 in
            let malformed = Data("{not valid}".utf8)
            try malformed.write(to: legacy)
            let unreadable = CarbonHistoryStore(url: v2, legacyURL: legacy)
            XCTAssertEqual(unreadable.failure, .persistence)
            XCTAssertFalse(unreadable.setCooldown(for: .nsw, until: day, failures: 1, at: day))
            XCTAssertEqual(try Data(contentsOf: legacy), malformed)
            XCTAssertFalse(FileManager.default.fileExists(atPath: v2.path))

            let original = try legacyData()
            try original.write(to: legacy)
            let failed = CarbonHistoryStore(url: v2, legacyURL: legacy, atomicWrite: { _, _ in throw CocoaError(.fileWriteNoPermission) })
            XCTAssertEqual(failed.failure, .persistence)
            XCTAssertFalse(failed.flush(at: day))
            XCTAssertFalse(failed.setCooldown(for: .nsw, source: .openElectricity, until: day, failures: 1, at: day, denied: true))
            XCTAssertEqual(try Data(contentsOf: legacy), original)
            XCTAssertFalse(FileManager.default.fileExists(atPath: v2.path))
            let recovered = CarbonHistoryStore(url: v2, legacyURL: legacy)
            XCTAssertNil(recovered.failure)
            XCTAssertEqual(recovered.buckets.count, 2)
        }
    }

    func testOversizeLegacyAndCorruptMigrationReadbackPreserveOriginalBytes() throws {
        try withFiles { legacy, v2 in
            let oversized = Data(repeating: 0x20, count: 8_000_001)
            try oversized.write(to: legacy)
            let tooLarge = CarbonHistoryStore(url: v2, legacyURL: legacy)
            XCTAssertEqual(tooLarge.failure, .persistence)
            XCTAssertFalse(tooLarge.flush(at: day))
            XCTAssertEqual(try Data(contentsOf: legacy), oversized)
            let valid = try legacyData()
            try valid.write(to: legacy)
            let interrupted = CarbonHistoryStore(url: v2, legacyURL: legacy, atomicWrite: { _, destination in
                try Data("incomplete".utf8).write(to: destination, options: .atomic)
            })
            XCTAssertEqual(interrupted.failure, .persistence)
            XCTAssertEqual(try Data(contentsOf: legacy), valid)
            XCTAssertFalse(FileManager.default.fileExists(atPath: v2.path))
            XCTAssertFalse(FileManager.default.fileExists(atPath: v2.appendingPathExtension("migration").path))
            XCTAssertFalse(interrupted.setCooldown(for: .nsw, until: day, failures: 1, at: day))
            XCTAssertNil(CarbonHistoryStore(url: v2, legacyURL: legacy).failure)
        }
    }

    func testLegacyValidationRejectsDuplicateBucketsAndUnknownProvider() throws {
        try withFiles { legacy, v2 in
            let original = try legacyData()
            var payload = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
            var buckets = try XCTUnwrap(payload["buckets"] as? [[String: Any]])
            buckets.append(buckets[0])
            payload["buckets"] = buckets
            let duplicate = try JSONSerialization.data(withJSONObject: payload)
            try duplicate.write(to: legacy)
            let invalid = CarbonHistoryStore(url: v2, legacyURL: legacy)
            XCTAssertEqual(invalid.failure, .persistence)
            XCTAssertFalse(invalid.setCooldown(for: .nsw, until: day, failures: 1, at: day))
            XCTAssertEqual(try Data(contentsOf: legacy), duplicate)

            payload = try XCTUnwrap(JSONSerialization.jsonObject(with: original) as? [String: Any])
            let cooldowns = try XCTUnwrap(payload["providerCooldowns"] as? [String: Any])
            payload["providerCooldowns"] = ["Open Electricity": try XCTUnwrap(cooldowns["AEMO"])]
            let unknown = try JSONSerialization.data(withJSONObject: payload)
            try unknown.write(to: legacy)
            XCTAssertEqual(CarbonHistoryStore(url: v2, legacyURL: legacy).failure, .persistence)
            XCTAssertEqual(try Data(contentsOf: legacy), unknown)
            XCTAssertFalse(FileManager.default.fileExists(atPath: v2.path))
        }
    }

    func testInvalidV2NeverReplaysLegacyAndExplicitClearPreventsResurrection() throws {
        try withFiles { legacy, v2 in
            let original = try legacyData()
            try original.write(to: legacy)
            let invalid = Data("{\"version\":999}".utf8)
            try invalid.write(to: v2)
            let store = CarbonHistoryStore(url: v2, legacyURL: legacy)
            XCTAssertEqual(store.failure, .persistence)
            XCTAssertTrue(store.buckets.isEmpty)
            XCTAssertFalse(store.setCooldown(for: .nsw, until: day, failures: 1, at: day))
            XCTAssertEqual(try Data(contentsOf: legacy), original)
            XCTAssertEqual(try Data(contentsOf: v2), invalid)
            XCTAssertTrue(store.clear(at: day))
            XCTAssertFalse(FileManager.default.fileExists(atPath: legacy.path))
            XCTAssertTrue(CarbonHistoryStore(url: v2, legacyURL: legacy).buckets.isEmpty)
        }
    }

    func testFiveMinuteAccountingCrossesBoundaryAndCorrectionsRemainSourceIsolated() {
        let store = CarbonHistoryStore()
        let source = CarbonDataSource.openElectricity
        let boundary = day.addingTimeInterval(300)
        let before = boundary.addingTimeInterval(-30)
        let after = boundary.addingTimeInterval(30)
        store.record(reading: reading(before), region: .nsw, source: source, at: before)
        store.record(reading: reading(after), region: .nsw, source: source, at: after)
        XCTAssertEqual(store.buckets.map(\.wattHours), [0.5, 0.5])
        XCTAssertEqual(store.buckets.map(\.coveredSeconds), [30, 30])
        let correctionTime = day.addingTimeInterval(47 * 3_600)
        func apply(_ factor: Double) {
            let grid = CarbonGridSnapshot(
                region: .nsw,
                actuals: [.init(start: day, end: boundary, gramsPerKWh: factor)],
                forecasts: [],
                forecastFetchedAt: nil,
                fetchedAt: correctionTime,
                metadata: .init(source: source)
            )
            store.applyGrid(grid, at: correctionTime, matchHistory: true)
        }
        apply(400)
        XCTAssertEqual(store.buckets.map(\.estimatedGrams), [0.2, nil])
        apply(200)
        XCTAssertEqual(store.buckets.map(\.estimatedGrams), [0.1, nil])
        let aemo = CarbonGridSnapshot(region: .nsw, actuals: [.init(start: day, end: day.addingTimeInterval(86_400), gramsPerKWh: 700)],
                                      forecasts: [], forecastFetchedAt: nil, fetchedAt: correctionTime)
        store.applyGrid(aemo, at: correctionTime, matchHistory: true)
        XCTAssertEqual(store.buckets.map(\.estimatedGrams), [0.1, nil])
        XCTAssertNotNil(store.cachedGrid(for: .nsw, source: source))
        XCTAssertNotNil(store.cachedGrid(for: .nsw, source: .aemo))
        let expired = correctionTime.addingTimeInterval(2 * 3_600)
        let late = CarbonGridSnapshot(
            region: .nsw,
            actuals: [.init(start: day, end: boundary, gramsPerKWh: 900),
                                                .init(start: boundary, end: boundary.addingTimeInterval(300), gramsPerKWh: 900)],
            forecasts: [],
            forecastFetchedAt: nil,
            fetchedAt: expired,
            metadata: .init(source: source)
        )
        store.applyGrid(late, at: expired, matchHistory: true)
        XCTAssertEqual(store.buckets.map(\.estimatedGrams), [0.1, nil])
    }

    func testMaximumStoredRowsAndRegionalLiveCacheFitDeclaredCaps() throws {
        struct V2Fixture: Encodable {
            let version = 2
            var buckets: [CarbonEnergyBucket]
            let grids: [String: CarbonGridSnapshot]
            let recordedThrough: [CarbonRegion: Date] = [:]
        }
        try withFiles { legacy, v2 in
            let regions = CarbonRegion.allCases.filter { $0 != .greatBritain }
            let source = CarbonDataSource.openElectricity
            let now = day.addingTimeInterval(9_600 * 300)
            let factors = (0..<576).map { index in
                let start = now.addingTimeInterval(Double(index - 576) * 300)
                return CarbonIntensityInterval(start: start, end: start.addingTimeInterval(300), gramsPerKWh: 200)
            }
            let grids = Dictionary(uniqueKeysWithValues: regions.map { region in
                ("\(region.rawValue)-\(source.rawValue)", CarbonGridSnapshot(region: region, actuals: factors,
                    forecasts: [], forecastFetchedAt: nil, fetchedAt: now, metadata: .init(source: source)))
            })
            var buckets: [CarbonEnergyBucket] = []
            for region in regions {
                for index in 0..<9_600 {
                    let adjusted = day.addingTimeInterval(Double(index) * 300)
                    buckets.append(CarbonEnergyBucket(region: region, start: adjusted, end: adjusted.addingTimeInterval(300),
                                                       wattHours: 1, coveredSeconds: 60, gramsPerKWh: 200, source: source))
                }
            }
            // Count and encoded cap are independently checked before accepting persisted data.
            let data = try JSONEncoder().encode(V2Fixture(buckets: buckets, grids: grids))
            XCTAssertLessThan(data.count, 16_000_000)
            try data.write(to: v2)
            let loaded = CarbonHistoryStore(url: v2, legacyURL: legacy)
            XCTAssertNil(loaded.failure)
            XCTAssertEqual(loaded.buckets.count, 48_000)
            XCTAssertEqual(loaded.cachedGrid(for: .nsw, source: source)?.actuals.count, 576)
            let extra = day.addingTimeInterval(-300)
            buckets.append(.init(region: .nsw, start: extra, end: extra.addingTimeInterval(300), wattHours: 1,
                                 coveredSeconds: 60, gramsPerKWh: nil, source: source))
            let excessive = try JSONEncoder().encode(V2Fixture(buckets: buckets, grids: grids))
            try excessive.write(to: v2)
            let rejected = CarbonHistoryStore(url: v2, legacyURL: legacy)
            XCTAssertEqual(rejected.failure, .persistence)
            XCTAssertFalse(rejected.flush(at: now))
            XCTAssertEqual(try Data(contentsOf: v2), excessive)
        }
    }

    func testPersistedDenialIsProviderWideAndExplicitClearIsDurable() throws {
        try withFiles { legacy, v2 in
            let store = CarbonHistoryStore(url: v2, legacyURL: legacy)
            XCTAssertTrue(store.setCooldown(for: .nsw, source: .openElectricity, until: day, failures: 1, at: day, denied: true))
            let restarted = CarbonHistoryStore(url: v2, legacyURL: legacy)
            XCTAssertEqual(restarted.cooldown(for: .qld, source: .openElectricity)?.denied, true)
            XCTAssertNil(restarted.cooldown(for: .nsw, source: .aemo))
            XCTAssertTrue(restarted.clearCooldown(for: .qld, source: .openElectricity, at: day))
            XCTAssertNil(CarbonHistoryStore(url: v2, legacyURL: legacy).cooldown(for: .nsw, source: .openElectricity))
        }
    }
}
