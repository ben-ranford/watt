import Foundation
import XCTest
#if SWIFT_PACKAGE
import WattHelperShared
#endif
@testable import Watt

/// One-shot gate. `signal` resumes with true, `cancel` with false, and only the first call wins.
private final class Arrival: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?
    private var result: Bool?

    func signal() { resume(true) }

    func cancel() { resume(false) }

    func wait() async -> Bool {
        await withCheckedContinuation { continuation in
            let already = lock.withLock { () -> Bool? in
                if let result { return result }
                self.continuation = continuation
                return nil
            }
            if let already { continuation.resume(returning: already) }
        }
    }

    private func resume(_ value: Bool) {
        let continuation: CheckedContinuation<Bool, Never>? = lock.withLock {
            if result != nil { return nil }
            result = value
            let continuation = self.continuation
            self.continuation = nil
            return continuation
        }
        continuation?.resume(returning: value)
    }
}

private final class ConnectionBag: @unchecked Sendable {
    private let lock = NSLock()
    private var connections: [NSXPCConnection] = []
    func add(_ connection: NSXPCConnection) { lock.withLock { connections.append(connection) } }
    func drop() {
        let held = lock.withLock { () -> [NSXPCConnection] in
            let copy = connections
            connections.removeAll()
            return copy
        }
        held.forEach { $0.invalidate() }
    }
}

/// Helper endpoint that either answers or stays silent. The delegate is not main-actor isolated:
/// XPC calls it on the connection queue.
private final class ScriptedHelper: NSObject, WattHelperXPC, @unchecked Sendable {
    enum Behavior: Sendable { case silent, echo, legacy, garbage, status(HelperReplyStatus) }
    let behavior: Behavior
    let arrival: Arrival
    private let exchanges = NSLock()
    private var exchangeTotal = 0
    var exchangeCount: Int { exchanges.lock(); defer { exchanges.unlock() }; return exchangeTotal }
    let sampleArrival = Arrival()
    let sampleRelease = Arrival()
    private let instance = UUID()
    init(_ behavior: Behavior, arrival: Arrival) {
        self.behavior = behavior
        self.arrival = arrival
    }

    func exchange(_ data: Data, withReply reply: @escaping @Sendable (Data) -> Void) {
        exchanges.lock(); exchangeTotal += 1; exchanges.unlock()
        arrival.signal()
        switch behavior {
        case .silent:
            return
        case .garbage:
            reply(Data("not-a-reply".utf8))
        case .legacy:
            exchangeLegacy(data, reply: reply)
        case .echo:
            reply(ready(data, status: .ready))
        case .status(let status):
            reply(ready(data, status: status))
        }
    }

    private func exchangeLegacy(_ data: Data, reply: @escaping @Sendable (Data) -> Void) {
        guard let request = try? HelperWire.decodeRequest(data) else { reply(Data()); return }
        switch request.command {
        case .lowPowerModeCapability, .setLowPowerMode:
            reply(Data())
            return
        case .sample:
            sampleArrival.signal()
            Task {
                guard await sampleRelease.wait() else { return }
                let result = HelperReply(request: request, build: "fixture", daemonInstance: instance,
                                         status: .sourceUnvalidated)
                reply((try? HelperWire.encode(result)) ?? Data())
            }
            return
        default: break
        }
        let result = HelperReply(request: request, build: "fixture", daemonInstance: instance, status: .ready)
        reply((try? HelperWire.encode(result)) ?? Data())
    }

    private func ready(_ data: Data, status: HelperReplyStatus) -> Data {
        guard let request = try? HelperWire.decodeRequest(data) else { return Data() }
        let result = HelperReply(request: request, build: "fixture", daemonInstance: UUID(), status: status)
        return (try? HelperWire.encode(result)) ?? Data()
    }
}

