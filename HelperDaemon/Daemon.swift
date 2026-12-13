import Darwin
import Foundation
import Security
#if SWIFT_PACKAGE
import WattHelperShared
import WattHelperRuntime
#endif

private final class Session: NSObject, WattHelperXPC, @unchecked Sendable {
    private let coordinator: HelperSamplerCoordinator
    private let instance: UUID
    private let administration: HelperAdministrationEngine?
    private let lock = NSLock()
    private var pending = 0
    init(coordinator: HelperSamplerCoordinator, instance: UUID, administration: HelperAdministrationEngine? = nil) {
        self.coordinator = coordinator
        self.instance = instance
        self.administration = administration
    }

    func exchange(_ data: Data, withReply reply: @escaping @Sendable (Data) -> Void) {
        guard let request = try? HelperWire.decodeRequest(data) else { reply(Data()); return }
        let admitted = lock.withLock {
            guard pending < 4 else { return false }
            pending += 1
            return true
        }
        guard admitted else { reply(Data()); return }
        Task {
            defer { lock.withLock { pending -= 1 } }
            var capture: HelperCapture?
            let status: HelperReplyStatus
            switch request.command {
            case .ping: status = .ready
            case .prepareUpdate:
                if request.isAdmitted {
                    await coordinator.stop()
                    status = .preparingUpdate
                } else {
                    status = .unavailable
                }
            case .sample:
                // Raw plist only. PowerMetricsComponentDecoder owns schema, units, and range.
                capture = await coordinator.capture()
                status = capture == nil ? .busy : .sourceUnvalidated
            case .diagnosticCapture:
                capture = await coordinator.capture()
                status = capture == nil ? .busy : .sourceUnvalidated
            case .prepareAdministration, .removeHelper, .updateHelper:
                // No administration engine means this process is not the root helper
                // for a protected record. Refuse, and do not launch anything.
                status = administration?.handle(request).replyStatus ?? .administrationRefused
            }
            let response = HelperReply(request: request, build: HelperIdentity.build, daemonInstance: instance,
                                       status: status, capture: capture)
            reply((try? HelperWire.encode(response)) ?? Data())
        }
    }
}

private final class ListenerDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    let coordinator = HelperSamplerCoordinator()
    let instance = UUID()
    let policy: HelperTrustPolicy
    let administration: HelperAdministrationEngine?
    private let lock = NSLock()
    private var connections: [UUID: NSXPCConnection] = [:]
    init(policy: HelperTrustPolicy, administration: HelperAdministrationEngine? = nil) {
        self.policy = policy
        self.administration = administration
    }

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        let id = UUID()
        let admitted = lock.withLock {
            guard connections.count < 8 else { return false }
            connections[id] = connection
            return true
        }
        guard admitted else { return false }
        guard let requirement = try? policy.appRequirement else { remove(id); return false }
        // macOS 13+ checks this requirement inside XPC before the connection is
        // established. Release builds pin the installed app's cdhash. Certificate
        // mode is only the Apple Development configuration. A stale or missing
        // pin rejects the caller; it is never replaced with an identifier-only
        // requirement. The listener sets the same requirement before resume.
        connection.setCodeSigningRequirement(requirement)
        connection.exportedInterface = NSXPCInterface(with: WattHelperXPC.self)
        connection.exportedObject = Session(coordinator: coordinator, instance: instance, administration: administration)
        connection.invalidationHandler = { [weak self] in self?.remove(id) }
        connection.interruptionHandler = { [weak connection] in connection?.invalidate() }
        connection.resume()
        return true
    }

    private func remove(_ id: UUID) { _ = lock.withLock { connections.removeValue(forKey: id) } }
}

@main
struct WattHelperMain {
    static func main() {
        do {
            #if DEBUG
            if let recordPath = ProcessInfo.processInfo.environment["WATT_HELPER_TEST_RECORD"] {
                try runPinnedTestListener(recordPath: recordPath)
                return
            }
            #endif
            let policy = try HelperTrustPolicy.configuredHelperProcess()
            let administration = Self.administrationEngine(for: policy)
            let delegate = ListenerDelegate(policy: policy, administration: administration)
            let listener = NSXPCListener(machServiceName: HelperIdentity.machService)
            listener.setConnectionCodeSigningRequirement(try policy.appRequirement)
            listener.delegate = delegate
            listener.resume()
            withExtendedLifetime(delegate) { RunLoop.current.run() }
        } catch {
            // An absent or invalid protected record never permits a privileged listener.
            fputs("WattHelper: validated trust configuration required\n", stderr)
            #if DEBUG
            fputs("WattHelper: \(error)\n", stderr)
            #endif
            exit(78)
        }
    }

    /// Rewrites the Watt? right on every launch, then serves removal and update
    /// only for a protected record. Certificate development builds do not run
    /// the protected installer from XPC.
    private static func administrationEngine(for policy: HelperTrustPolicy) -> HelperAdministrationEngine? {
        guard case .protectedInstallation(let record) = policy else { return nil }
        _ = HelperAdministrationAuthority.installRight(comment: HelperAdministrationRight.removeDescription)
        return HelperAdministrationEngine(record: record, dependencies: .live(record: record))
    }

