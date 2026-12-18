import Darwin
import Foundation
import Security

/// The Watt? administrator right. `authd` refuses Touch ID for
/// `system.privilege.admin`, which is what `osascript` uses. A custom user right
/// is not on that list. The root helper rewrites this definition on every launch
/// and again before each prompt, so an old or tampered entry cannot weaken it.
public enum HelperAdministrationRight {
    public static let name = "io.github.ben-ranford.watt.helper.administer"
    public static let externalFormLength = 32
    /// The person has already answered before this wait starts. It only covers
    /// the installer. The authorization dialog itself has no app deadline.
    public static let installerReplySeconds: TimeInterval = 600
    /// Ten seconds covers the gap after the person authenticates: the app keeps
    /// the AuthorizationRef, sends the 32-byte external form, and the helper
    /// checks the same right. It is not long enough to treat as a session.
    /// A second programmatic operation inside this window would not prompt again.
    public static let timeoutSeconds = 10
    public static let removeDescription = "Watt? wants to remove its helper."
    public static let updateDescription = "Watt? wants to update its helper."

    public static func description(for operation: HelperAdministrationOperation) -> String {
        switch operation {
        case .remove: return removeDescription
        case .update: return updateDescription
        }
    }

    /// `password-only` is omitted on purpose. Setting it would hide Touch ID.
    public static func definition(comment: String) -> [String: Any] {
        [
            "class": "user",
            "group": "admin",
            "authenticate-user": true,
            "shared": false,
            "session-owner": false,
            "allow-root": false,
            "timeout": timeoutSeconds,
            "comment": comment
        ]
    }

    /// True only for the strict definition. A longer timeout, a shared credential,
    /// root bypass, or `password-only` is not this right.
    public static func isStrict(_ definition: [String: Any], comment: String) -> Bool {
        guard definition["class"] as? String == "user",
              definition["group"] as? String == "admin",
              flag(definition["authenticate-user"]) == true,
              flag(definition["shared"]) == false,
              flag(definition["session-owner"]) == false,
              flag(definition["allow-root"]) == false,
              whole(definition["timeout"]) == timeoutSeconds,
              definition["comment"] as? String == comment,
              passwordOnlyIsAbsentOrFalse(definition) else { return false }
        return true
    }

    /// `password-only: true` hides Touch ID. Any other present value is not the
    /// definition we wrote, so it is treated as tampering.
    private static func passwordOnlyIsAbsentOrFalse(_ definition: [String: Any]) -> Bool {
        guard let value = definition["password-only"] else { return true }
        return flag(value) == false
    }

    public static func isStrict(_ definition: NSDictionary, comment: String) -> Bool {
        var swift: [String: Any] = [:]
        for key in definition.allKeys {
            guard let key = key as? String, let value = definition.object(forKey: key) else { return false }
            swift[key] = value
        }
        return isStrict(swift, comment: comment)
    }

    private static func flag(_ value: Any?) -> Bool? {
        switch value {
        case let value as Bool: return value
        case let number as NSNumber: return number.boolValue
        default: return nil
        }
    }

    private static func whole(_ value: Any?) -> Int? {
        switch value {
        case let value as Int: return value
        case let number as NSNumber: return number.intValue
        default: return nil
        }
    }
}

/// Flags for the two AuthorizationCopyRights calls. The helper check never
/// includes interaction or pre-authorization. The rights set itself is built
/// at the call and is never null.
public enum HelperAdministrationAuthorizationFlags {
    public static let helperCheck: AuthorizationFlags = .extendRights
    public static let appPrompt: AuthorizationFlags = [.interactionAllowed, .extendRights]
}

public enum HelperAdministrationRoute: Equatable, Sendable {
    case helper
    case osascript
}

public struct HelperAdministrationRouteFacts: Equatable, Sendable {
    public var protectedRecordExists: Bool
    public var helperAnswersPing: Bool
    public var runningAppIsPinnedCopy: Bool

    public init(protectedRecordExists: Bool, helperAnswersPing: Bool, runningAppIsPinnedCopy: Bool) {
        self.protectedRecordExists = protectedRecordExists
        self.helperAnswersPing = helperAnswersPing
        self.runningAppIsPinnedCopy = runningAppIsPinnedCopy
    }

