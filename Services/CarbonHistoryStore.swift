import Foundation

struct CarbonEnergyBucket: Codable, Equatable, Identifiable, Sendable {
    let region: CarbonRegion
    let start: Date
    let end: Date
    var wattHours: Double
    var coveredSeconds: TimeInterval
    var gramsPerKWh: Double?
    private let storedSource: CarbonDataSource?
    var source: CarbonDataSource { storedSource ?? region.defaultSource }

    init(region: CarbonRegion, start: Date, end: Date, wattHours: Double, coveredSeconds: TimeInterval,
         gramsPerKWh: Double?, source: CarbonDataSource? = nil) {
        self.region = region
        self.start = start
        self.end = end
        self.wattHours = wattHours
        self.coveredSeconds = coveredSeconds
        self.gramsPerKWh = gramsPerKWh
        self.storedSource = source
    }

    private enum CodingKeys: String, CodingKey {
        case region, start, end, wattHours, coveredSeconds, gramsPerKWh
        case storedSource = "source"
    }

    var estimatedGrams: Double? { gramsPerKWh.map { wattHours * $0 / 1_000 } }
    var id: String { "\(source.rawValue)-\(region.rawValue)-\(start.timeIntervalSince1970)" }

    var isValid: Bool {
        start.timeIntervalSince1970.isFinite && end.timeIntervalSince1970.isFinite &&
        source.supports(region) && source.bucketStart(containing: start) == start &&
        end.timeIntervalSince(start) == source.bucketDuration &&
        wattHours.isFinite && wattHours >= 0 && coveredSeconds.isFinite &&
        coveredSeconds > 0 && coveredSeconds <= source.bucketDuration + 0.0001 &&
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
        private let storedDenied: Bool?
        var denied: Bool { storedDenied ?? false }
        private enum CodingKeys: String, CodingKey {
            case until, failures
            case storedDenied = "denied"
        }
        init(until: Date, failures: Int, denied: Bool = false) {
            self.until = until
            self.failures = failures
            self.storedDenied = denied
        }
    }
    private struct LegacyContents: Codable, Sendable {
        var buckets: [CarbonEnergyBucket] = []
        var grids: [CarbonRegion: CarbonGridSnapshot] = [:]
        var recordedThrough: [CarbonRegion: Date] = [:]
        var providerCooldowns: [String: LookupCooldown]?
    }
    private struct Contents: Codable, Sendable {
        var version = 2
        var buckets: [CarbonEnergyBucket] = []
        var grids: [String: CarbonGridSnapshot] = [:]
        var recordedThrough: [CarbonRegion: Date] = [:]
        var providerCooldowns: [String: LookupCooldown]?
    }
    private struct Baseline {
        let region: CarbonRegion
        let source: CarbonDataSource
        let timestamp: Date
        let watts: Double
    }
    private let url: URL?
    private let legacyURL: URL?
    private var writeBlocked = false
    private let atomicWrite: @Sendable (Data, URL) throws -> Void
    private nonisolated static let maximumBytes = 16_000_000
    private nonisolated static let maximumBuckets = 48_000
    private nonisolated static let maximumLiveCacheBytes = 2_000_000
    private var contents = Contents()
    private var baseline: Baseline?
    private var dirty = false
    private var revision: UInt64 = 0
    private var pendingWrite: UUID?
    private let writeQueue = DispatchQueue(label: "watt.carbon.history", qos: .utility)
    private var lastSave: Date?
    private(set) var failure: ServiceFailure?

