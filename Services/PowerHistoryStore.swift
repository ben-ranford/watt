import AppKit
import Foundation

/// Local power history. One sample is coarser than the live 1s, 2s, or 5s
/// reading. The file lives in the user Application Support directory, in the
/// app process. It is not synced, and the privileged helper never reads or
/// writes it.
///
/// Retention, oldest first:
/// - `maximumAge` is 7 days. A sample older than that is dropped.
/// - `maximumSamples` is one sample per `recordingInterval` across that age
///   (10,080). When the file is still over the count, the oldest samples go.
/// Disk writes batch `batchSize` samples. The menu-bar sampler is the only
/// timer. A failed or corrupt file leaves preferences and the live reading alone.
enum PowerHistoryRetention {
    static let recordingInterval: TimeInterval = 60
    static let maximumAge: TimeInterval = 7 * 24 * 60 * 60
    static let maximumSamples = 7 * 24 * 60
    static let hoursWindow: TimeInterval = 6 * 60 * 60
    static let daysWindow: TimeInterval = maximumAge
    /// Display bucket for the days chart. Storage still keeps every sample.
    static let daysBucket: TimeInterval = 15 * 60
    static let batchSize = 5

    static func applying(_ samples: [PowerHistorySample], now: Date) -> [PowerHistorySample] {
        guard now.timeIntervalSince1970.isFinite else { return [] }
        let cutoff = now.addingTimeInterval(-maximumAge)
        let sorted = samples.sorted { $0.timestamp < $1.timestamp }
        var merged: [PowerHistorySample] = []
        for sample in sorted where sample.isValid && sample.timestamp >= cutoff && sample.timestamp <= now {
            if let last = merged.last, last.timestamp == sample.timestamp {
                merged[merged.count - 1] = sample.filling(last)
            } else {
                merged.append(sample)
            }
        }
        if merged.count > maximumSamples {
            merged.removeFirst(merged.count - maximumSamples)
        }
        return merged
    }
}

enum PowerHistoryWindow: String, CaseIterable, Identifiable, Equatable, Sendable {
    case hours
    case days

    var id: String { rawValue }
    var title: String { self == .hours ? "6 hours" : "7 days" }
    var duration: TimeInterval {
        self == .hours ? PowerHistoryRetention.hoursWindow : PowerHistoryRetention.daysWindow
    }
    var accessibilityName: String { self == .hours ? "6 hour history" : "7 day history" }
}

enum PowerHistoryChannel: String, CaseIterable, Sendable {
    case system = "System"
    case charger = "Charger"
    case battery = "Battery"
    case cpu = "CPU"
    case gpu = "GPU"

    func value(in sample: PowerHistorySample) -> Double? {
        switch self {
        case .system: sample.systemDrawWatts
        case .charger: sample.chargerInputWatts
        case .battery: sample.batteryDeltaWatts
        case .cpu: sample.cpuEstimateWatts
        case .gpu: sample.gpuEstimateWatts
        }
    }

    var signed: Bool { self == .battery }
}

/// Compact on-disk sample. Missing channels are omitted. Battery delta is
/// signed. Charger input, system draw, and estimates are never negative.
struct PowerHistorySample: Equatable, Sendable {
    var timestamp: Date
    var batteryDeltaWatts: Double? = nil
    var chargerInputWatts: Double? = nil
    var systemDrawWatts: Double? = nil
    var cpuEstimateWatts: Double? = nil
    var gpuEstimateWatts: Double? = nil

    var isValid: Bool {
        timestamp.timeIntervalSince1970.isFinite
            && Self.finite(batteryDeltaWatts)
            && Self.nonNegative(chargerInputWatts)
            && Self.nonNegative(systemDrawWatts)
            && Self.nonNegative(cpuEstimateWatts)
            && Self.nonNegative(gpuEstimateWatts)
            && hasChannel
    }

    var hasChannel: Bool {
        batteryDeltaWatts != nil || chargerInputWatts != nil || systemDrawWatts != nil
            || cpuEstimateWatts != nil || gpuEstimateWatts != nil
    }

    /// Keeps this sample's values and fills only the channels it does not have.
    func filling(_ older: PowerHistorySample) -> PowerHistorySample {
        var copy = self
        if copy.batteryDeltaWatts == nil { copy.batteryDeltaWatts = older.batteryDeltaWatts }
        if copy.chargerInputWatts == nil { copy.chargerInputWatts = older.chargerInputWatts }
        if copy.systemDrawWatts == nil { copy.systemDrawWatts = older.systemDrawWatts }
        if copy.cpuEstimateWatts == nil { copy.cpuEstimateWatts = older.cpuEstimateWatts }
        if copy.gpuEstimateWatts == nil { copy.gpuEstimateWatts = older.gpuEstimateWatts }
        return copy
    }

