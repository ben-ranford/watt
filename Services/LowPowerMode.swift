import Combine
import Darwin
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
    let batterySupportsLow: Bool?
    let acSupportsLow: Bool?

    static let unknown = Self(source: nil, active: nil, battery: nil, ac: nil,
                              batterySupportsLow: nil, acSupportsLow: nil)

    var canWrite: Bool {
        batterySupportsLow == true && acSupportsLow == true
            && source != nil && active != nil && battery != nil && ac != nil
    }

    func confirms(_ enabled: Bool) -> Bool {
        let expected: PowerProfileMode = enabled ? .low : .automatic
        return canWrite && active == expected && battery == expected && ac == expected
    }
}

enum SystemLowPowerMode {
    static func read() async -> LowPowerModeSnapshot {
        await read(source: PowerModeSource.current, output: output, supportedProfiles: supportedProfiles)
    }

    static func read(source: @Sendable () -> PowerModeSource?, output: @Sendable ([String]) async -> String?,
                     supportedProfiles: @Sendable () -> (battery: Bool?, ac: Bool?)) async -> LowPowerModeSnapshot {
        let before = source()
        let active = await output(["-g"])
        let capabilities = supportedProfiles()
        // Read custom settings last so an inactive-profile edit during the
        // active read cannot pass verification with an earlier preference.
        let custom = await output(["-g", "custom"])
        guard let before, before == source() else { return .unknown }
        return parse(active: active, custom: custom, source: before,
                     batterySupportsLow: capabilities.battery, acSupportsLow: capabilities.ac)
    }

    private static func supportedProfiles() -> (battery: Bool?, ac: Bool?) {
        // pmset checks this IOKit function independently for both profiles.
        // The symbol is exported but is absent from public SDK headers.
        typealias FeatureIsAvailable = @convention(c) (CFString, CFString) -> Bool
        guard let kit = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_LAZY | RTLD_LOCAL) else {
            return (nil, nil)
        }
        defer { dlclose(kit) }
        guard let symbol = dlsym(kit, "IOPMFeatureIsAvailable") else { return (nil, nil) }
        let query = unsafeBitCast(symbol, to: FeatureIsAvailable.self)
        let feature = "LowPowerMode" as CFString
        return (query(feature, PowerModeSource.battery.rawValue as CFString),
                query(feature, PowerModeSource.ac.rawValue as CFString))
    }

    private static func output(_ arguments: [String]) async -> String? {
        let result = await BoundedHelperProcess.capture(executable: "/usr/bin/pmset", arguments: arguments)
        guard result.status == .completed, result.exitStatus == 0, result.terminationConfirmed else { return nil }
        return String(data: result.stdout, encoding: .utf8)
    }

    static func parse(active: String?, custom: String?, source: PowerModeSource,
                      batterySupportsLow: Bool?, acSupportsLow: Bool?) -> LowPowerModeSnapshot {
        let profiles = custom?.split(whereSeparator: \.isNewline) ?? []
        let battery = profile(.battery, in: profiles)
        let ac = profile(.ac, in: profiles)
        let selectedProfile = source == .ac ? ac : battery
        let reportedActive = mode(in: active?.split(whereSeparator: \.isNewline) ?? [])
        let confirmedActive = selectedProfile == nil || selectedProfile == reportedActive ? reportedActive : nil
        return LowPowerModeSnapshot(source: source, active: confirmedActive, battery: battery, ac: ac,
                                    batterySupportsLow: batterySupportsLow, acSupportsLow: acSupportsLow)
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
}

enum LowPowerModeHelperAvailability: Equatable {
    case available, unavailable, requiresUpdate
}

@MainActor
protocol LowPowerModeHelping: AnyObject {
    func probe() async -> LowPowerModeHelperAvailability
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

    func probe() async -> LowPowerModeHelperAvailability {
        do {
            return try await send(.lowPowerModeCapability) == .ready ? .available : .unavailable
        } catch HelperTransportFailure.unsupportedFeature {
            return .requiresUpdate
        } catch {
            return .unavailable
        }
    }

    func setEnabled(_ enabled: Bool) async -> Bool {
        (try? await send(.setLowPowerMode, enabled: enabled)) == .ready
    }

