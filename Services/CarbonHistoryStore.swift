import Foundation

struct CarbonEnergyBucket: Codable, Equatable, Identifiable, Sendable {
    let region: CarbonRegion
    let start: Date
    let end: Date
    var wattHours: Double
    var coveredSeconds: TimeInterval
    var gramsPerKWh: Double?
    var estimatedGrams: Double? { gramsPerKWh.map { wattHours * $0 / 1_000 } }
    var id: String { "\(region.rawValue)-\(start.timeIntervalSince1970)" }

    var isValid: Bool {
        start.timeIntervalSince1970.isFinite && end.timeIntervalSince1970.isFinite &&
        region.bucketStart(containing: start) == start &&
        end.timeIntervalSince(start) == region.bucketDuration &&
        wattHours.isFinite && wattHours >= 0 && coveredSeconds.isFinite &&
        coveredSeconds > 0 && coveredSeconds <= region.bucketDuration + 0.0001 &&
        (gramsPerKWh.map { $0.isFinite && $0 >= 0 } ?? true)
    }
}

@MainActor
final class CarbonHistoryStore {
    static let retention: TimeInterval = 30 * 24 * 60 * 60
    static let maximumGap: TimeInterval = 120
    struct LookupCooldown: Codable, Sendable {
        let until: Date
        let failures: Int
    }
    private struct Contents: Codable, Sendable {
        var buckets: [CarbonEnergyBucket] = []
        var grids: [CarbonRegion: CarbonGridSnapshot] = [:]
        var recordedThrough: [CarbonRegion: Date] = [:]
        var providerCooldowns: [String: LookupCooldown]?
    }
    private struct Baseline {
        let region: CarbonRegion
        let timestamp: Date
        let watts: Double
    }
    private let url: URL?
    private var contents = Contents()
    private var baseline: Baseline?
    private var dirty = false
    private var revision: UInt64 = 0
    private var pendingWrite: UUID?
    private let writeQueue = DispatchQueue(label: "watt.carbon.history", qos: .utility)
    private var lastSave: Date?
    private(set) var failure: ServiceFailure?

    init(url: URL? = nil) {
        self.url = url
        guard let url, FileManager.default.fileExists(atPath: url.path) else { return }
        do {
            let data = try Data(contentsOf: url)
            guard data.count <= 8_000_000 else { throw ServiceFailure.invalidData }
            let decoded = try JSONDecoder().decode(Contents.self, from: data)
            guard decoded.buckets.allSatisfy(\.isValid),
                  Set(decoded.buckets.map(\.id)).count == decoded.buckets.count,
                  decoded.grids.allSatisfy({ key, grid in
                      key == grid.region && Self.validGrid(grid)
                  }),
                  decoded.recordedThrough.values.allSatisfy({ $0.timeIntervalSince1970.isFinite }),
                  decoded.providerCooldowns?.allSatisfy({ key, value in
                      CarbonRegion.allCases.contains { $0.providerName == key } &&
                      value.until.timeIntervalSince1970.isFinite && (0...5).contains(value.failures)
                  }) ?? true else {
                throw ServiceFailure.invalidData
            }
            contents = decoded
        } catch { failure = .persistence }
    }

    private static func validGrid(_ grid: CarbonGridSnapshot) -> Bool {
        guard grid.fetchedAt.timeIntervalSince1970.isFinite,
              grid.forecastFetchedAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true,
              grid.actualFetchedAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true,
              grid.retryAfter.map({ $0.isFinite && $0 >= 0 }) ?? true,
              grid.actuals.count <= 1_500, grid.forecasts.count <= 200 else { return false }
        func valid(_ intervals: [CarbonIntensityInterval]) -> Bool {
            intervals.allSatisfy {
                $0.isValid && $0.start == grid.region.bucketStart(containing: $0.start) &&
                $0.end.timeIntervalSince($0.start) == grid.region.bucketDuration
            } && Set(intervals.map(\.start)).count == intervals.count
        }
        return (grid.region.supportsForecast || grid.forecasts.isEmpty)
            && valid(grid.actuals) && valid(grid.forecasts)
    }

    static func production() -> CarbonHistoryStore {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return CarbonHistoryStore(url: directory?.appendingPathComponent("Watt/carbon-history.json"))
    }

    var buckets: [CarbonEnergyBucket] { contents.buckets }
    var hasPrivateHistory: Bool { !contents.buckets.isEmpty || !contents.recordedThrough.isEmpty }

    func cooldown(for region: CarbonRegion) -> LookupCooldown? {
        contents.providerCooldowns?[region.providerName]
    }

    @discardableResult
    func setCooldown(for region: CarbonRegion, until: Date, failures: Int, at now: Date) -> Bool {
        var cooldowns = contents.providerCooldowns ?? [:]
        cooldowns[region.providerName] = LookupCooldown(until: until, failures: failures)
        contents.providerCooldowns = cooldowns
        markDirty()
        return flush(at: now)
    }

    func clearCooldown(for region: CarbonRegion, at now: Date) {
        guard contents.providerCooldowns?.removeValue(forKey: region.providerName) != nil else { return }
        markDirty()
        _ = flush(at: now)
    }

    func cachedGrid(for region: CarbonRegion) -> CarbonGridSnapshot? {
        contents.grids[region]
    }

    func resetReading() { baseline = nil }