    public static let unavailable = HelperAdministrationRouteFacts(
        protectedRecordExists: false, helperAnswersPing: false, runningAppIsPinnedCopy: false)

    /// The helper route needs a record, a live helper, and this process to be
    /// the pinned copy. Anything else stays on the password prompt.
    public var route: HelperAdministrationRoute {
        protectedRecordExists && helperAnswersPing && runningAppIsPinnedCopy ? .helper : .osascript
    }
}

public enum HelperAdministrationFollowUp: Equatable, Sendable {
    case success
    case cancelled
    case refused
    case fallBackOnce
    case failedAfterStart
}

public enum HelperAdministrationGrant: Equatable, Sendable {
    case granted
    case denied
    case malformed
}

public enum HelperAdministrationDefinitionCheck: Equatable, Sendable {
    case strict
    case weakened
    case unavailable
}

public struct HelperInstallerInvocation: Equatable, Sendable {
    public var executable: String
    public var arguments: [String]
}

public struct HelperProcessResult: Equatable, Sendable {
    public var status: Int32
    public var output: String

    public init(status: Int32, output: String) {
        self.status = status
        self.output = output
    }
}

/// Installer arguments come from the protected record only.
public enum HelperAdministrationArguments {
    public static func installerExecutable(record: ProtectedHelperRecord) -> String {
        record.applicationURL.appendingPathComponent("Contents/MacOS/WattHelperInstaller").path
    }

    public static func remove(record: ProtectedHelperRecord) -> HelperInstallerInvocation {
        HelperInstallerInvocation(
            executable: installerExecutable(record: record),
            arguments: [
                "--remove-helper",
                "--installation", record.installationID.uuidString,
                "--generation", String(record.generation)
            ])
    }

    public static func preflight(record: ProtectedHelperRecord) -> HelperInstallerInvocation {
        HelperInstallerInvocation(
            executable: installerExecutable(record: record),
            arguments: ["--preflight", "--source", record.applicationURL.path])
    }

    public static func rotate(record: ProtectedHelperRecord, approval: String) -> HelperInstallerInvocation {
        HelperInstallerInvocation(
            executable: installerExecutable(record: record),
            arguments: [
                "--rotate-reviewed",
                "--source", record.applicationURL.path,
                "--approval", approval
            ])
    }
}

public enum HelperAdministrationApproval {
    public static func digest(in output: String) -> String? {
        for line in output.split(whereSeparator: \.isNewline) {
            let text = line.trimmingCharacters(in: .whitespaces)
            guard text.hasPrefix("Approval: ") else { continue }
            let digest = String(text.dropFirst("Approval: ".count))
            let hex = Set("0123456789abcdef")
            guard digest.count == 64, digest.allSatisfy({ hex.contains($0) }) else { return nil }
            return digest
        }
        return nil
    }
}

/// The protected app executable must match the record, and the installer must be
/// the regular file at that generation's fixed path. The record does not store
/// a separate installer cdhash. A symlink or a path outside the generation fails.
public enum ProtectedInstallerIdentity {
    public static func matches(_ record: ProtectedHelperRecord) -> Bool {
        let expectedInstaller = HelperAdministrationArguments.installerExecutable(record: record)
        let installer = URL(fileURLWithPath: expectedInstaller)
        let executable = record.applicationURL.appendingPathComponent("Contents/MacOS/Watt")
        guard installer.path == expectedInstaller, isRegularFile(installer), isRegularFile(executable) else { return false }
        guard let requirement = try? ExactCodeIdentity.requirement(hashes: record.appHashes, identifier: HelperIdentity.appIdentifier),
              let hash = try? ExactCodeIdentity.verify(at: executable, requirement: requirement) else { return false }
        return record.appHashes.contains(hash)
    }

    private static func isRegularFile(_ url: URL) -> Bool {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { return false }
        return info.st_mode & S_IFMT == S_IFREG
    }
}

public enum HelperAdministrationEngineResult: Equatable, Sendable {
    case prepared
    case complete
    case refused
    case notStarted
    case failed

    public var replyStatus: HelperReplyStatus {
        switch self {
        case .prepared, .complete: return .administrationComplete
        case .refused: return .administrationRefused
        case .notStarted: return .administrationNotStarted
        case .failed: return .administrationFailed
        }
    }
}