    private func send(_ command: HelperCommand, enabled: Bool? = nil) async throws -> HelperReplyStatus {
        try Task.checkCancellation()
        guard registrationAvailable() else { return .unavailable }
        if transport.daemonInstance == nil { try await transport.handshake() }
        try Task.checkCancellation()
        guard registrationAvailable() else { return .unavailable }
        return try await transport.request(.init(command: command, generation: UUID(), lowPowerModeEnabled: enabled)).status
    }
}

@MainActor
final class LowPowerModeModel: ObservableObject {
    enum Control: Equatable {
        case checking, unknown, unsupported, helperRequired, helperUpdateRequired, ready
        case applying(Bool), failed(Bool)

        var needsHelper: Bool { self == .helperRequired || self == .helperUpdateRequired }
    }

    struct Presentation: Equatable {
        var active: PowerProfileMode?
        var control: Control = .checking
        var showsSetup = false
        var requestedEnabled: Bool?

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
    private var helperGeneration = UUID()
    private var requestedEnabled: Bool?
    var onWriteFailed: () -> Void = {}

    init(read: @escaping @Sendable () async -> LowPowerModeSnapshot = SystemLowPowerMode.read) {
        self.read = read
    }

    func attachHelper(_ helper: (any LowPowerModeHelping)?) {
        self.helper = helper
        helperGeneration = UUID()
        systemDidChange()
    }

    func showHelperSetup() {
        guard presentation.control.needsHelper else { return }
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
            if case .failed = self.presentation.control {
                self.refreshTask = nil
                return
            }
            let control = await self.control(for: snapshot)
            guard self.observation == observation else { return }
            self.refreshTask = nil
            if control == .ready, self.presentation.showsSetup, let intended = self.requestedEnabled {
                self.update(active: snapshot.active, control: .failed(intended), showsSetup: false)
            } else {
                self.update(active: snapshot.active, control: control,
                            showsSetup: self.presentation.showsSetup && control.needsHelper)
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
        requestedEnabled = enabled
        invalidateRefresh()
        update(active: nil, control: .applying(enabled), showsSetup: false)
        let startingObservation = observation
        let startingHelper = helperGeneration
        let before = await read()
        let canWrite = await control(for: before)
        if discardReplacedHelper(startingHelper, active: nil) { return }
        guard startingObservation == observation, canWrite == .ready, let helper, !Task.isCancelled else {
            let unchanged = startingObservation == observation
            let needsSetup = unchanged && canWrite.needsHelper
            update(active: unchanged ? before.active : nil, control: needsSetup ? canWrite : .failed(enabled),
                   showsSetup: needsSetup)
            onWriteFailed()
            if !unchanged { refresh() }
            return
        }
        let written = await helper.setEnabled(enabled)
        var readbackObservation = observation
        var after = await read()
        if written && (readbackObservation != observation || !after.confirms(enabled)), !Task.isCancelled {
            // A notification or mismatched profile can arrive during verification.
            // Give the new state one more bounded read without repeating the write.
            readbackObservation = observation
            after = await read()
        }
        let current = readbackObservation == observation
        if discardReplacedHelper(startingHelper, active: current ? after.active : nil) { return }
        let confirmed = written && current && after.confirms(enabled) && !Task.isCancelled
        if confirmed { requestedEnabled = nil }
        update(active: current ? after.active : nil, control: confirmed ? .ready : .failed(enabled))
        if !confirmed { onWriteFailed() }
        if !current { refresh() }
    }

    private func discardReplacedHelper(_ startingHelper: UUID, active: PowerProfileMode?) -> Bool {
        guard startingHelper != helperGeneration else { return false }
        requestedEnabled = nil
        update(active: active, control: .checking)
        refresh()
        return true
    }

    private func control(for snapshot: LowPowerModeSnapshot) async -> Control {
        if snapshot.batterySupportsLow == false || snapshot.acSupportsLow == false { return .unsupported }
        guard snapshot.canWrite else { return .unknown }
        switch await helper?.probe() {
        case .available: return .ready
        case .requiresUpdate: return .helperUpdateRequired
        case .unavailable, nil: return .helperRequired
        }
    }

    private func invalidateRefresh() {
        observation = UUID()
        refreshTask?.cancel()
        refreshTask = nil
    }

    private func update(active: PowerProfileMode?, control: Control? = nil, showsSetup: Bool? = nil) {
        let next = Presentation(active: active, control: control ?? presentation.control,
                                showsSetup: showsSetup ?? presentation.showsSetup, requestedEnabled: requestedEnabled)
        if next != presentation { presentation = next }
    }
}