    static func make(reading: PowerReading, estimate: ComponentEstimatePair?) -> PowerHistorySample? {
        guard reading.hasCurrentSample else { return nil }
        let battery = reading.capabilities.battery == .available ? reading.watts : nil
        let charger = reading.capabilities.charger == .available ? reading.chargerWatts : nil
        let system = reading.capabilities.systemDraw == .available ? reading.systemWatts : nil
        var cpu: Double?
        var gpu: Double?
        if let estimate, (try? estimate.validate()) != nil {
            cpu = estimate.cpuWatts
            gpu = estimate.gpuWatts
        }
        let sample = PowerHistorySample(
            timestamp: reading.timestamp,
            batteryDeltaWatts: battery,
            chargerInputWatts: charger,
            systemDrawWatts: system,
            cpuEstimateWatts: cpu,
            gpuEstimateWatts: gpu)
        guard sample.isValid else { return nil }
        return sample
    }

    private static func finite(_ value: Double?) -> Bool { value.map(\.isFinite) ?? true }
    private static func nonNegative(_ value: Double?) -> Bool {
        guard let value else { return true }
        return value.isFinite && value >= 0
    }
}

extension PowerHistorySample: Codable {
    enum CodingKeys: String, CodingKey {
        case timestamp = "t"
        case batteryDeltaWatts = "b"
        case chargerInputWatts = "c"
        case systemDrawWatts = "s"
        case cpuEstimateWatts = "cpu"
        case gpuEstimateWatts = "gpu"
    }
}

struct PowerHistoryChartPoint: Equatable, Identifiable, Sendable {
    var date: Date
    var watts: Double
    var channel: String
    var id: String { "\(channel)|\(date.timeIntervalSince1970)" }
}

enum PowerHistoryChartModel {
    static func points(samples: [PowerHistorySample], window: PowerHistoryWindow, now: Date) -> [PowerHistoryChartPoint] {
        guard now.timeIntervalSince1970.isFinite else { return [] }
        let start = now.addingTimeInterval(-window.duration)
        let visible = samples.filter { $0.isValid && $0.timestamp >= start && $0.timestamp <= now }
        var points: [PowerHistoryChartPoint] = []
        for channel in PowerHistoryChannel.allCases {
            switch window {
            case .hours:
                for sample in visible {
                    guard let value = channel.value(in: sample) else { continue }
                    points.append(PowerHistoryChartPoint(date: sample.timestamp, watts: value, channel: channel.rawValue))
                }
            case .days:
                var buckets: [TimeInterval: Accumulator] = [:]
                for sample in visible {
                    guard let value = channel.value(in: sample) else { continue }
                    let bucket = bucketStart(sample.timestamp)
                    var entry = buckets[bucket] ?? Accumulator()
                    entry.add(value)
                    buckets[bucket] = entry
                }
                for key in buckets.keys.sorted() {
                    guard let average = buckets[key]?.average else { continue }
                    points.append(PowerHistoryChartPoint(
                        date: Date(timeIntervalSince1970: key), watts: average, channel: channel.rawValue))
                }
            }
        }
        return points
    }

    static func accessibilitySummary(samples: [PowerHistorySample], window: PowerHistoryWindow, now: Date) -> String {
        let plotted = points(samples: samples, window: window, now: now)
        guard !plotted.isEmpty else { return "\(window.accessibilityName). No samples yet." }
        var latest: [String: Double] = [:]
        for point in plotted { latest[point.channel] = point.watts }
        let parts = PowerHistoryChannel.allCases.compactMap { channel -> String? in
            guard let value = latest[channel.rawValue] else { return nil }
            return "\(channel.rawValue) \(PowerFormatter.watts(value, signed: channel.signed))"
        }
        return ([window.accessibilityName] + parts).joined(separator: ". ")
    }

    private static func bucketStart(_ date: Date) -> TimeInterval {
        let bucket = PowerHistoryRetention.daysBucket
        return (date.timeIntervalSince1970 / bucket).rounded(.down) * bucket
    }

