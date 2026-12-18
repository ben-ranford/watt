import AppKit
import Foundation
import CoreFoundation
import os
#if SWIFT_PACKAGE
import WattHelperShared
#endif

enum ComponentDiagnostics {
    private static let log = Logger(subsystem: "io.github.ben-ranford.watt", category: "components")

    static func sampleReply(status: String, capture: String) {
        log.notice("component sample reply \(status, privacy: .public) capture \(capture, privacy: .public)")
    }

    static func rows(_ action: String) {
        log.notice("component rows \(action, privacy: .public)")
    }

    static func preference(on: Bool, reason: String) {
        let state = on ? "on" : "off"
        log.notice("components preference \(state, privacy: .public) \(reason, privacy: .public)")
    }
}

@MainActor
protocol ComponentHelperTransport {
    func connect() async throws -> HelperPeer
    func request(_ request: HelperRequest) async throws -> HelperReply
}

extension ProductionHelperIPC: ComponentHelperTransport {}

/// Connection health is independent of source validation. Raw capture is never a reading.
@MainActor
final class ProductionHelperTelemetry: AppEnergyTelemetryService {
    private let transport: any ComponentHelperTransport
    init(transport: any ComponentHelperTransport) { self.transport = transport }

    func sampleAppEnergy() async -> AppEnergyImpact {
        let isolated: ProductionHelperIPC?
        if let production = transport as? ProductionHelperIPC {
            guard let connection = production.isolatedConnection() else { return .unavailable }
            isolated = connection
        } else {
            isolated = nil
        }
        let samplingTransport: any ComponentHelperTransport = isolated ?? transport
        defer { isolated?.invalidate() }
        do {
            _ = try await samplingTransport.connect()
            try Task.checkCancellation()
            let ping = try await samplingTransport.request(.init(command: .ping, generation: UUID()))
            guard ping.status == .ready else { return .unavailable }
            guard let build = Int(ping.build), build >= 1_006_000 else { return .helperUpdateRequired }
            try Task.checkCancellation()
            let before = AppEnergyDecoder.runningApplications()
            let reply = try await samplingTransport.request(.init(command: .appEnergySample, generation: UUID()))
            try Task.checkCancellation()
            guard reply.build == ping.build, reply.daemonInstance == ping.daemonInstance else { return .unavailable }
            if reply.status == .busy { return .busy }
            let after = AppEnergyDecoder.runningApplications()
            let result = await Task.detached(priority: .utility) {
                AppEnergyDecoder.decode(reply, before: before, after: after)
            }.value
            try Task.checkCancellation()
            return result
        } catch { return .unavailable }
    }

    func sampleComponents() async -> ServiceOutcome<ComponentEstimatePair> {
        do {
            _ = try await transport.connect()
            guard !Task.isCancelled else { return .failure(.cancelled) }
            let reply = try await transport.request(.init(command: .sample, generation: UUID()))
            guard !Task.isCancelled else { return .failure(.cancelled) }
            let capture = reply.capture.map { $0.status.rawValue } ?? "none"
            ComponentDiagnostics.sampleReply(status: reply.status.rawValue, capture: capture)
            return PowerMetricsComponentDecoder.estimate(from: reply)
        } catch { return .failure(.disconnected) }
    }
}


/// Relative platform-weighted energy impact from powermetrics, never an estimate of watts.
struct AppEnergyRow: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
    let score: Double
}

enum AppEnergyImpact: Equatable, Sendable {
    case measuring, busy, helperUpdateRequired, helperUnavailable, unavailable
    case ranked([AppEnergyRow], coverage: Coverage)

    enum Coverage: Equatable, Sendable { case appCoalitions, mainProcesses }
}

enum AppEnergyDecoder {
    struct Application: Equatable, Sendable {
        let bundleID: String
        let name: String
        let pid: pid_t
        let launchedAt: Date
    }