    init(url: URL? = nil, legacyURL: URL? = nil,
         atomicWrite: @escaping @Sendable (Data, URL) throws -> Void = { try $0.write(to: $1, options: .atomic) }) {
        self.url = url
        self.legacyURL = legacyURL
        self.atomicWrite = atomicWrite
        guard let url else { return }
        do {
            if FileManager.default.fileExists(atPath: url.path) {
                contents = try Self.load(url)
                retireLegacy()
            } else if let legacyURL, FileManager.default.fileExists(atPath: legacyURL.path) {
                let data = try Self.read(legacyURL, maximumBytes: 8_000_000)
                let legacy = try JSONDecoder().decode(LegacyContents.self, from: data)
                guard legacy.buckets.allSatisfy({ $0.source == $0.region.defaultSource && $0.isValid }),
                      legacy.grids.allSatisfy({ $0.key == $0.value.region && $0.value.source == $0.key.defaultSource }),
                      legacy.providerCooldowns?.allSatisfy({ key, value in
                          (key == CarbonDataSource.neso.providerName || key == CarbonDataSource.aemo.providerName) && !value.denied
                      }) ?? true else {
                    throw ServiceFailure.invalidData
                }
                let buckets = legacy.buckets.map {
                    CarbonEnergyBucket(region: $0.region, start: $0.start, end: $0.end,
                                       wattHours: $0.wattHours, coveredSeconds: $0.coveredSeconds,
                                       gramsPerKWh: $0.gramsPerKWh, source: $0.source)
                }
                let grids = legacy.grids.values.map {
                    CarbonGridSnapshot(
                        region: $0.region,
                        actuals: $0.actuals,
                        forecasts: $0.forecasts,
                        forecastFetchedAt: $0.forecastFetchedAt,
                        fetchedAt: $0.fetchedAt,
                        metadata: .init(actualFetchedAt: $0.actualFetchedAt, retryAfter: $0.retryAfter, source: $0.source)
                    )
                }
                let migrated = Contents(buckets: buckets,
                    grids: Dictionary(uniqueKeysWithValues: grids.map { (Self.gridKey($0.region, $0.source), $0) }),
                    recordedThrough: legacy.recordedThrough, providerCooldowns: legacy.providerCooldowns)
                let staging = Self.migrationURL(for: url)
                defer { try? FileManager.default.removeItem(at: staging) }
                guard Self.validContents(migrated), Self.write(migrated, to: staging, atomicWrite: atomicWrite) == nil else {
                    throw ServiceFailure.persistence
                }
                _ = try Self.load(staging)
                // Publish the already-validated same-directory file atomically.
                // An interrupted write leaves v1 authoritative until this move.
                try FileManager.default.moveItem(at: staging, to: url)
                contents = try Self.load(url)
                retireLegacy()
            }
        } catch {
            writeBlocked = true
            failure = .persistence
        }
    }

    private nonisolated static func migrationURL(for url: URL) -> URL {
        url.appendingPathExtension("migration")
    }

    private func retireLegacy() {
        if let url { try? FileManager.default.removeItem(at: Self.migrationURL(for: url)) }
        guard let legacyURL, FileManager.default.fileExists(atPath: legacyURL.path) else { return }
        // A surviving migration copy is harmless while valid v2 exists. Clear
        // explicitly removes it before changing the authoritative v2 contents.
        try? FileManager.default.removeItem(at: legacyURL)
    }

    private nonisolated static func read(_ url: URL, maximumBytes: Int) throws -> Data {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let size = attributes[.size] as? NSNumber, size.int64Value <= maximumBytes else {
            throw ServiceFailure.invalidData
        }
        let data = try Data(contentsOf: url)
        guard data.count <= maximumBytes else { throw ServiceFailure.invalidData }
        return data
    }

    private nonisolated static func load(_ url: URL) throws -> Contents {
        let decoded = try JSONDecoder().decode(Contents.self, from: read(url, maximumBytes: maximumBytes))
        guard validContents(decoded) else { throw ServiceFailure.invalidData }
        return decoded
    }

    private nonisolated static func gridKey(_ region: CarbonRegion, _ source: CarbonDataSource) -> String {
        "\(region.rawValue)-\(source.rawValue)"
    }

    private nonisolated static func validContents(_ contents: Contents) -> Bool {
        guard contents.version == 2, contents.buckets.count <= maximumBuckets,
              contents.buckets.allSatisfy(\.isValid),
              Set(contents.buckets.map(\.id)).count == contents.buckets.count,
              contents.grids.allSatisfy({ $0.key == gridKey($0.value.region, $0.value.source) && validGrid($0.value) }),
              contents.recordedThrough.values.allSatisfy({ $0.timeIntervalSince1970.isFinite }),
              contents.providerCooldowns?.allSatisfy({ key, value in
                  CarbonDataSource.allCases.contains { $0.providerName == key } &&
                  value.until.timeIntervalSince1970.isFinite && (0...5).contains(value.failures)
              }) ?? true else { return false }
        let live = contents.grids.filter { $0.value.source == .openElectricity }
        return (try? JSONEncoder().encode(live).count).map { $0 <= maximumLiveCacheBytes } ?? false
    }