    private struct Accumulator {
        var sum = 0.0
        var count = 0
        mutating func add(_ value: Double) { sum += value; count += 1 }
        var average: Double? { count > 0 ? sum / Double(count) : nil }
    }
}

enum PowerHistoryLoad: Equatable, Sendable {
    case missing
    case samples([PowerHistorySample])
    case corrupt
    case failed
}

protocol PowerHistoryFileStoring: Sendable {
    func load() async -> PowerHistoryLoad
    func save(_ samples: [PowerHistorySample]) async -> ServiceFailure?
    func saveSynchronously(_ samples: [PowerHistorySample]) -> ServiceFailure?
}

struct PowerHistoryFileStore: PowerHistoryFileStoring, Sendable {
    let fileURL: URL
    private let writeLock = HistoryWriteLock()

    init(fileURL: URL) { self.fileURL = fileURL }

    static func fileURL(in supportDirectory: URL) -> URL {
        supportDirectory
            .appendingPathComponent("Watt", isDirectory: true)
            .appendingPathComponent("history.json", isDirectory: false)
    }

    /// User-domain Application Support. This is not the helper's directory
    /// and it is not a synced store.
    static func productionURL() throws -> URL {
        let support = try FileManager.default.url(
            for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        return fileURL(in: support)
    }

    func load() async -> PowerHistoryLoad {
        let url = fileURL
        return await Task.detached(priority: .utility) { Self.read(url) }.value
    }

    func save(_ samples: [PowerHistorySample]) async -> ServiceFailure? {
        let url = fileURL
        let writeLock = self.writeLock
        return await Task.detached(priority: .utility) {
            writeLock.perform { Self.write(samples, to: url) }
        }.value
    }

    func saveSynchronously(_ samples: [PowerHistorySample]) -> ServiceFailure? {
        writeLock.perform { Self.write(samples, to: fileURL) }
    }

    private static func read(_ url: URL) -> PowerHistoryLoad {
        guard FileManager.default.fileExists(atPath: url.path) else { return .missing }
        do {
            let data = try Data(contentsOf: url)
            if data.isEmpty { return .samples([]) }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            let decoded = try decoder.decode([PowerHistorySample].self, from: data)
            let valid = decoded.filter(\.isValid)
            if !decoded.isEmpty && valid.isEmpty { return .corrupt }
            return .samples(valid)
        } catch is DecodingError {
            return .corrupt
        } catch {
            return .failed
        }
    }

    private static func write(_ samples: [PowerHistorySample], to url: URL) -> ServiceFailure? {
        let directory = url.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".history-\(UUID().uuidString).tmp")
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            encoder.outputFormatting = [.sortedKeys]
            try encoder.encode(samples).write(to: temporary, options: [.atomic])
            if FileManager.default.fileExists(atPath: url.path) {
                _ = try FileManager.default.replaceItemAt(url, withItemAt: temporary)
            } else {
                try FileManager.default.moveItem(at: temporary, to: url)
            }
            var stored = url
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? stored.setResourceValues(values)
            return nil
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            return .persistence
        }
    }
}

private final class HistoryWriteLock: @unchecked Sendable {
    private let lock = NSLock()
    func perform<T>(_ body: () -> T) -> T {
        lock.lock()
        defer { lock.unlock() }
        return body()
    }
}

/// Latest samples for a quit flush. The menu-bar sampler does not wait on it.
private final class PowerHistorySnapshot: @unchecked Sendable {
    private let lock = NSLock()
    private var samples: [PowerHistorySample] = []
    private var dirty = false
    private var loaded = false
    private var retired = false

    func update(samples: [PowerHistorySample], dirty: Bool, loaded: Bool) {
        lock.lock()
        self.samples = samples
        self.dirty = dirty
        self.loaded = loaded
        lock.unlock()
    }

    var isRetired: Bool {
        lock.lock()
        defer { lock.unlock() }
        return retired
    }

    func takeForQuit() -> [PowerHistorySample]? {
        lock.lock()
        defer { lock.unlock() }
        retired = true
        guard loaded, dirty else { return nil }
        dirty = false
        return samples
    }
}

/// Owns the quit notification. Its deinit is not on the main actor, so it can
/// drop the observer token when the recorder goes away.
private final class PowerHistoryQuitFlush: @unchecked Sendable {
    private var token: NSObjectProtocol?

