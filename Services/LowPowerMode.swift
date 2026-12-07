import Combine
import Foundation
import IOKit.ps
#if SWIFT_PACKAGE
import WattHelperShared
#endif

enum PowerProfileMode: String, Equatable, Sendable {
    case automatic = "0"
    case low = "1"
    case high = "2"
}

enum PowerModeSource: String, Equatable, Sendable {
    case battery = "Battery Power"
    case ac = "AC Power"

    static func current() -> Self? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let source = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() else { return nil }
        return Self(rawValue: source as String)
    }
}

struct LowPowerModeSnapshot: Equatable, Sendable {
    let source: PowerModeSource?
    let active: PowerProfileMode?
    let battery: PowerProfileMode?
    let ac: PowerProfileMode?
    let supportsLowOnActiveSource: Bool?

    static let unknown = Self(source: nil, active: nil, battery: nil, ac: nil, supportsLowOnActiveSource: nil)

    var canWrite: Bool {
        guard let source, let active, let battery, let ac else { return false }
        // The capability list describes one source. Both configured profiles also
        // need to expose a mode before Watt offers an all-source write.
        return supportsLowOnActiveSource == true && active == (source == .ac ? ac : battery)
    }

    func confirms(_ enabled: Bool) -> Bool {
        let expected: PowerProfileMode = enabled ? .low : .automatic
        return canWrite && active == expected && battery == expected && ac == expected
    }
}

enum SystemLowPowerMode {
    static func read() async -> LowPowerModeSnapshot {
        let before = PowerModeSource.current()
        async let active = output(["-g"])
        async let custom = output(["-g", "custom"])
        async let caps = output(["-g", "cap"])
        let outputs = await (active, custom, caps)
        guard let before, before == PowerModeSource.current() else { return .unknown }
        return parse(active: outputs.0, custom: outputs.1, capabilities: outputs.2, source: before)
    }

    private static func output(_ arguments: [String]) async -> String? {
        let result = await BoundedHelperProcess.capture(executable: "/usr/bin/pmset", arguments: arguments)
        guard result.status == .completed, result.exitStatus == 0, result.terminationConfirmed else { return nil }
        return String(data: result.stdout, encoding: .utf8)
    }

    static func parse(active: String?, custom: String?, capabilities: String?,
                      source: PowerModeSource) -> LowPowerModeSnapshot {
        let profiles = custom?.split(whereSeparator: \.isNewline) ?? []
        return LowPowerModeSnapshot(
            source: source,
            active: mode(in: active?.split(whereSeparator: \.isNewline) ?? []),
            battery: profile(.battery, in: profiles),
            ac: profile(.ac, in: profiles),
            supportsLowOnActiveSource: capability(in: capabilities, source: source)
        )
    }

    private static func profile(_ source: PowerModeSource, in lines: [Substring]) -> PowerProfileMode? {
        let headers = lines.indices.filter { lines[$0] == "\(source.rawValue):" }
        guard headers.count == 1, let start = headers.first else { return nil }
        let settings = lines[(start + 1)...].prefix { $0.first?.isWhitespace == true }
        return mode(in: settings)
    }

    private static func mode(in lines: some Sequence<Substring>) -> PowerProfileMode? {
        var modern: PowerProfileMode?
        var legacy: PowerProfileMode?
        for line in lines {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard let key = fields.first, key == "powermode" || key == "lowpowermode" else { continue }
            guard fields.count == 2, let value = PowerProfileMode(rawValue: String(fields[1])) else { return nil }
            switch key {
            case "powermode":
                guard modern == nil else { return nil }
                modern = value
            default:
                guard legacy == nil, value != .high else { return nil }
                legacy = value
            }
        }
        if let modern, let legacy, (modern == .low) != (legacy == .low) { return nil }
        return modern ?? legacy
    }

    private static func capability(in output: String?, source: PowerModeSource) -> Bool? {
        guard let output else { return nil }
        let lines = output.split(whereSeparator: \.isNewline).map { $0.split(whereSeparator: \.isWhitespace) }
            .filter { !$0.isEmpty }
        let header = "Capabilities for \(source.rawValue):".split(separator: " ")
        guard lines.first == header, lines.count > 1, lines.dropFirst().allSatisfy({ $0.count == 1 }) else { return nil }
        let lowModeRows = lines.dropFirst().filter { $0.first == "lowpowermode" }
        guard lowModeRows.count <= 1 else { return nil }
        return lowModeRows.count == 1
    }
}

@MainActor
protocol LowPowerModeHelping: AnyObject {
    func probe() async -> Bool
    func setEnabled(_ enabled: Bool) async -> Bool
}

@MainActor
final class LowPowerModeHelper: LowPowerModeHelping {
    private let transport: ProductionHelperIPC
    private let registrationAvailable: () -> Bool

    init(transport: ProductionHelperIPC, registrationAvailable: @escaping () -> Bool) {
        self.transport = transport
        self.registrationAvailable = registrationAvailable
    }