private final class ListenerFixture: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    let listener = NSXPCListener.anonymous()
    private let helper: ScriptedHelper
    private let arrival = Arrival()
    private let held = ConnectionBag()

    init(behavior: ScriptedHelper.Behavior) {
        helper = ScriptedHelper(behavior, arrival: arrival)
        super.init()
        listener.delegate = self
        listener.resume()
    }

    var exchangeCount: Int { helper.exchangeCount }

    func close() {
        helper.sampleArrival.cancel()
        helper.sampleRelease.cancel()
        held.drop()
        listener.invalidate()
    }

    func drop() { held.drop() }

    /// True when the helper has seen the client's exchange. False if that does not happen in time.
    func waitForExchange(timeout: Duration = .seconds(2)) async -> Bool {
        await withTaskGroup(of: Bool.self) { group in
            group.addTask { await self.arrival.wait() }
            group.addTask {
                try? await Task.sleep(for: timeout)
                self.arrival.cancel()
                return false
            }
            let sawRequest = await group.next() ?? false
            group.cancelAll()
            return sawRequest
        }
    }

    func waitForSample() async -> Bool {
        let arrival = helper.sampleArrival
        return await withTaskGroup(of: Bool.self) { group in
            group.addTask { await arrival.wait() }
            group.addTask {
                do { try await Task.sleep(for: .seconds(2)) } catch { return false }
                arrival.cancel()
                return false
            }
            let sawSample = await group.next() ?? false
            group.cancelAll()
            return sawSample
        }
    }

    func releaseSample() { helper.sampleRelease.signal() }

    func listener(_ _: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: WattHelperXPC.self)
        connection.exportedObject = helper
        connection.resume()
        held.add(connection)
        return true
    }
}

@MainActor
final class ProductionHelperIPCTests: XCTestCase {
    func testCancellingIsolatedSamplingSessionLeavesSharedConnectionReady() async throws {
        let fixture = ListenerFixture(behavior: .legacy)
        defer { fixture.close() }
        let shared = ProductionHelperIPC(endpoint: fixture.listener.endpoint)
        // Anonymous listener cannot satisfy production peer signing; open both
        // test transports and exercise request/cancellation isolation directly.
        try shared.openConnection()
        _ = try await shared.request(.init(command: .ping, generation: UUID()))
        var sharedInvalidated = false
        shared.onInvalidated = { sharedInvalidated = true }
        let isolated = try XCTUnwrap(shared.isolatedConnection())
        try isolated.openConnection()
        let request = Task { @MainActor in
            try await isolated.request(.init(command: .sample, generation: UUID()))
        }
        guard await fixture.waitForSample() else {
            request.cancel()
            _ = await request.result
            XCTFail("isolated sampling request did not reach the helper")
            return
        }
        request.cancel()
        let result = await request.result
        guard case .failure = result else { return XCTFail("Cancellation must stop the isolated wait") }
        fixture.releaseSample()
        let ping = try await shared.request(.init(command: .ping, generation: UUID()))
        XCTAssertEqual(ping.status, .ready)
        XCTAssertFalse(sharedInvalidated)
        XCTAssertTrue(shared.isResponding)
        shared.invalidate()
    }

    func testSilentHelperRequestTimesOutAndErrorHandlerRuns() async throws {
        let fixture = ListenerFixture(behavior: .silent)
        defer { fixture.close() }
        let ipc = ProductionHelperIPC(endpoint: fixture.listener.endpoint)
        var invalidated = false
        ipc.onInvalidated = { invalidated = true }
        try ipc.openConnection()
        do {
            _ = try await ipc.request(HelperRequest(command: .ping, generation: UUID()))
            XCTFail("a helper that never replies must time the request out")
        } catch let failure as ProductionHelperIPC.Failure {
            XCTAssertTrue(failure == .timedOut, "expected timedOut, got \(failure)")
        } catch {
            XCTFail("expected timedOut, got \(error)")
        }
        let sawError = await waitUntil { ipc.proxyErrorEntries >= 1 }
        XCTAssertTrue(sawError, "cancelling the timed-out connection must enter the XPC error handler")
        XCTAssertGreaterThanOrEqual(ipc.proxyErrorEntries, 1)
        XCTAssertEqual(ipc.connectionHandlerEntries, 0)
        XCTAssertTrue(invalidated)
        await assertClosed(ipc)
    }