    func prune(at now: Date) {
        let cutoff = now.addingTimeInterval(-Self.retention)
        let previousCount = contents.buckets.count
        let previousWaterCount = contents.recordedThrough.count
        contents.buckets.removeAll { $0.end <= cutoff || $0.start > now }
        contents.recordedThrough = contents.recordedThrough.filter { $0.value > cutoff }
        if contents.buckets.count != previousCount || contents.recordedThrough.count != previousWaterCount {
            markDirty()
        }
    }

    func record(reading: PowerReading, region: CarbonRegion, at now: Date) {
        guard reading.source == .system || reading.source == .fixture,
              reading.capabilities.charger == .available,
              reading.freshness(at: now, maximumAge: Self.maximumGap) == .fresh,
              reading.timestamp <= now, (try? reading.validate()) != nil,
              let watts = reading.chargerWatts, watts.isFinite, watts >= 0 else {
            resetReading()
            return
        }
        if let highWater = contents.recordedThrough[region], reading.timestamp < highWater {
            resetReading()
            return
        }
        let previous = baseline
        if let previous, reading.timestamp <= previous.timestamp {
            if reading.timestamp < previous.timestamp { resetReading() }
            return
        }
        baseline = Baseline(region: region, timestamp: reading.timestamp, watts: watts)
        guard let previous, previous.region == region else { return }
        let elapsed = reading.timestamp.timeIntervalSince(previous.timestamp)
        guard elapsed > 0, elapsed <= Self.maximumGap else { return }
        var cursor = previous.timestamp
        while cursor < reading.timestamp {
            let start = region.bucketStart(containing: cursor)
            let end = start.addingTimeInterval(region.bucketDuration)
            let segmentEnd = min(end, reading.timestamp)
            let duration = segmentEnd.timeIntervalSince(cursor)
            guard duration > 0 else { break }
            let startFraction = cursor.timeIntervalSince(previous.timestamp) / elapsed
            let endFraction = segmentEnd.timeIntervalSince(previous.timestamp) / elapsed
            let first = previous.watts + (watts - previous.watts) * startFraction
            let last = previous.watts + (watts - previous.watts) * endFraction
            let wh = (first + last) / 2 * duration / 3_600
            accumulate(region: region, start: start, end: end, wattHours: wh, seconds: duration)
            cursor = segmentEnd
        }
        contents.recordedThrough[region] = reading.timestamp
        markDirty()
    }

    private func accumulate(region: CarbonRegion, start: Date, end: Date, wattHours: Double, seconds: TimeInterval) {
        if let index = contents.buckets.lastIndex(where: { $0.region == region && $0.start == start }) {
            let available = max(0, region.bucketDuration - contents.buckets[index].coveredSeconds)
            let accepted = min(available, seconds)
            contents.buckets[index].wattHours += wattHours * accepted / seconds
            contents.buckets[index].coveredSeconds += accepted
        } else {
            let factor = contents.grids[region]?.actuals.first { $0.start == start && $0.end == end }
            contents.buckets.append(.init(region: region, start: start, end: end, wattHours: wattHours,
                                          coveredSeconds: seconds, gramsPerKWh: factor?.gramsPerKWh))
        }
    }

    func applyGrid(_ grid: CarbonGridSnapshot, at now: Date, matchHistory: Bool) {
        guard Self.validGrid(grid) else { failure = .invalidData; return }
        contents.grids[grid.region] = grid
        if matchHistory {
            let actuals = Dictionary(grid.actuals.map { ($0.start, $0) }, uniquingKeysWith: { first, _ in first })
            for index in contents.buckets.indices where contents.buckets[index].region == grid.region {
                let bucket = contents.buckets[index]
                if let factor = actuals[bucket.start], factor.end == bucket.end {
                    contents.buckets[index].gramsPerKWh = factor.gramsPerKWh
                }
            }
        }
        prune(at: now)
        markDirty()
        _ = flush(at: now)
    }

    @discardableResult
    func clear(at now: Date) -> Bool {
        resetReading()
        let old = contents
        contents.buckets = []
        contents.recordedThrough = [:]
        markDirty()
        guard flush(at: now) else {
            contents = old
            return false
        }
        return true
    }

    private func markDirty() {
        revision &+= 1
        dirty = true
    }

    func saveIfDue(at now: Date) -> Bool {
        guard lastSave.map({ now.timeIntervalSince($0) >= 60 }) ?? true else { return false }
        prune(at: now)
        lastSave = now
        guard dirty, pendingWrite == nil else { return false }
        let captured = contents
        let version = revision
        let token = UUID()
        pendingWrite = token
        writeQueue.async { [weak self, url] in
            let result = Self.write(captured, to: url)
            Task { @MainActor [weak self] in
                guard let self, self.pendingWrite == token else { return }
                self.pendingWrite = nil
                self.failure = result
                if result == nil, self.revision == version { self.dirty = false }
            }
        }
        return true
    }

    @discardableResult
    func flush(at now: Date) -> Bool {
        prune(at: now)
        guard dirty else { return true }
        // Ordered with periodic writes. Clear/quit cannot be undone by a
        // previously captured file snapshot.
        pendingWrite = nil
        let captured = contents
        let destination = url
        let result = writeQueue.sync { Self.write(captured, to: destination) }
        failure = result
        lastSave = now
        dirty = result != nil
        return result == nil
    }

    private nonisolated static func write(_ contents: Contents, to url: URL?) -> ServiceFailure? {
        do {
            if let url {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                try JSONEncoder().encode(contents).write(to: url, options: .atomic)
                try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
                var stored = url
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                try? stored.setResourceValues(values)
            }
            return nil
        } catch { return .persistence }
    }
}