    private nonisolated static func validGrid(_ grid: CarbonGridSnapshot) -> Bool {
        let source = grid.source
        guard source.supports(grid.region),
              grid.fetchedAt.timeIntervalSince1970.isFinite,
              grid.forecastFetchedAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true,
              grid.actualFetchedAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true,
              grid.reconciliationFetchedAt.map({ $0.timeIntervalSince1970.isFinite }) ?? true,
              grid.retryAfter.map({ $0.isFinite && $0 >= 0 }) ?? true,
              grid.actuals.count <= (source == .openElectricity ? 576 : 1_500), grid.forecasts.count <= 200 else { return false }
        func valid(_ intervals: [CarbonIntensityInterval]) -> Bool {
            intervals.allSatisfy {
                $0.isValid && $0.start == source.bucketStart(containing: $0.start) &&
                $0.end.timeIntervalSince($0.start) == source.bucketDuration
            } && Set(intervals.map(\.start)).count == intervals.count
        }
        return (source.supportsForecast || grid.forecasts.isEmpty)
            && valid(grid.actuals) && valid(grid.forecasts)
    }

    static func production() -> CarbonHistoryStore {
        let directory = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
        return CarbonHistoryStore(url: directory?.appendingPathComponent("Watt/carbon-history-v2.json"),
                                  legacyURL: directory?.appendingPathComponent("Watt/carbon-history.json"))
    }

    var buckets: [CarbonEnergyBucket] { contents.buckets }
    var hasPrivateHistory: Bool { writeBlocked || !contents.buckets.isEmpty || !contents.recordedThrough.isEmpty }

    func cooldown(for region: CarbonRegion, source: CarbonDataSource? = nil) -> LookupCooldown? {
        contents.providerCooldowns?[(source ?? region.defaultSource).providerName]
    }

    @discardableResult
    func setCooldown(for region: CarbonRegion, source: CarbonDataSource? = nil, until: Date, failures: Int,
                     at now: Date, denied: Bool = false) -> Bool {
        guard !writeBlocked else { return false }
        var cooldowns = contents.providerCooldowns ?? [:]
        cooldowns[(source ?? region.defaultSource).providerName] = LookupCooldown(until: until, failures: failures, denied: denied)
        contents.providerCooldowns = cooldowns
        markDirty()
        return flush(at: now)
    }

    @discardableResult
    func clearCooldown(for region: CarbonRegion, source: CarbonDataSource? = nil, at now: Date) -> Bool {
        guard !writeBlocked else { return false }
        let key = (source ?? region.defaultSource).providerName
        guard let previous = contents.providerCooldowns?.removeValue(forKey: key) else { return true }
        markDirty()
        guard flush(at: now) else {
            contents.providerCooldowns?[key] = previous
            return false
        }
        return true
    }

    func cachedGrid(for region: CarbonRegion, source: CarbonDataSource? = nil) -> CarbonGridSnapshot? {
        contents.grids[Self.gridKey(region, source ?? region.defaultSource)]
    }

    func resetReading() { baseline = nil }

    func prune(at now: Date) {
        guard !writeBlocked else { return }
        let cutoff = now.addingTimeInterval(-Self.retention)
        let previousCount = contents.buckets.count
        let previousWaterCount = contents.recordedThrough.count
        contents.buckets.removeAll { $0.end <= cutoff || $0.start > now }
        contents.recordedThrough = contents.recordedThrough.filter { $0.value > cutoff }
        if contents.buckets.count != previousCount || contents.recordedThrough.count != previousWaterCount {
            markDirty()
        }
    }

    func record(reading: PowerReading, region: CarbonRegion, source selectedSource: CarbonDataSource? = nil, at now: Date) {
        let source = selectedSource ?? region.defaultSource
        guard !writeBlocked, source.supports(region), reading.source == .system || reading.source == .fixture,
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
        baseline = Baseline(region: region, source: source, timestamp: reading.timestamp, watts: watts)
        guard let previous, previous.region == region, previous.source == source else { return }
        let elapsed = reading.timestamp.timeIntervalSince(previous.timestamp)
        guard elapsed > 0, elapsed <= Self.maximumGap else { return }
        // At most two five-minute buckets can be touched by a valid interval.
        // Reject an impossible oversized history without dropping private rows.
        if contents.buckets.count > Self.maximumBuckets - 2 {
            prune(at: now)
            guard contents.buckets.count <= Self.maximumBuckets - 2 else {
                failure = .persistence
                return
            }
        }
        var cursor = previous.timestamp
        while cursor < reading.timestamp {
            let start = source.bucketStart(containing: cursor)
            let end = start.addingTimeInterval(source.bucketDuration)
            let segmentEnd = min(end, reading.timestamp)
            let duration = segmentEnd.timeIntervalSince(cursor)
            guard duration > 0 else { break }
            let startFraction = cursor.timeIntervalSince(previous.timestamp) / elapsed
            let endFraction = segmentEnd.timeIntervalSince(previous.timestamp) / elapsed
            let first = previous.watts + (watts - previous.watts) * startFraction
            let last = previous.watts + (watts - previous.watts) * endFraction
            let wh = (first + last) / 2 * duration / 3_600
            accumulate(region: region, source: source, start: start, end: end, wattHours: wh, seconds: duration)
            cursor = segmentEnd
        }
        contents.recordedThrough[region] = reading.timestamp
        markDirty()
    }