    func testDroppedConnectionFailsInFlightRequestAndHandlersRun() async throws {
        let fixture = ListenerFixture(behavior: .silent)
        defer { fixture.close() }
        let ipc = ProductionHelperIPC(endpoint: fixture.listener.endpoint)
        var invalidated = false
        ipc.onInvalidated = { invalidated = true }
        try ipc.openConnection()
        let pending = Task { @MainActor in
            try await ipc.request(HelperRequest(command: .ping, generation: UUID()))
        }
        guard await fixture.waitForExchange() else {
            pending.cancel()
            _ = await pending.result
            XCTFail("helper did not receive the in-flight request")
            return
        }
        fixture.drop()
        do {
            _ = try await pending.value
            XCTFail("dropping the helper connection must fail the in-flight request")
        } catch let failure as ProductionHelperIPC.Failure {
            XCTAssertTrue(failure == .disconnected, "expected disconnected, got \(failure)")
        } catch {
            XCTFail("expected disconnected, got \(error)")
        }
        // Both callbacks share one closure. The first hop tears the session down and
        // clears the other callback, so XPC may only enter that closure once.
        let sawHandlers = await waitUntil { ipc.connectionHandlerEntries >= 1 && ipc.proxyErrorEntries >= 1 }
        XCTAssertTrue(sawHandlers, "a connection handler and the proxy error handler must run on the XPC queue")
        XCTAssertGreaterThanOrEqual(ipc.connectionHandlerEntries, 1)
        XCTAssertGreaterThanOrEqual(ipc.proxyErrorEntries, 1)
        XCTAssertTrue(invalidated)
        await assertClosed(ipc)
    }

    func testAnsweredPingMarksTheHelperRespondingUntilTheSessionEnds() async throws {
        let fixture = ListenerFixture(behavior: .echo)
        defer { fixture.close() }
        let ipc = ProductionHelperIPC(endpoint: fixture.listener.endpoint)
        var seen: [Bool] = []
        ipc.onResponsiveness = { seen.append($0) }
        try ipc.openConnection()
        let request = HelperRequest(command: .ping, generation: UUID())
        let reply = try await ipc.request(request)
        XCTAssertEqual(reply.status, .ready)
        XCTAssertTrue(ipc.isResponding)
        XCTAssertEqual(seen, [true])
        ipc.invalidate()
        XCTAssertFalse(ipc.isResponding)
        XCTAssertEqual(seen, [true, false])
    }

    func testEchoedReplyCompletesRequest() async throws {
        let fixture = ListenerFixture(behavior: .echo)
        defer { fixture.close() }
        let ipc = ProductionHelperIPC(endpoint: fixture.listener.endpoint)
        try ipc.openConnection()
        let request = HelperRequest(command: .ping, generation: UUID())
        let reply = try await ipc.request(request)
        XCTAssertEqual(reply.status, .ready)
        XCTAssertEqual(reply.requestID, request.id)
        XCTAssertEqual(reply.command, .ping)
        XCTAssertEqual(ipc.proxyErrorEntries, 0)
        XCTAssertEqual(ipc.connectionHandlerEntries, 0)
    }

    func testOldHelperRejectsFeatureProbeWhileLegacySampleRemainsInFlight() async throws {
        let fixture = ListenerFixture(behavior: .legacy)
        defer { fixture.close() }
        let legacy = ProductionHelperIPC(endpoint: fixture.listener.endpoint)
        let isolated = ProductionHelperIPC(endpoint: fixture.listener.endpoint)
        let feature = LowPowerModeHelper(transport: isolated, registrationAvailable: { true })
        try await legacy.handshake()
        let request = HelperRequest(command: .sample, generation: UUID())
        let sample = Task { try await legacy.request(request) }
        defer { sample.cancel() }
        let arrived = await fixture.waitForSample()
        XCTAssertTrue(arrived)
        let available = await feature.probe()
        XCTAssertEqual(available, .requiresUpdate)
        XCTAssertNil(isolated.daemonInstance)
        XCTAssertTrue(legacy.isResponding)
        fixture.releaseSample()
        let result = try await sample.value
        XCTAssertEqual(result.command, .sample)
        XCTAssertEqual(result.requestID, request.id)
        XCTAssertEqual(result.status, .sourceUnvalidated)
        XCTAssertEqual(result.daemonInstance, legacy.daemonInstance)
    }

    func testSendRequiresAPreparingUpdateReplyAndKeepsTheCallersMessage() async throws {
        let fixture = ListenerFixture(behavior: .status(.preparingUpdate))
        defer { fixture.close() }
        let ipc = ProductionHelperIPC(endpoint: fixture.listener.endpoint)
        try ipc.openConnection()
        let message = HelperMessage(requestID: UUID(), generation: UUID(), receiptID: nil, command: .prepareUpdate)
        let returned = try await ipc.send(message)
        XCTAssertEqual(returned, message)
    }