/// Decides and runs administration. The request can carry a form and an operation
/// UUID. It cannot choose the executable, the arguments, or the destination.
public final class HelperAdministrationEngine: @unchecked Sendable {
    public struct Dependencies: Sendable {
        public var grant: @Sendable (Data) -> HelperAdministrationGrant
        public var diskMatches: @Sendable () -> Bool
        public var installerIdentityMatches: @Sendable () -> Bool
        public var definitionCheck: @Sendable (HelperAdministrationOperation) -> HelperAdministrationDefinitionCheck
        public var publishRight: @Sendable (HelperAdministrationOperation) -> Bool
        public var launch: @Sendable (String, [String]) -> HelperProcessResult?

        public init(grant: @escaping @Sendable (Data) -> HelperAdministrationGrant,
                    diskMatches: @escaping @Sendable () -> Bool,
                    installerIdentityMatches: @escaping @Sendable () -> Bool,
                    definitionCheck: @escaping @Sendable (HelperAdministrationOperation) -> HelperAdministrationDefinitionCheck,
                    publishRight: @escaping @Sendable (HelperAdministrationOperation) -> Bool,
                    launch: @escaping @Sendable (String, [String]) -> HelperProcessResult?) {
            self.grant = grant
            self.diskMatches = diskMatches
            self.installerIdentityMatches = installerIdentityMatches
            self.definitionCheck = definitionCheck
            self.publishRight = publishRight
            self.launch = launch
        }

        public static func live(record: ProtectedHelperRecord) -> Dependencies {
            Dependencies(
                grant: { HelperAdministrationAuthority.grant(externalForm: $0) },
                diskMatches: {
                    guard let onDisk = try? ProtectedHelperRecord.read(expectedInstallationID: record.installationID) else {
                        return false
                    }
                    return onDisk == record
                },
                installerIdentityMatches: { ProtectedInstallerIdentity.matches(record) },
                definitionCheck: { HelperAdministrationAuthority.definitionCheck(for: $0) },
                publishRight: { operation in
                    HelperAdministrationAuthority.installRight(
                        comment: HelperAdministrationRight.description(for: operation))
                },
                launch: { HelperInstallerProcess.run(executable: $0, arguments: $1) })
        }
    }

    private let record: ProtectedHelperRecord
    private let dependencies: Dependencies
    private let lock = NSLock()
    private var served: Set<UUID> = []

    public init(record: ProtectedHelperRecord, dependencies: Dependencies) {
        self.record = record
        self.dependencies = dependencies
    }

    public func handle(_ request: HelperRequest,
                       prepareForInstaller: @Sendable () async -> Bool = { true }) async -> HelperAdministrationEngineResult {
        switch request.command {
        case .prepareAdministration:
            guard request.isAdmitted, let operation = request.administration else { return .refused }
            return dependencies.publishRight(operation) ? .prepared : .notStarted
        case .removeHelper:
            return await perform(.remove, request: request, prepareForInstaller: prepareForInstaller)
        case .updateHelper:
            return await perform(.update, request: request, prepareForInstaller: prepareForInstaller)
        case .ping, .sample, .appEnergySample, .diagnosticCapture, .prepareUpdate, .lowPowerModeCapability, .setLowPowerMode:
            return .refused
        }
    }

    private func perform(_ operation: HelperAdministrationOperation, request: HelperRequest,
                         prepareForInstaller: @Sendable () async -> Bool) async -> HelperAdministrationEngineResult {
        guard let form = request.authorizationForm, form.count == HelperAdministrationRight.externalFormLength else {
            return .refused
        }
        if isServed(request.id) { return .refused }
        switch dependencies.definitionCheck(operation) {
        case .weakened: return .refused
        case .unavailable: return .notStarted
        case .strict: break
        }
        switch dependencies.grant(form) {
        case .granted: break
        case .denied, .malformed: return .refused
        }
        guard dependencies.diskMatches(), dependencies.installerIdentityMatches() else { return .refused }
        guard claim(request.id) else { return .refused }
        switch operation {
        case .remove:
            guard await prepareForInstaller() else { return .failed }
            guard dependencies.diskMatches(), dependencies.installerIdentityMatches() else { return .refused }
            let invocation = HelperAdministrationArguments.remove(record: record)
            guard let result = dependencies.launch(invocation.executable, invocation.arguments) else { return .notStarted }
            return result.status == 0 ? .complete : .failed
        case .update:
            let preview = HelperAdministrationArguments.preflight(record: record)
            guard let preflight = dependencies.launch(preview.executable, preview.arguments),
                  preflight.status == 0,
                  let approval = HelperAdministrationApproval.digest(in: preflight.output) else { return .notStarted }
            guard await prepareForInstaller() else { return .failed }
            guard dependencies.diskMatches(), dependencies.installerIdentityMatches() else { return .refused }
            let rotate = HelperAdministrationArguments.rotate(record: record, approval: approval)
            guard let result = dependencies.launch(rotate.executable, rotate.arguments) else { return .notStarted }
            return result.status == 0 ? .complete : .failed
        }
    }

