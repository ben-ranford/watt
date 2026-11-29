import Darwin
import Foundation
import Security
#if SWIFT_PACKAGE
import WattHelperShared
import WattHelperRuntime
#endif

private final class ReplySender: @unchecked Sendable {
    let send: (Data) -> Void
    init(_ send: @escaping (Data) -> Void) { self.send = send }
}

private final class Session: NSObject, WattHelperXPC, @unchecked Sendable {
    private let coordinator: HelperSamplerCoordinator
    private let instance: UUID
    private let lock = NSLock()
    private var pending = 0
    init(coordinator: HelperSamplerCoordinator, instance: UUID) {
        self.coordinator = coordinator
        self.instance = instance
    }

    func exchange(_ data: Data, withReply reply: @escaping (Data) -> Void) {
        guard let request = try? HelperWire.decodeRequest(data) else { reply(Data()); return }
        let admitted = lock.withLock {
            guard pending < 4 else { return false }
            pending += 1
            return true
        }
        guard admitted else { reply(Data()); return }
        let sender = ReplySender(reply)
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
            }
            let response = HelperReply(request: request, build: HelperIdentity.build, daemonInstance: instance,
                                       status: status, capture: capture)
            sender.send((try? HelperWire.encode(response)) ?? Data())
        }
    }
}

private final class ListenerDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable {
    let coordinator = HelperSamplerCoordinator()
    let instance = UUID()
    let policy: HelperTrustPolicy
    private let lock = NSLock()
    private var connections: [UUID: NSXPCConnection] = [:]
    init(policy: HelperTrustPolicy) { self.policy = policy }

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
        connection.exportedObject = Session(coordinator: coordinator, instance: instance)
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
            let delegate = ListenerDelegate(policy: policy)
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

    #if DEBUG
    /// Debug tests can ask for one reply when a caller-owned record matches this
    /// process. Release builds do not compile this path, and it never registers
    /// the privileged mach service. An XPC endpoint cannot be archived for another
    /// process, so the test passes the request and reply as files.
    private static func runPinnedTestListener(recordPath: String) throws {
        let supplied = URL(fileURLWithPath: recordPath)
        let resolved = supplied.resolvingSymlinksInPath()
        guard supplied.isFileURL, recordPath.hasPrefix("/"), !recordPath.contains("\0"),
              resolved.path == recordPath || resolved.path == supplied.path,
              resolved.path != "/", !resolved.path.hasPrefix("/Library") else { throw ProtectedTrustError.unsafePath }
        var info = stat()
        guard lstat(resolved.path, &info) == 0, info.st_uid == geteuid(),
              info.st_mode & S_IFMT == S_IFREG, info.st_mode & 0o777 == 0o600,
              info.st_nlink == 1 else { throw ProtectedTrustError.unsafePath }
        guard let requestPath = ProcessInfo.processInfo.environment["WATT_HELPER_TEST_REQUEST"],
              let replyPath = ProcessInfo.processInfo.environment["WATT_HELPER_TEST_REPLY"],
              requestPath.hasPrefix("/"), replyPath.hasPrefix("/"),
              !requestPath.contains("\0"), !replyPath.contains("\0"),
              !requestPath.hasPrefix("/Library"), !replyPath.hasPrefix("/Library") else { throw ProtectedTrustError.unsafePath }
        let record = try ProtectedHelperRecord.read(at: resolved, requiredOwner: geteuid())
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
        let requestData = try Data(contentsOf: URL(fileURLWithPath: requestPath))
        let session = Session(coordinator: HelperSamplerCoordinator(), instance: UUID())
        let box = DebugReply()
        session.exchange(requestData) { box.finish($0) }
        guard box.wait(timeout: 5) else { throw ProtectedTrustError.invalidCode }
        try box.data.write(to: URL(fileURLWithPath: replyPath), options: .atomic)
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