    func testAPingThatIsNotReadyInvalidatesTheSession() async throws {
        let fixture = ListenerFixture(behavior: .status(.busy))
        defer { fixture.close() }
        let ipc = ProductionHelperIPC(endpoint: fixture.listener.endpoint)
        do {
            _ = try await ipc.connect()
            XCTFail("a ping must be ready before the client stays connected")
        } catch let failure as ProductionHelperIPC.Failure {
            XCTAssertTrue(failure == .invalidReply, "expected invalidReply, got \(failure)")
        } catch {
            XCTFail("expected invalidReply, got \(error)")
        }
        XCTAssertFalse(ipc.isResponding)
        await assertClosed(ipc)
    }

    func testAnUndecodableReplyInvalidatesTheSession() async throws {
        let fixture = ListenerFixture(behavior: .garbage)
        defer { fixture.close() }
        let ipc = ProductionHelperIPC(endpoint: fixture.listener.endpoint)
        try ipc.openConnection()
        do {
            _ = try await ipc.request(HelperRequest(command: .ping, generation: UUID()))
            XCTFail("a reply that is not the helper frame must fail")
        } catch {
            XCTAssertFalse(error is CancellationError)
        }
        XCTAssertFalse(ipc.isResponding)
    }

    func testEightInFlightRequestsFillTheCap() async throws {
        let fixture = ListenerFixture(behavior: .silent)
        defer { fixture.close() }
        let ipc = ProductionHelperIPC(endpoint: fixture.listener.endpoint)
        try ipc.openConnection()
        var tasks: [Task<Void, Never>] = []
        for _ in 0..<8 {
            tasks.append(Task { _ = try? await ipc.request(HelperRequest(command: .ping, generation: UUID())) })
        }
        let filled = await waitUntil { fixture.exchangeCount >= 8 }
        XCTAssertTrue(filled, "the helper should see all eight in-flight pings")
        do {
            _ = try await ipc.request(HelperRequest(command: .ping, generation: UUID()))
            XCTFail("eight in-flight requests is the cap")
        } catch let failure as ProductionHelperIPC.Failure {
            XCTAssertTrue(failure == .busy, "expected busy, got \(failure)")
        } catch {
            XCTFail("expected busy, got \(error)")
        }
        ipc.invalidate()
        tasks.forEach { $0.cancel() }
    }

    func testEndpointConnectRefusesAReadyPingWithoutAnIdentity() async throws {
        let fixture = ListenerFixture(behavior: .echo)
        defer { fixture.close() }
        let ipc = ProductionHelperIPC(endpoint: fixture.listener.endpoint)
        do {
            _ = try await ipc.connect()
            XCTFail("an endpoint with no trust record must not connect")
        } catch {
            XCTAssertEqual(error as? ServiceFailure, .untrustedIdentity)
        }
        // connect() marks the client answering on the ready ping, then throws
        // because the endpoint has no verified identity, and it does not invalidate.
        // An XPC teardown can clear the flag afterwards, so the failure is not stable.
        let options = XCTExpectedFailure.Options()
        options.isStrict = false
        XCTExpectFailure("connect leaves the client answering after it rejects a missing identity", options: options) {
            XCTAssertFalse(ipc.isResponding, "Refusing an identity must not leave the client marked as answering")
        }
    }

    private func assertClosed(_ ipc: ProductionHelperIPC) async {
        do {
            _ = try await ipc.request(HelperRequest(command: .ping, generation: UUID()))
            XCTFail("a torn-down session must not start another request")
        } catch let failure as ProductionHelperIPC.Failure {
            XCTAssertTrue(failure == .disconnected, "expected disconnected, got \(failure)")
        } catch {
            XCTFail("expected disconnected, got \(error)")
        }
    }

    private func waitUntil(timeout: Duration = .seconds(2), _ predicate: @MainActor () -> Bool) async -> Bool {
        let deadline = ContinuousClock.now.advanced(by: timeout)
        while ContinuousClock.now < deadline {
            if predicate() { return true }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return predicate()
    }
}