    private func isServed(_ id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return served.contains(id)
    }

    private func claim(_ id: UUID) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return served.insert(id).inserted
    }
}

public enum HelperAdministrationRights {
    /// Copies one named right. `rights` is a real set; callers do not pass NULL.
    public static func copyRights(auth: AuthorizationRef, flags: AuthorizationFlags) -> OSStatus {
        HelperAdministrationRight.name.withCString { name in
            var item = AuthorizationItem(name: name, valueLength: 0, value: nil, flags: 0)
            return withUnsafeMutablePointer(to: &item) { itemPointer in
                var rights = AuthorizationRights(count: 1, items: itemPointer)
                return AuthorizationCopyRights(auth, &rights, nil, flags, nil)
            }
        }
    }
}

public enum HelperAdministrationAuthority {
    /// Root rewrites the right. A non-root caller cannot be relied on to do this.
    public static func installRight(comment: String) -> Bool {
        var authorization: AuthorizationRef?
        guard AuthorizationCreate(nil, nil, [], &authorization) == errAuthorizationSuccess, let authorization else {
            return false
        }
        defer { AuthorizationFree(authorization, []) }
        let definition = HelperAdministrationRight.definition(comment: comment) as CFDictionary
        let status = HelperAdministrationRight.name.withCString { name in
            AuthorizationRightSet(authorization, name, definition, comment as CFString, nil, nil)
        }
        return status == errAuthorizationSuccess
    }

    /// Reads the right back. A weakened entry is rewritten and reported as weakened
    /// so this attempt is refused. The rewrite happens only on that refusal, not
    /// between a good grant and the check.
    public static func definitionCheck(for operation: HelperAdministrationOperation) -> HelperAdministrationDefinitionCheck {
        let comment = HelperAdministrationRight.description(for: operation)
        guard let definition = currentDefinition() else { return .unavailable }
        if HelperAdministrationRight.isStrict(definition, comment: comment) { return .strict }
        _ = installRight(comment: comment)
        return .weakened
    }

    /// Rebuilds the reference from the external form and copies the right with
    /// no interaction and no pre-authorization.
    public static func grant(externalForm: Data) -> HelperAdministrationGrant {
        guard externalForm.count == HelperAdministrationRight.externalFormLength else { return .malformed }
        var form = AuthorizationExternalForm()
        let copied = withUnsafeMutableBytes(of: &form) { buffer in
            externalForm.copyBytes(to: buffer)
        }
        guard copied == HelperAdministrationRight.externalFormLength else { return .malformed }
        var auth: AuthorizationRef?
        let created = AuthorizationCreateFromExternalForm(&form, &auth)
        guard created == errAuthorizationSuccess, let auth else { return .malformed }
        defer { AuthorizationFree(auth, []) }
        let status = HelperAdministrationRights.copyRights(
            auth: auth, flags: HelperAdministrationAuthorizationFlags.helperCheck)
        return status == errAuthorizationSuccess ? .granted : .denied
    }

    private static func currentDefinition() -> NSDictionary? {
        var dictionary: CFDictionary?
        let status = HelperAdministrationRight.name.withCString { name in
            AuthorizationRightGet(name, &dictionary)
        }
        guard status == errAuthorizationSuccess, let dictionary else { return nil }
        return dictionary as NSDictionary
    }
}

