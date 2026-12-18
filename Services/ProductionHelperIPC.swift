import Foundation
import Darwin
#if SWIFT_PACKAGE
import WattHelperShared
#endif

/// Sendable so an XPC callback can name a failure without inheriting the main actor.
enum HelperTransportFailure: Error, Sendable {
    case disconnected, timedOut, invalidReply, busy, unsupportedFeature
}

/// Counts entries into XPC callbacks. Those callbacks run on the XPC queue, so the
/// counters stay off the main actor and out of `ProductionHelperIPC`'s isolated state.
private final class XPCEventCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var connections = 0
    private var proxyErrors = 0
    func addConnection() { lock.withLock { connections += 1 } }
    func addProxyError() { lock.withLock { proxyErrors += 1 } }
    var connectionCount: Int { lock.withLock { connections } }
    var proxyErrorCount: Int { lock.withLock { proxyErrors } }
}

@MainActor
final class ProductionHelperIPC: HelperIPCTransport {
    typealias Failure = HelperTransportFailure
    private let trust: HelperTrustPolicy?
    private let connectionFactory: (@MainActor () -> NSXPCConnection)?
    private let xpcEvents = XPCEventCounter()
    private var verifiedIdentity: HelperPeerIdentity?
    private var connection: NSXPCConnection?
    private var connectionGeneration = UUID()
    private var pending: [UUID: CheckedContinuation<HelperReply, Error>] = [:]
    private var deadlines: [UUID: Task<Void, Never>] = [:]
    private(set) var daemonInstance: UUID?
    private(set) var daemonBuild: String?
    /// Clears component observations immediately when the current authenticated session ends.
    var onInvalidated: (@MainActor () -> Void)?
    /// True after a ping is answered, false when that session ends. The menu bar
    /// watches this so Components is not stuck on the answer from launch.
    var onResponsiveness: (@MainActor (Bool) -> Void)?
    private(set) var isResponding = false
    /// Times XPC has entered the invalidation or interruption handler on its own queue.
    var connectionHandlerEntries: Int { xpcEvents.connectionCount }
    /// Times XPC has entered a proxy error handler on its own queue.
    var proxyErrorEntries: Int { xpcEvents.proxyErrorCount }

    init(policy: HelperSigningPolicy) {
        self.trust = .certificate(policy)
        self.connectionFactory = nil
    }
    init(trust: HelperTrustPolicy) {
        self.trust = trust
        self.connectionFactory = nil
    }
    /// Replaces the privileged Mach service. Anonymous listeners cannot satisfy the
    /// signed-executable check, so this path skips that check and the code-signing
    /// requirement. Production keeps the trust initializers.
    init(connectionFactory: @escaping @MainActor () -> NSXPCConnection) {
        self.trust = nil
        self.connectionFactory = connectionFactory
    }
    convenience init(endpoint: NSXPCListenerEndpoint) {
        self.init(connectionFactory: { NSXPCConnection(listenerEndpoint: endpoint) })
    }

    /// The optional energy panel owns this separate authenticated session. Closing
    /// it cannot invalidate the component, administration, update or power-mode session.
    func isolatedConnection() -> ProductionHelperIPC? {
        if let trust { return ProductionHelperIPC(trust: trust) }
        if let connectionFactory { return ProductionHelperIPC(connectionFactory: connectionFactory) }
        return nil
    }

    func openConnection() throws {
        if connection != nil { return }
        let opened: NSXPCConnection
        if let connectionFactory {
            opened = connectionFactory()
        } else {
            guard let trust else { throw Failure.disconnected }
            guard let executable = Bundle.main.executableURL else { throw Failure.disconnected }
            _ = try trust.verifyExecutable(at: executable, helper: false)
            let requirement: String
            switch trust {
            case .certificate(let signing):
                verifiedIdentity = .appleTeam(signing.team)
                requirement = signing.helperRequirement
            case .protectedInstallation(let record):
                let protectedFile = try ProtectedHelperRecord.openProtectedFile(at: ProtectedHelperRecord.helperURL)
                close(protectedFile)
                guard try ProtectedHelperRecord.read(expectedInstallationID: record.installationID) == record,
                      let hash = try trust.verifyExecutable(at: ProtectedHelperRecord.helperURL, helper: true) else {
                    throw ServiceFailure.untrustedIdentity
                }
                verifiedIdentity = .protectedCodeHash(installationID: record.installationID, generation: record.generation, cdhash: hash)
                requirement = try ExactCodeIdentity.requirement(hashes: [hash], identifier: HelperIdentity.helperIdentifier)
            }
            opened = NSXPCConnection(machServiceName: HelperIdentity.machService, options: .privileged)
            opened.setCodeSigningRequirement(requirement)
        }
        opened.remoteObjectInterface = NSXPCInterface(with: WattHelperXPC.self)
        let generation = UUID()
        connectionGeneration = generation
        // XPC calls these on its queue. A closure formed here is otherwise main-actor
        // isolated, and entering it off that actor traps the process.
        let events = xpcEvents
        let ended: @Sendable () -> Void = { [weak self, events] in
            events.addConnection()
            self?.noteConnectionEnded(generation: generation)
        }
        opened.invalidationHandler = ended
        opened.interruptionHandler = ended
        connection = opened
        opened.resume()
    }

    func connect() async throws -> HelperPeer {
        let reply = try await handshake()
        guard let verifiedIdentity else { throw ServiceFailure.untrustedIdentity }
        return HelperPeer(identifier: HelperIdentity.helperIdentifier, identity: verifiedIdentity, protocolVersion: reply.version)
    }