    func probe() async -> Bool {
        await send(.lowPowerModeCapability)
    }

    func setEnabled(_ enabled: Bool) async -> Bool {
        await send(.setLowPowerMode, enabled: enabled)
    }

    private func send(_ command: HelperCommand, enabled: Bool? = nil) async -> Bool {
        do {
            try Task.checkCancellation()
            guard registrationAvailable() else { return false }
            if transport.daemonInstance == nil { try await transport.handshake() }
            try Task.checkCancellation()
            guard registrationAvailable() else { return false }
            let reply = try await transport.request(.init(command: command, generation: UUID(), lowPowerModeEnabled: enabled))
            return reply.status == .ready
        } catch {
            // An older helper can reply with empty data. Only this feature
            // connection is invalidated. The sampler keeps its own connection.
            return false
        }
    }
}

@MainActor
final class LowPowerModeModel: ObservableObject {
    enum Control: Equatable {
        case checking, unknown, unsupported, helperRequired, ready
        case applying(Bool), failed(Bool)
    }

    struct Presentation: Equatable {
        var active: PowerProfileMode?
        var control: Control = .checking
        var showsSetup = false

        var canToggle: Bool { control == .ready && active != nil }
        var isApplying: Bool {
            if case .applying = control { return true }
            return false
        }
    }

    @Published private(set) var presentation = Presentation()
    private let read: @Sendable () async -> LowPowerModeSnapshot
    private var helper: (any LowPowerModeHelping)?
    private var refreshTask: Task<Void, Never>?
    private var observation = UUID()
    var onWriteFailed: () -> Void = {}

    init(read: @escaping @Sendable () async -> LowPowerModeSnapshot = SystemLowPowerMode.read) {
        self.read = read
    }

    func attachHelper(_ helper: any LowPowerModeHelping) {
        self.helper = helper
        systemDidChange()
    }

    func showHelperSetup() {
        update(active: presentation.active, showsSetup: true)
    }

    func systemDidChange() {
        invalidateRefresh()
        let control: Control
        switch presentation.control {
        case .applying, .failed: control = presentation.control
        default: control = .checking
        }
        update(active: nil, control: control)
        refresh()
    }

    @discardableResult
    func refresh() -> Task<Void, Never>? {
        guard !presentation.isApplying else { return nil }
        if let refreshTask { return refreshTask }
        let observation = self.observation
        let read = self.read
        let task = Task { [weak self] in
            let snapshot = await read()
            guard let self, self.observation == observation else { return }
            self.update(active: snapshot.active)
            if case .failed = self.presentation.control, !self.presentation.showsSetup {
                self.refreshTask = nil
                return
            }
            let control = await self.control(for: snapshot)
            guard self.observation == observation else { return }
            self.refreshTask = nil
            let needsSetup = self.presentation.showsSetup && control == .helperRequired
            if case .failed = self.presentation.control {
                self.update(active: snapshot.active, showsSetup: needsSetup)
            } else {
                self.update(active: snapshot.active, control: control, showsSetup: needsSetup)
            }
        }
        refreshTask = task
        return task
    }

    func toggle() async {
        guard presentation.canToggle, let active = presentation.active else { return }
        await apply(active != .low)
    }

    func retry() async {
        guard case .failed(let enabled) = presentation.control else { return }
        await apply(enabled)
    }

    private func apply(_ enabled: Bool) async {
        guard !presentation.isApplying else { return }
        invalidateRefresh()
        update(active: nil, control: .applying(enabled), showsSetup: false)
        let startingObservation = observation
        let before = await read()
        let canWrite = await control(for: before)
        guard startingObservation == observation, canWrite == .ready, let helper, !Task.isCancelled else {
            let unchanged = startingObservation == observation
            let needsSetup = unchanged && canWrite == .helperRequired
            update(active: unchanged ? before.active : nil, control: .failed(enabled), showsSetup: needsSetup)
            onWriteFailed()
            if !unchanged { refresh() }
            return
        }
        let written = await helper.setEnabled(enabled)
        let readbackObservation = observation
        let after = await read()
        let current = readbackObservation == observation
        let confirmed = written && current && after.confirms(enabled) && !Task.isCancelled
        update(active: current ? after.active : nil, control: confirmed ? .ready : .failed(enabled))
        if !confirmed { onWriteFailed() }
        if !current { refresh() }
    }

    private func control(for snapshot: LowPowerModeSnapshot) async -> Control {
        if snapshot.supportsLowOnActiveSource == false { return .unsupported }
        guard snapshot.canWrite else { return .unknown }
        return await helper?.probe() == true ? .ready : .helperRequired
    }

    private func invalidateRefresh() {
        observation = UUID()
        refreshTask?.cancel()
        refreshTask = nil
    }

    private func update(active: PowerProfileMode?, control: Control? = nil, showsSetup: Bool? = nil) {
        let next = Presentation(active: active, control: control ?? presentation.control,
                                showsSetup: showsSetup ?? presentation.showsSetup)
        if next != presentation { presentation = next }
    }
}