    init(snapshot: PowerHistorySnapshot, storage: any PowerHistoryFileStoring) {
        token = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification, object: nil, queue: .main
        ) { _ in
            guard let samples = snapshot.takeForQuit() else { return }
            _ = storage.saveSynchronously(samples)
        }
    }

    deinit {
        if let token {
            NotificationCenter.default.removeObserver(token)
        }
    }
}

/// In-memory history plus a batched file write. `record` never waits on disk.
@MainActor
final class PowerHistoryRecorder: ObservableObject {
    @Published private(set) var samples: [PowerHistorySample] = []
    @Published private(set) var failure: ServiceFailure?
    var onSamplesChanged: (@MainActor () -> Void)?

    private let storage: any PowerHistoryFileStoring
    private let clock: any WattClock
    private let snapshot = PowerHistorySnapshot()
    private var unflushed = 0
    private var loaded = false
    private var loadWaiter: CheckedContinuation<Void, Never>?
    private var loadTask: Task<Void, Never>?
    private var pendingSave: Task<Void, Never>?
    private var saveAgain = false
    private let quitFlush: PowerHistoryQuitFlush?

    init(storage: any PowerHistoryFileStoring, clock: any WattClock, observesTermination: Bool = false) {
        self.storage = storage
        self.clock = clock
        quitFlush = observesTermination ? PowerHistoryQuitFlush(snapshot: self.snapshot, storage: storage) : nil
        loadTask = Task { [weak self] in
            await self?.loadFromStorage()
        }
    }

    deinit {
        _ = quitFlush
        loadTask?.cancel()
        pendingSave?.cancel()
    }

    func waitUntilLoaded() async {
        if loaded { return }
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            if loaded {
                continuation.resume()
            } else {
                loadWaiter = continuation
            }
        }
    }

    func record(reading: PowerReading, estimate: ComponentEstimatePair?, at now: Date) {
        guard now.timeIntervalSince1970.isFinite else { return }
        guard let sample = PowerHistorySample.make(reading: reading, estimate: estimate) else { return }
        guard sample.timestamp <= now else { return }
        if let last = samples.last, sample.timestamp.timeIntervalSince(last.timestamp) < PowerHistoryRetention.recordingInterval {
            return
        }
        samples = PowerHistoryRetention.applying(samples + [sample], now: now)
        unflushed += 1
        publish()
        kickSave(force: false)
    }

    /// Fills CPU and GPU on the open interval when an estimate arrives after
    /// the system sample. Does not add a sample or a timer.
    func enrichLatest(estimate: ComponentEstimatePair, at now: Date) {
        guard (try? estimate.validate()) != nil, var last = samples.last else { return }
        let elapsed = now.timeIntervalSince(last.timestamp)
        guard elapsed >= 0, elapsed < PowerHistoryRetention.recordingInterval else { return }
        var changed = false
        if last.cpuEstimateWatts == nil {
            last.cpuEstimateWatts = estimate.cpuWatts
            changed = true
        }
        if last.gpuEstimateWatts == nil {
            last.gpuEstimateWatts = estimate.gpuWatts
            changed = true
        }
        guard changed else { return }
        samples[samples.count - 1] = last
        unflushed += 1
        publish()
        kickSave(force: false)
    }

    func flush() async {
        await waitUntilLoaded()
        kickSave(force: true)
        while let task = pendingSave {
            await task.value
            if pendingSave == nil { break }
        }
    }

    private func loadFromStorage() async {
        let result = await storage.load()
        guard !Task.isCancelled else { return }
        switch result {
        case .missing:
            failure = nil
        case .samples(let loadedSamples):
            samples = PowerHistoryRetention.applying(loadedSamples + samples, now: clock.now)
            failure = nil
        case .corrupt:
            failure = .invalidData
        case .failed:
            failure = .persistence
        }
        loaded = true
        publish()
        loadWaiter?.resume()
        loadWaiter = nil
        kickSave(force: false)
    }

    private func publish() {
        snapshot.update(samples: samples, dirty: unflushed > 0, loaded: loaded)
        onSamplesChanged?()
    }

    private func kickSave(force: Bool) {
        guard loaded, !snapshot.isRetired else { return }
        let due = force ? unflushed > 0 : unflushed >= PowerHistoryRetention.batchSize
        guard due else { return }
        if pendingSave != nil {
            saveAgain = true
            return
        }
        let captured = samples
        let dirty = unflushed
        pendingSave = Task { [weak self] in
            guard let self else { return }
            let failure = await self.storage.save(captured)
            self.finishSave(failure, dirty: dirty)
        }
    }

    private func finishSave(_ failure: ServiceFailure?, dirty: Int) {
        guard !snapshot.isRetired else {
            pendingSave = nil
            return
        }
        if let failure {
            self.failure = failure
            pendingSave = nil
            saveAgain = false
            publish()
            return
        }
        unflushed = max(0, unflushed - dirty)
        self.failure = nil
        let again = saveAgain || unflushed >= PowerHistoryRetention.batchSize
        saveAgain = false
        pendingSave = nil
        publish()
        if again && unflushed > 0 { kickSave(force: true) }
    }
}