    @MainActor static func runningApplications() -> [Application] {
        NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier,
                  let name = app.localizedName, let date = app.launchDate else { return nil }
            return .init(bundleID: id, name: name, pid: app.processIdentifier, launchedAt: date)
        }
    }

    // Coalition names/scores are corroborated by Chromium's power tooling.
    // https://chromium.googlesource.com/chromium/src/+/41162d4fd62a511bca22a9819be811d043f4dd49/tools/mac/power/analyze.py
    // Public task fixture confirms the pid and energy_impact[_per_s] fields:
    // https://github.com/elentok/blf/blob/main/internal/power/testdata/powermetrics.plist
    // Require actual membership evidence to use a coalition score. Otherwise
    // use direct main-process PID measurements only, with explicitly narrower coverage.
    static func decode(_ reply: HelperReply, before: [Application], after: [Application]) -> AppEnergyImpact {
        guard reply.command == .appEnergySample, reply.status == .sourceUnvalidated,
              let capture = reply.capture, capture.status == .completed,
              capture.terminationConfirmed, capture.exitStatus == 0,
              let failedPathPIDs = ignorablePathLookupDiagnostics(capture.stderr),
              capture.startedAt.timeIntervalSince1970.isFinite,
              capture.duration.isFinite, capture.duration >= 4.5, capture.duration < HelperLimits.appEnergyRuntimeSeconds,
              capture.stdout.count + capture.stderr.count <= HelperLimits.appEnergyCaptureBytes,
              let root = plist(capture.stdout), isDeltaSample(root),
              let elapsed = number(root["elapsed_ns"]), elapsed >= 4_500_000_000, elapsed <= 9_000_000_000,
              elapsed / 1_000_000_000 <= capture.duration + 0.1 else { return .unavailable }

        let stable = before.filter { app in
            !failedPathPIDs.contains(Int(app.pid)) && app.launchedAt <= capture.startedAt && after.contains(app) &&
                before.filter { $0.bundleID == app.bundleID }.count == 1 &&
                after.filter { $0.bundleID == app.bundleID }.count == 1
        }
        if let coalitions = root["coalitions"] as? [[String: Any]],
           let scores = coalitionScores(coalitions, stable: stable, failedPathPIDs: failedPathPIDs), !scores.isEmpty {
            return ordered(scores, coverage: .appCoalitions)
        }

        // Some tool versions expose per-process rows within each coalition.
        // Never combine aggregate coalition values and main-process scores.
        let tasks = root["tasks"] as? [[String: Any]]
            ?? (root["coalitions"] as? [[String: Any]])?.flatMap { $0["tasks"] as? [[String: Any]] ?? [] }
        guard let tasks, let scores = taskScores(tasks, stable: stable), !scores.isEmpty else { return .unavailable }
        return ordered(scores, coverage: .mainProcesses)
    }

    private static func ordered(_ rows: [AppEnergyRow], coverage: AppEnergyImpact.Coverage) -> AppEnergyImpact {
        let ranked = rows.sorted { lhs, rhs in
            lhs.score == rhs.score ? lhs.id < rhs.id : lhs.score > rhs.score
        }
        return .ranked(Array(ranked.prefix(5)), coverage: coverage)
    }

    private static func coalitionScores(_ coalitions: [[String: Any]], stable: [Application],
                                        failedPathPIDs: Set<Int>) -> [AppEnergyRow]? {
        guard let metric = scoreField(coalitions) else { return nil }
        var membership: [Int: Int] = [:]
        for coalition in coalitions {
            guard let tasks = coalition["tasks"] as? [[String: Any]] else { return nil }
            for task in tasks {
                guard let pid = processID(task["pid"]) else { continue }
                membership[pid, default: 0] += 1
            }
        }
        return stable.compactMap { app in
            let matching = coalitions.filter { $0["name"] as? String == app.bundleID }
            guard matching.count == 1, membership[Int(app.pid)] == 1,
                  let coalition = matching.first,
                  let tasks = coalition["tasks"] as? [[String: Any]],
                  tasks.contains(where: { processID($0["pid"]) == Int(app.pid) }),
                  !tasks.contains(where: { processID($0["pid"]).map(failedPathPIDs.contains) == true }),
                  let score = number(coalition[metric]), score > 0 else { return nil }
            return .init(id: app.bundleID, name: app.name, score: score)
        }
    }

    private static func taskScores(_ tasks: [[String: Any]], stable: [Application]) -> [AppEnergyRow]? {
        guard let metric = scoreField(tasks) else { return nil }
        return stable.compactMap { app in
            let matching = tasks.filter { processID($0["pid"]) == Int(app.pid) }
            guard matching.count == 1, let score = number(matching[0][metric]), score > 0 else { return nil }
            return .init(id: app.bundleID, name: app.name, score: score)
        }
    }

    private static func scoreField(_ rows: [[String: Any]]) -> String? {
        guard !rows.isEmpty else { return nil }
        return ["energy_impact_per_s", "energy_impact"].first { key in
            rows.allSatisfy { (number($0[key]) ?? -1) >= 0 }
        }
    }

    // Real macOS 27 sampler output includes benign path lookup diagnostics for
    // individual short-lived or uncatalogued tasks, even with exit status 0
    // and complete coalition and score fields. Never accept other diagnostics
    // or attribute a warned PID (including a warned coalition member).
    private static func ignorablePathLookupDiagnostics(_ data: Data) -> Set<Int>? {
        guard data.count <= 4_096, let text = String(data: data, encoding: .utf8) else { return nil }
        var failed = Set<Int>()
        for line in text.split(whereSeparator: \.isNewline) {
            let fields = line.split(separator: " ", omittingEmptySubsequences: false)
            guard fields.count == 3, fields[0] == "proc_pidpath", fields[2] == "failed(0)",
                  let pid = Int(fields[1]), pid >= 0, pid <= Int(Int32.max) else { return nil }
            failed.insert(pid)
        }
        return failed
    }

    private static func isDeltaSample(_ root: [String: Any]) -> Bool {
        guard let value = root["is_delta"] else { return true }
        guard let flag = value as? NSNumber, CFGetTypeID(flag) == CFBooleanGetTypeID() else { return false }
        return flag.boolValue
    }

    private static func processID(_ raw: Any?) -> Int? {
        guard let value = number(raw), value > 0, value <= Double(Int32.max),
              value.rounded(.towardZero) == value else { return nil }
        return Int(value)
    }

    private static func plist(_ bytes: Data) -> [String: Any]? {
        func parse(_ frame: Data) -> [String: Any]? {
            guard !frame.isEmpty else { return nil }
            if frame.starts(with: Data("bplist00".utf8)) {
                // A binary plist trailer identifies the end of its offset table.
                // Reject concatenated frames even if the formatter tolerates them.
                guard frame.count >= 40 else { return nil }
                let trailer = Array(frame.suffix(32))
                func integer(_ offset: Int) -> UInt64 {
                    trailer[offset..<(offset + 8)].reduce(0) { ($0 << 8) | UInt64($1) }
                }
                let width = UInt64(trailer[6]), count = integer(8), offset = integer(24)
                let (length, overflow) = count.multipliedReportingOverflow(by: width)
                let (end, sumOverflow) = offset.addingReportingOverflow(length)
                guard (1...8).contains(width), count > 0, offset >= 8,
                      !overflow, !sumOverflow, end == UInt64(frame.count - 32) else { return nil }
            } else {
                guard let text = String(data: frame, encoding: .utf8) else { return nil }
                let upper = text.uppercased()
                let parts = upper.components(separatedBy: "</PLIST>")
                guard !upper.contains("<!ENTITY"), !upper.contains("\0"), parts.count == 2,
                      parts[1].trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
            }
            return (try? PropertyListSerialization.propertyList(from: frame, format: nil)) as? [String: Any]
        }
        if let direct = parse(bytes) { return direct }
        return bytes.last == 0 ? parse(Data(bytes.dropLast())) : nil
    }

    private static func number(_ raw: Any?) -> Double? {
        guard let value = raw as? NSNumber, CFGetTypeID(value) != CFBooleanGetTypeID(),
              value.doubleValue.isFinite else { return nil }
        return value.doubleValue
    }
}