    private func accumulate(region: CarbonRegion, source: CarbonDataSource, start: Date, end: Date, wattHours: Double, seconds: TimeInterval) {
        if let index = contents.buckets.lastIndex(where: { $0.region == region && $0.source == source && $0.start == start }) {
            let available = max(0, source.bucketDuration - contents.buckets[index].coveredSeconds)
            let accepted = min(available, seconds)
            contents.buckets[index].wattHours += wattHours * accepted / seconds
            contents.buckets[index].coveredSeconds += accepted
        } else {
            let factor = cachedGrid(for: region, source: source)?.actuals.first { $0.start == start && $0.end == end }
            contents.buckets.append(.init(region: region, start: start, end: end, wattHours: wattHours,
                                          coveredSeconds: seconds, gramsPerKWh: factor?.gramsPerKWh, source: source))
        }
    }

    func applyGrid(_ grid: CarbonGridSnapshot, at now: Date, matchHistory: Bool) {
        guard !writeBlocked else { return }
        guard Self.validGrid(grid) else { failure = .invalidData; return }
        contents.grids[Self.gridKey(grid.region, grid.source)] = grid
        if matchHistory {
            // A stale persisted live cache must not extend the public 48-hour
            // recovery horizon. Keep already matched older factors unchanged.
            let eligible = grid.actuals.filter {
                grid.source != .openElectricity || $0.end > now.addingTimeInterval(-grid.source.retention)
            }
            let actuals = Dictionary(eligible.map { ($0.start, $0) }, uniquingKeysWith: { first, _ in first })
            for index in contents.buckets.indices where contents.buckets[index].region == grid.region && contents.buckets[index].source == grid.source {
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
        // Removal of the legacy copy must precede the authoritative clear.
        do {
            if let url {
                let staging = Self.migrationURL(for: url)
                if FileManager.default.fileExists(atPath: staging.path) { try FileManager.default.removeItem(at: staging) }
            }
            if let legacyURL, FileManager.default.fileExists(atPath: legacyURL.path) {
                try FileManager.default.removeItem(at: legacyURL)
            }
        } catch { failure = .persistence; return false }
        let wasBlocked = writeBlocked
        writeBlocked = false
        let old = contents
        contents.buckets = []
        contents.recordedThrough = [:]
        markDirty()
        guard flush(at: now) else {
            contents = old
            writeBlocked = wasBlocked
            return false
        }
        return true
    }

    private func markDirty() {
        revision &+= 1
        dirty = true
    }

    func saveIfDue(at now: Date) -> Bool {
        guard !writeBlocked, lastSave.map({ now.timeIntervalSince($0) >= 60 }) ?? true else { return false }
        prune(at: now)
        lastSave = now
        guard dirty, pendingWrite == nil else { return false }
        let captured = contents
        let version = revision
        let token = UUID()
        pendingWrite = token
        writeQueue.async { [weak self, url, atomicWrite] in
            let result = Self.write(captured, to: url, atomicWrite: atomicWrite)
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
        guard !writeBlocked else { return false }
        prune(at: now)
        guard dirty else { return true }
        // Ordered with periodic writes. Clear/quit cannot be undone by a
        // previously captured file snapshot.
        pendingWrite = nil
        let captured = contents
        let destination = url
        let result = writeQueue.sync { Self.write(captured, to: destination, atomicWrite: atomicWrite) }
        failure = result
        lastSave = now
        dirty = result != nil
        return result == nil
    }

    private nonisolated static func write(_ contents: Contents, to url: URL?,
                                         atomicWrite: @Sendable (Data, URL) throws -> Void) -> ServiceFailure? {
        do {
            guard validContents(contents) else { return .persistence }
            let data = try JSONEncoder().encode(contents)
            guard data.count <= maximumBytes else { return .persistence }
            if let url {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true,
                                                        attributes: [.posixPermissions: 0o700])
                try atomicWrite(data, url)
                guard try read(url, maximumBytes: maximumBytes) == data else { return .persistence }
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