public enum HelperInstallerProcess {
    /// Runs the installer by path and argument array. There is no shell.
    /// The child gets its own process group. `Process` would leave it in the
    /// helper's group, and launchd kills that group when the installer bootouts
    /// the helper, so the installer would die before it finished.
    public static func run(executable: String, arguments: [String]) -> HelperProcessResult? {
        var outputPipe: [Int32] = [-1, -1]
        var errorPipe: [Int32] = [-1, -1]
        guard pipe(&outputPipe) == 0 else { return nil }
        guard pipe(&errorPipe) == 0 else {
            close(outputPipe[0]); close(outputPipe[1]); return nil
        }
        let devNull = open("/dev/null", O_RDONLY | O_CLOEXEC)
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        let actionsReady = posix_spawn_file_actions_init(&actions) == 0
        let attributesReady = actionsReady && posix_spawnattr_init(&attributes) == 0
        defer {
            if actionsReady { posix_spawn_file_actions_destroy(&actions) }
            if attributesReady { posix_spawnattr_destroy(&attributes) }
        }
        guard attributesReady else {
            close(outputPipe[0]); close(outputPipe[1]); close(errorPipe[0]); close(errorPipe[1])
            if devNull >= 0 { close(devNull) }
            return nil
        }
        if devNull >= 0 { _ = posix_spawn_file_actions_adddup2(&actions, devNull, STDIN_FILENO) }
        _ = posix_spawn_file_actions_adddup2(&actions, outputPipe[1], STDOUT_FILENO)
        _ = posix_spawn_file_actions_adddup2(&actions, errorPipe[1], STDERR_FILENO)
        for descriptor in [outputPipe[0], outputPipe[1], errorPipe[0], errorPipe[1], devNull] where descriptor >= 0 {
            _ = posix_spawn_file_actions_addclose(&actions, descriptor)
        }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETPGROUP)) == 0,
              posix_spawnattr_setpgroup(&attributes, 0) == 0 else {
            close(outputPipe[0]); close(outputPipe[1]); close(errorPipe[0]); close(errorPipe[1])
            if devNull >= 0 { close(devNull) }
            return nil
        }
        let argv = [executable] + arguments
        let copied = argv.map { strdup($0) }
        defer { for pointer in copied { free(pointer) } }
        guard copied.allSatisfy({ $0 != nil }) else {
            close(outputPipe[0]); close(outputPipe[1]); close(errorPipe[0]); close(errorPipe[1])
            if devNull >= 0 { close(devNull) }
            return nil
        }
        var cArgs: [UnsafeMutablePointer<CChar>?] = copied
        cArgs.append(nil)
        var pid: pid_t = 0
        let spawned = cArgs.withUnsafeMutableBufferPointer { buffer in
            posix_spawn(&pid, executable, &actions, &attributes, buffer.baseAddress, environ)
        }
        close(outputPipe[1]); close(errorPipe[1])
        if devNull >= 0 { close(devNull) }
        guard spawned == 0 else {
            close(outputPipe[0]); close(errorPipe[0]); return nil
        }
        let outputRead = outputPipe[0]
        let errorRead = errorPipe[0]
        let box = OutputBox()
        let group = DispatchGroup()
        group.enter()
        DispatchQueue.global().async {
            box.setOutput(readAll(outputRead))
            close(outputRead)
            group.leave()
        }
        group.enter()
        DispatchQueue.global().async {
            _ = readAll(errorRead)
            close(errorRead)
            group.leave()
        }
        var status: Int32 = 0
        var waited: pid_t = 0
        repeat { waited = waitpid(pid, &status, 0) } while waited < 0 && errno == EINTR
        group.wait()
        // A lost wait is not success. The installer may still be running, so the
        // caller must not start a second one.
        guard waited == pid else { return HelperProcessResult(status: 1, output: "") }
        let code: Int32 = (status & 0x7f) == 0 ? (status >> 8) & 0xff : status
        return HelperProcessResult(status: code, output: String(data: box.output, encoding: .utf8) ?? "")
    }

    private static func readAll(_ descriptor: Int32) -> Data {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let count = buffer.withUnsafeMutableBytes { Darwin.read(descriptor, $0.baseAddress, $0.count) }
            if count > 0 { data.append(buffer, count: count) }
            else if count == 0 || errno != EINTR { break }
        }
        return data
    }

    private final class OutputBox: @unchecked Sendable {
        private let lock = NSLock()
        private var data = Data()
        func setOutput(_ data: Data) { lock.withLock { self.data = data } }
        var output: Data { lock.withLock { data } }
    }
}