    #if DEBUG
    /// Debug tests can ask for replies when a caller-owned record matches this
    /// process. Release builds do not compile this path, and it never registers
    /// the privileged mach service. An XPC endpoint cannot be archived for another
    /// process, so the test passes the request and reply as files.
    private static func runPinnedTestListener(recordPath: String) throws {
        let recordURL = try ownedRegularFile(recordPath)
        let record = try ProtectedHelperRecord.read(at: recordURL, requiredOwner: geteuid())
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { throw ProtectedTrustError.invalidCode }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { throw ProtectedTrustError.invalidCode }
        var requirement: SecRequirement?
        let policy = HelperTrustPolicy.protectedInstallation(record)
        guard SecRequirementCreateWithString(try policy.helperRequirement as CFString, [], &requirement) == errSecSuccess,
              let requirement,
              SecStaticCodeCheckValidity(staticCode, SecCSFlags(rawValue: kSecCSStrictValidate), requirement) == errSecSuccess else {
            throw ProtectedTrustError.invalidCode
        }
        // The record has to name this executable's slice hashes, the same check the app uses when it writes one.
        guard let executable = Bundle.main.executableURL else { throw ProtectedTrustError.invalidCode }
        let ownHashes = try ExactCodeIdentity.allHashes(at: executable, identifier: HelperIdentity.helperIdentifier)
        guard Set(ownHashes) == Set(record.helperHashes) else { throw ProtectedTrustError.invalidCode }
        try confirmPinnedAdmission(policy: policy, executable: executable)
        let environment = ProcessInfo.processInfo.environment
        let fixture = environment["WATT_HELPER_TEST_FIXTURE"]
        let sequence = environment["WATT_HELPER_TEST_SEQUENCE"]
        let request = environment["WATT_HELPER_TEST_REQUEST"]
        let reply = environment["WATT_HELPER_TEST_REPLY"]
        let modes = [fixture, sequence, request].compactMap { $0 }
        guard modes.count == 1 else { throw ProtectedTrustError.unsafePath }
        if let fixture {
            guard let reply else { throw ProtectedTrustError.unsafePath }
            try absoluteUserPath(reply)
            try runPinnedFixture(name: fixture, replyPath: reply)
        } else if let sequence {
            try runPinnedSequence(sequencePath: sequence)
        } else if let request {
            guard let reply else { throw ProtectedTrustError.unsafePath }
            try absoluteUserPath(request)
            try absoluteUserPath(reply)
            try exchangeOne(requestPath: request, replyPath: reply, session: Session(coordinator: try pinnedCoordinator(), instance: UUID()))
        }
    }

    private struct DebugFixtureRunner: HelperCaptureRunning {
        let name: String
        func capture() async -> HelperCapture {
            if let capture = await FixedPowerSampler.debugFixture(name) { return capture }
            return HelperCapture(startedAt: Date(), duration: 0, stdout: Data(), stderr: Data(),
                                 exitStatus: nil, status: .launchFailed, terminationConfirmed: true)
        }
    }

    private static func pinnedCoordinator() throws -> HelperSamplerCoordinator {
        guard let name = ProcessInfo.processInfo.environment["WATT_HELPER_TEST_SAMPLER"] else {
            return HelperSamplerCoordinator()
        }
        guard ["ignoresTermination", "overflowingStreams", "successful"].contains(name) else {
            throw ProtectedTrustError.invalidCode
        }
        return HelperSamplerCoordinator(runner: DebugFixtureRunner(name: name))
    }

    /// Eight callers can connect. A ninth is refused. A team requirement does not accept this ad-hoc executable.
    private static func confirmPinnedAdmission(policy: HelperTrustPolicy, executable: URL) throws {
        do {
            _ = try HelperSigningPolicy(team: "SHORT")
            throw ProtectedTrustError.invalidCode
        } catch is HelperSigningError {
        }
        let signing = try HelperSigningPolicy(team: "AAAAAAAAAA")
        guard signing.appRequirement.contains(HelperIdentity.appIdentifier),
              signing.helperRequirement.contains(HelperIdentity.helperIdentifier),
              signing.appRequirement.contains("AAAAAAAAAA") else { throw ProtectedTrustError.invalidCode }
        do {
            try signing.verifyExecutable(at: executable, helper: true)
            throw ProtectedTrustError.invalidCode
        } catch let error as HelperSigningError {
            guard case .invalidSignature = error else { throw ProtectedTrustError.invalidCode }
        }
        _ = try? HelperSigningPolicy.configured()
        _ = try? HelperSigningPolicy.configuredHelperProcess()

        let delegate = ListenerDelegate(policy: policy)
        let listener = NSXPCListener.anonymous()
        var held: [NSXPCConnection] = []
        for _ in 0..<8 {
            let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
            guard delegate.listener(listener, shouldAcceptNewConnection: connection) else {
                throw ProtectedTrustError.invalidCode
            }
            held.append(connection)
        }
        let refused = NSXPCConnection(listenerEndpoint: listener.endpoint)
        guard delegate.listener(listener, shouldAcceptNewConnection: refused) == false else {
            throw ProtectedTrustError.invalidCode
        }
        for connection in held { connection.invalidate() }
        RunLoop.current.run(until: Date().addingTimeInterval(0.05))
    }

