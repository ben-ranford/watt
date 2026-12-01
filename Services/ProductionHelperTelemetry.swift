import Foundation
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
final class ProductionHelperTelemetry: ComponentTelemetryService {
    private let transport: any ComponentHelperTransport
    init(transport: any ComponentHelperTransport) { self.transport = transport }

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
