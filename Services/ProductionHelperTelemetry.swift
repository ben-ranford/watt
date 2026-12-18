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
        do {
            _ = try await transport.connect()
            try Task.checkCancellation()
            let ping = try await transport.request(.init(command: .ping, generation: UUID()))
            guard ping.status == .ready else { return .unavailable }
            guard let build = Int(ping.build), build >= 1_006_000 else { return .helperUpdateRequired }
            try Task.checkCancellation()
            let before = AppEnergyDecoder.runningApplications()
            let reply = try await transport.request(.init(command: .appEnergySample, generation: UUID()))
            try Task.checkCancellation()
            guard reply.build == ping.build, reply.daemonInstance == ping.daemonInstance else { return .unavailable }
            if reply.status == .busy { return .busy }
            return AppEnergyDecoder.decode(reply, before: before, after: AppEnergyDecoder.runningApplications())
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
struct AppEnergyRow: Identifiable, Equatable {
    let id: String
    let name: String
    let score: Double
}

enum AppEnergyImpact: Equatable {
    case measuring, busy, helperUpdateRequired, helperUnavailable, unavailable
    case ranked([AppEnergyRow])
}

enum AppEnergyDecoder {
    struct Application: Equatable {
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

    // Schema used by powermetrics coalitions and Chromium's public power tooling:
    // https://chromium.googlesource.com/chromium/src/+/41162d4fd62a511bca22a9819be811d043f4dd49/tools/mac/power/analyze.py
    static func decode(_ reply: HelperReply, before: [Application], after: [Application]) -> AppEnergyImpact {
        guard reply.command == .appEnergySample, reply.status == .sourceUnvalidated,
              let capture = reply.capture, capture.status == .completed,
              capture.terminationConfirmed, capture.exitStatus == 0, capture.stderr.isEmpty,
              capture.duration.isFinite, capture.duration >= 4.5, capture.duration < HelperLimits.appEnergyRuntimeSeconds,
              capture.stdout.count <= HelperLimits.captureBytes else { return .unavailable }
        guard let root = plist(capture.stdout),
              let elapsed = number(root["elapsed_ns"]), elapsed >= 4_500_000_000, elapsed <= 9_000_000_000,
              elapsed / 1_000_000_000 <= capture.duration + 0.1,
              let coalitions = root["coalitions"] as? [[String: Any]], !coalitions.isEmpty else { return .unavailable }
        let metrics = ["energy_impact", "energy_impact_per_s"]
        guard let metric = metrics.first(where: { key in coalitions.allSatisfy { $0[key] != nil } }) else {
            return .unavailable
        }
        if let total = root["all_tasks"] as? [String: Any], total[metric] != nil {
            guard let overall = number(total[metric]), overall > 0 else { return .unavailable }
        }
        var scores: [String: Double] = [:]
        var duplicates = Set<String>()
        for coalition in coalitions {
            guard let name = coalition["name"] as? String, !name.isEmpty,
                  let score = number(coalition[metric]), score >= 0 else { return .unavailable }
            // Duplicate names cannot identify an individual application reliably.
            if scores[name] != nil { duplicates.insert(name) }
            scores[name] = score
        }
        let stable = before.filter { app in
            app.launchedAt <= capture.startedAt && after.contains(app) &&
                before.filter { $0.bundleID == app.bundleID }.count == 1 &&
                after.filter { $0.bundleID == app.bundleID }.count == 1
        }
        let ranked = stable.compactMap { app -> AppEnergyRow? in
            guard !duplicates.contains(app.bundleID), let score = scores[app.bundleID], score > 0 else { return nil }
            return .init(id: app.bundleID, name: app.name, score: score)
        }.sorted { lhs, rhs in
            lhs.score == rhs.score ? lhs.id < rhs.id : lhs.score > rhs.score
        }
        return ranked.isEmpty ? .unavailable : .ranked(Array(ranked.prefix(5)))
    }

    private static func plist(_ bytes: Data) -> [String: Any]? {
        func parse(_ frame: Data) -> [String: Any]? {
            guard !frame.isEmpty else { return nil }
            if !frame.starts(with: Data("bplist00".utf8)) {
                guard let text = String(data: frame, encoding: .utf8) else { return nil }
                let upper = text.uppercased()
                guard !upper.contains("<!ENTITY"), !upper.contains("\0"),
                      upper.components(separatedBy: "</PLIST>").count == 2 else { return nil }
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