    private static func ownedRegularFile(_ path: String) throws -> URL {
        let supplied = URL(fileURLWithPath: path)
        let resolved = supplied.resolvingSymlinksInPath()
        guard supplied.isFileURL, path.hasPrefix("/"), !path.contains("\0"),
              resolved.path == path || resolved.path == supplied.path,
              resolved.path != "/", !resolved.path.hasPrefix("/Library") else { throw ProtectedTrustError.unsafePath }
        var info = stat()
        guard lstat(resolved.path, &info) == 0, info.st_uid == geteuid(),
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o777 == 0o600,
              info.st_nlink == 1 else { throw ProtectedTrustError.unsafePath }
        return resolved
    }

    private static func absoluteUserPath(_ path: String) throws {
        guard path.hasPrefix("/"), !path.contains("\0"), !path.hasPrefix("/Library") else {
            throw ProtectedTrustError.unsafePath
        }
    }

    private static func exchangeOne(requestPath: String, replyPath: String, session: Session) throws {
        let requestData = try Data(contentsOf: URL(fileURLWithPath: requestPath))
        let box = DebugReply()
        session.exchange(requestData) { box.finish($0) }
        guard box.wait(timeout: 8) else { throw ProtectedTrustError.invalidCode }
        try box.data.write(to: URL(fileURLWithPath: replyPath), options: .atomic)
    }

    private static func runPinnedFixture(name: String, replyPath: String) throws {
        let box = DebugReply()
        Task {
            var data = Data()
            if let capture = await FixedPowerSampler.debugFixture(name) {
                data = (try? JSONEncoder().encode(capture)) ?? Data()
            }
            box.finish(data)
        }
        guard box.wait(timeout: 8), !box.data.isEmpty else { throw ProtectedTrustError.invalidCode }
        try box.data.write(to: URL(fileURLWithPath: replyPath), options: .atomic)
    }

    private struct PinnedSequence: Decodable {
        struct Step: Decodable {
            let requests: [HelperRequest]
            let pauseAfterStartMilliseconds: Int?
        }
        let steps: [Step]
    }

    private static func runPinnedSequence(sequencePath: String) throws {
        let sequenceURL = try ownedRegularFile(sequencePath)
        let bytes = try Data(contentsOf: sequenceURL)
        guard bytes.count <= 65_536 else { throw ProtectedTrustError.invalidRecord }
        let sequence = try JSONDecoder().decode(PinnedSequence.self, from: bytes)
        let total = sequence.steps.reduce(0) { $0 + $1.requests.count }
        guard (1...6).contains(sequence.steps.count), (1...8).contains(total),
              sequence.steps.allSatisfy({ (1...8).contains($0.requests.count) }) else { throw ProtectedTrustError.invalidRecord }
        let directory = sequenceURL.deletingLastPathComponent()
        let session = Session(coordinator: try pinnedCoordinator(), instance: UUID())
        var seen: Set<UUID> = []
        for step in sequence.steps {
            if let pause = step.pauseAfterStartMilliseconds, !(0...2000).contains(pause) {
                throw ProtectedTrustError.invalidRecord
            }
            var boxes: [(UUID, DebugReply)] = []
            for (index, request) in step.requests.enumerated() {
                guard seen.insert(request.id).inserted else { throw ProtectedTrustError.invalidRecord }
                let pause = index < step.requests.count - 1 ? step.pauseAfterStartMilliseconds : nil
                let started = DebugReply()
                if let pause, pause > 0 {
                    FixedPowerSampler.HelperDebugSpawn.shared.arm { started.finish(Data([1])) }
                }
                let box = DebugReply()
                session.exchange(try HelperWire.encode(request)) { box.finish($0) }
                boxes.append((request.id, box))
                if let pause, pause > 0 {
                    _ = started.wait(timeout: Double(pause) / 1000)
                    FixedPowerSampler.HelperDebugSpawn.shared.disarm()
                }
            }
            for (id, box) in boxes {
                guard box.wait(timeout: 8) else { throw ProtectedTrustError.invalidCode }
                let replyURL = directory.appendingPathComponent("reply-\(id.uuidString)")
                guard replyURL.path.hasPrefix(directory.path + "/") else { throw ProtectedTrustError.unsafePath }
                try box.data.write(to: replyURL, options: .atomic)
            }
        }
    }

    private final class DebugReply: @unchecked Sendable {
        private let lock = NSLock()
        private let semaphore = DispatchSemaphore(value: 0)
        private(set) var data = Data()
        private var finished = false

        func finish(_ data: Data) {
            lock.withLock {
                self.data = data
                finished = true
            }
            semaphore.signal()
        }

        func wait(timeout: TimeInterval) -> Bool {
            if semaphore.wait(timeout: .now() + timeout) == .timedOut { return false }
            return lock.withLock { finished }
        }
    }
#endif
}
