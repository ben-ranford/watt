import Foundation
import Security
import XCTest
import WattHelperShared

private final class EchoHelper: NSObject, WattHelperXPC {
    func exchange(_ data: Data, withReply reply: @escaping @Sendable (Data) -> Void) {
        guard let request = try? HelperWire.decodeRequest(data) else { reply(Data()); return }
        let result = HelperReply(request: request, build: "fixture", daemonInstance: UUID(), status: .ready)
        reply((try? HelperWire.encode(result)) ?? Data())
    }
}

private final class EchoListenerDelegate: NSObject, NSXPCListenerDelegate {
    func listener(_ _: NSXPCListener, shouldAcceptNewConnection connection: NSXPCConnection) -> Bool {
        connection.exportedInterface = NSXPCInterface(with: WattHelperXPC.self)
        connection.exportedObject = EchoHelper()
        connection.resume()
        return true
    }
}

private final class XPCReplyBox: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Data?
    private let expectation: XCTestExpectation?
    init(expectation: XCTestExpectation? = nil) { self.expectation = expectation }
    func save(_ data: Data) {
        lock.withLock { stored = data }
        fulfill()
    }
    func fulfill() { expectation?.fulfill() }
    var data: Data? { lock.withLock { stored } }
}

final class HelperXPCTests: XCTestCase {
    func testAnonymousXPCSerializesCorrelatedBoundedEnvelope() throws {
        // Anonymous, same-process transport test only; this does not establish signed peer trust.
        let listener = NSXPCListener.anonymous()
        let delegate = EchoListenerDelegate()
        listener.delegate = delegate
        listener.resume()
        let connection = NSXPCConnection(listenerEndpoint: listener.endpoint)
        connection.remoteObjectInterface = NSXPCInterface(with: WattHelperXPC.self)
        connection.resume()
        defer { connection.invalidate(); listener.invalidate() }
        let request = HelperRequest(command: .ping, generation: UUID())
        let received = expectation(description: "XPC reply")
        let box = XPCReplyBox(expectation: received)
        let onError: @Sendable (Error) -> Void = { _ in box.fulfill() }
        let proxy = try XCTUnwrap(connection.remoteObjectProxyWithErrorHandler(onError) as? WattHelperXPC)
        let onReply: @Sendable (Data) -> Void = { response in box.save(response) }
        proxy.exchange(try HelperWire.encode(request), withReply: onReply)
        wait(for: [received], timeout: 3)
        let response = try HelperWire.decodeReply(XCTUnwrap(box.data), for: request)
        XCTAssertEqual(response.status, .ready)
        withExtendedLifetime(delegate) { /* The lifetime extension itself is the operation under test. */ }
    }

    func testInvalidTeamCannotBuildRequirementInjection() {
        for team in ["", "ABCDEFGHI", "ABCDEFGHIJK", "ABCDE\" or true", "abcde12345"] {
            XCTAssertThrowsError(try HelperSigningPolicy(team: team))
        }
    }

    func testRequirementsCompileAndUnrelatedExecutableIsRejected() throws {
        let policy = try HelperSigningPolicy(team: "ABCDE12345")
        for value in [policy.appRequirement, policy.helperRequirement] {
            var requirement: SecRequirement?
            XCTAssertEqual(SecRequirementCreateWithString(value as CFString, [], &requirement), errSecSuccess)
            XCTAssertNotNil(requirement)
        }
        XCTAssertThrowsError(try policy.verifyExecutable(at: URL(fileURLWithPath: FixtureLocations.path("usr", "bin", "true")), helper: true))
    }
}