// Battery health changes slowly. Record one observation per UTC day and keep
// a separate year-long history so high-frequency power history stays small.
struct BatteryHealthPoint: Codable, Equatable, Identifiable, Sendable {
    let timestamp: Date
    let values: BatteryHealth
    var id: Date { timestamp }
}

@MainActor
final class BatteryHealthHistory {
    static let maximumAge: TimeInterval = 365 * 86_400
    static let maximumSamples = 365
    private let fileURL: URL
    private(set) var samples: [BatteryHealthPoint] = []
    private(set) var failed = false
    private var readable = true
    private var lastPruneDay: Double?
    private var lastSaveAttempt: Date?
    private static let saveRetryInterval: TimeInterval = 5 * 60

    static func productionURL() throws -> URL {
        try PowerHistoryFileStore.productionURL().deletingLastPathComponent()
            .appendingPathComponent("battery-health.json")
    }

    init(fileURL: URL, now: Date) {
        self.fileURL = fileURL
        guard FileManager.default.fileExists(atPath: fileURL.path) else { return }
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
            guard let size = attributes[.size] as? NSNumber, size.intValue <= 256 * 1024 else {
                throw ServiceFailure.invalidData
            }
            let decoded = try JSONDecoder().decode([BatteryHealthPoint].self, from: Data(contentsOf: fileURL))
            samples = Self.retained(decoded, now: now)
            if samples != decoded { save(now: now) }
        } catch {
            readable = false
            failed = true
        }
    }

    func record(reading: PowerReading, now: Date) {
        guard now.timeIntervalSince1970.isFinite else { return }
        let day = Self.day(now)
        var changed = false
        if day != lastPruneDay {
            lastPruneDay = day
            let retained = Self.retained(samples, now: now)
            changed = retained != samples
            samples = retained
        }
        if reading.source == .system, reading.freshness == .fresh,
           reading.batteryState != .noBattery, let values = reading.batteryHealth,
           values.isValid, reading.timestamp <= now,
           now.timeIntervalSince(reading.timestamp) <= Self.maximumAge,
           reading.timestamp.timeIntervalSince1970.isFinite,
           samples.last.map({ Self.day($0.timestamp) < Self.day(reading.timestamp) }) ?? true {
            samples = Self.retained(samples + [BatteryHealthPoint(timestamp: reading.timestamp, values: values)], now: now)
            changed = true
        }
        let retryDue = failed && (lastSaveAttempt.map {
            now < $0 || now.timeIntervalSince($0) >= Self.saveRetryInterval
        } ?? true)
        if readable && (changed || retryDue) { save(now: now) }
    }

    static func retained(_ points: [BatteryHealthPoint], now: Date) -> [BatteryHealthPoint] {
        var days: [Double: BatteryHealthPoint] = [:]
        for point in points.sorted(by: { $0.timestamp < $1.timestamp }) {
            let age = now.timeIntervalSince(point.timestamp)
            guard age.isFinite, age >= 0, age <= maximumAge, point.values.isValid else { continue }
            days[day(point.timestamp)] = point
        }
        return Array(days.values.sorted(by: { $0.timestamp < $1.timestamp }).suffix(maximumSamples))
    }

    private static func day(_ date: Date) -> Double {
        (date.timeIntervalSince1970 / 86_400).rounded(.down)
    }

    // Commit the small bounded file atomically on a daily change, including
    // a coincident retention prune. Retry failures at most every five minutes
    // on normal samples, without adding a timer. Keep this synchronous so an
    // accepted observation survives even if the app quits immediately.
    private func save(now: Date) {
        lastSaveAttempt = now
        do {
            try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try JSONEncoder().encode(samples).write(to: fileURL, options: [.atomic])
            var stored = fileURL
            var values = URLResourceValues()
            values.isExcludedFromBackup = true
            try? stored.setResourceValues(values)
            failed = false
        } catch {
            failed = true
        }
    }
}