    /// Binds subsequent replies on this authenticated connection to the daemon that answered ping.
    @discardableResult
    func handshake() async throws -> HelperReply {
        try openConnection()
        let reply = try await request(.init(command: .ping, generation: UUID()))
        guard reply.status == .ready else { invalidate(); throw Failure.invalidReply }
        daemonInstance = reply.daemonInstance
        daemonBuild = reply.build
        return reply
    }

    func send(_ message: HelperMessage) async throws -> HelperMessage {
        let command: HelperCommand = message.command == .ping ? .ping : .prepareUpdate
        let reply = try await request(.init(command: command, id: message.requestID,
                                            generation: message.generation, receipt: message.receiptID))
        guard reply.status == (command == .ping ? .ready : .preparingUpdate) else { throw Failure.invalidReply }
        return message
    }

    func request(_ request: HelperRequest) async throws -> HelperReply {
        guard let connection else { throw Failure.disconnected }
        let generation = connectionGeneration
        guard pending.count < 8, pending[request.id] == nil else { throw Failure.busy }
        let data = try HelperWire.encode(request)
        let id = request.id
        let events = xpcEvents
        let onError: @Sendable (Error) -> Void = { [weak self, events] _ in
            events.addProxyError()
            self?.noteProxyDisconnected(id: id)
        }
        let onReply: @Sendable (Data) -> Void = { [weak self] response in
            self?.noteReply(response, for: request)
        }
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                self.begin(request, data: data, on: connection, continuation: continuation, onError: onError, onReply: onReply)
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.invalidate(generation: generation) }
        }
    }

    private func begin(_ request: HelperRequest, data: Data, on connection: NSXPCConnection,
                       continuation: CheckedContinuation<HelperReply, Error>,
                       onError: @escaping @Sendable (Error) -> Void,
                       onReply: @escaping @Sendable (Data) -> Void) {
        pending[request.id] = continuation
        deadlines[request.id] = Task { @MainActor [weak self] in
            let timeout: Duration
            switch request.command {
            case .appEnergySample: timeout = .seconds(10)
            case .diagnosticCapture, .sample, .setLowPowerMode, .prepareUpdate: timeout = .seconds(5)
            case .removeHelper, .updateHelper: timeout = .seconds(HelperAdministrationRight.installerReplySeconds)
            case .ping, .lowPowerModeCapability, .prepareAdministration: timeout = .seconds(3)
            }
            do { try await Task.sleep(for: timeout) }
            catch { return }
            self?.finish(request.id, result: .failure(Failure.timedOut))
            self?.invalidate()
        }
        guard let proxy = connection.remoteObjectProxyWithErrorHandler(onError) as? WattHelperXPC else {
            finish(request.id, result: .failure(Failure.disconnected))
            return
        }
        proxy.exchange(data, withReply: onReply)
    }

    /// XPC calls this off the main actor. The hop stays in a nonisolated method so the callback itself stays `@Sendable`.
    private nonisolated func noteConnectionEnded(generation: UUID) {
        Task { @MainActor in self.invalidate(generation: generation) }
    }

    private nonisolated func noteProxyDisconnected(id: UUID) {
        Task { @MainActor in self.finish(id, result: .failure(HelperTransportFailure.disconnected)) }
    }

    private nonisolated func noteReply(_ response: Data, for request: HelperRequest) {
        if request.command == .appEnergySample {
            // Large task replies are decoded on the dedicated XPC callback queue
            // before hopping to the UI actor. A canceled request is ignored below.
            let decoded = Result { try HelperWire.decodeReply(response, for: request) }
            Task { @MainActor in self.acceptDecoded(decoded, for: request) }
        } else {
            Task { @MainActor in self.accept(response, for: request) }
        }
    }

    private func accept(_ response: Data, for request: HelperRequest) {
        guard pending[request.id] != nil else { return }
        let decoded = Result {
            if request.command == .lowPowerModeCapability, daemonInstance != nil, response.isEmpty {
                throw Failure.unsupportedFeature
            }
            return try HelperWire.decodeReply(response, for: request)
        }
        acceptDecoded(decoded, for: request)
    }

    private func acceptDecoded(_ decoded: Result<HelperReply, Error>, for request: HelperRequest) {
        guard pending[request.id] != nil else { return }
        do {
            let reply = try decoded.get()
            if let instance = daemonInstance, instance != reply.daemonInstance { throw Failure.invalidReply }
            if request.command == .ping, reply.status == .ready { setResponding(true) }
            finish(request.id, result: .success(reply))
        } catch {
            finish(request.id, result: .failure(error))
            invalidate()
        }
    }

    func invalidate() {
        let old = connection
        connection = nil
        connectionGeneration = UUID()
        old?.invalidationHandler = nil
        old?.interruptionHandler = nil
        old?.invalidate()
        daemonInstance = nil
        daemonBuild = nil
        verifiedIdentity = nil
        setResponding(false)
        for task in deadlines.values { task.cancel() }
        deadlines.removeAll()
        let continuations = pending.values
        pending.removeAll()
        for continuation in continuations { continuation.resume(throwing: Failure.disconnected) }
        if old != nil { onInvalidated?() }
    }

    private func setResponding(_ responding: Bool) {
        guard isResponding != responding else { return }
        isResponding = responding
        onResponsiveness?(responding)
    }

    private func finish(_ id: UUID, result: Result<HelperReply, Error>) {
        deadlines.removeValue(forKey: id)?.cancel()
        pending.removeValue(forKey: id)?.resume(with: result)
    }

    private func invalidate(generation: UUID) {
        guard generation == connectionGeneration else { return }
        invalidate()
    }
}
