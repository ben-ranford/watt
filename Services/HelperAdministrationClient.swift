import Foundation
import Security
#if SWIFT_PACKAGE
import WattHelperShared
#endif

/// Keeps the AuthorizationRef alive until the helper has answered. Freeing it
/// earlier invalidates the external form.
final class HelperAuthorizationSession: @unchecked Sendable {
    private let lock = NSLock()
    private var authorization: AuthorizationRef?
    let externalForm: Data
    let operationID: UUID

    init(authorization: AuthorizationRef, externalForm: Data, operationID: UUID) {
        self.authorization = authorization
        self.externalForm = externalForm
        self.operationID = operationID
    }

    func release() {
        let auth = lock.withLock { () -> AuthorizationRef? in
            let current = authorization
            authorization = nil
            return current
        }
        if let auth { AuthorizationFree(auth, []) }
    }

    deinit { release() }
}

enum HelperAuthorizationPromptOutcome: Sendable {
    case granted(HelperAuthorizationSession)
    case cancelled
    case denied
    case failed
}

enum HelperAuthorizationPrompt {
    /// Shows the system dialog and waits until the person answers. There is no
    /// app deadline. The helper has already published this operation's description.
    static func ask(operation: HelperAdministrationOperation) async -> HelperAuthorizationPromptOutcome {
        // The dialog sentence was published for this operation. An empty sentence is not a prompt.
        guard !HelperAdministrationRight.description(for: operation).isEmpty else { return .failed }
        return await Task.detached {
            askSync()
        }.value
    }

    private static func askSync() -> HelperAuthorizationPromptOutcome {
        var authorization: AuthorizationRef?
        let created = AuthorizationCreate(nil, nil, [], &authorization)
        guard created == errAuthorizationSuccess, let authorization else { return .failed }
        let status = HelperAdministrationRights.copyRights(
            auth: authorization, flags: HelperAdministrationAuthorizationFlags.appPrompt)
        switch status {
        case errAuthorizationSuccess:
            break
        case errAuthorizationCanceled:
            AuthorizationFree(authorization, [])
            return .cancelled
        case errAuthorizationDenied:
            AuthorizationFree(authorization, [])
            return .denied
        default:
            AuthorizationFree(authorization, [])
            return .failed
        }
        var form = AuthorizationExternalForm()
        let made = AuthorizationMakeExternalForm(authorization, &form)
        guard made == errAuthorizationSuccess else {
            AuthorizationFree(authorization, [])
            return .failed
        }
        let bytes = withUnsafeBytes(of: form) { Data($0.prefix(HelperAdministrationRight.externalFormLength)) }
        guard bytes.count == HelperAdministrationRight.externalFormLength else {
            AuthorizationFree(authorization, [])
            return .failed
        }
        return .granted(HelperAuthorizationSession(
            authorization: authorization, externalForm: bytes, operationID: UUID()))
    }
}

enum HelperAdministrationTransportMapping {
    static func followUp(for result: HelperAdministrationEngineResult) -> HelperAdministrationFollowUp {
        switch result {
        case .prepared, .complete: return .success
        case .refused: return .refused
        case .notStarted: return .fallBackOnce
        case .failed: return .failedAfterStart
        }
    }

    /// The request was already handed to the helper. A lost reply is not proof
    /// that the installer never started, so this does not fall back.
    static func followUpAfterSend(_ error: Error) -> HelperAdministrationFollowUp {
        _ = error
        return .failedAfterStart
    }
}

@MainActor
enum HelperAdministrationCoordinator {
    static func launchFacts(bundle: Bundle = .main) async -> HelperAdministrationRouteFacts {
        let facts = LaunchHelperFacts.current(bundle: bundle)
        let pinned = facts.runningIsProtectedCopy && facts.runningMatchesPins
        guard facts.helperInstalled, pinned else {
            return HelperAdministrationRouteFacts(
                protectedRecordExists: facts.helperInstalled,
                helperAnswersPing: false,
                runningAppIsPinnedCopy: pinned)
        }
        return HelperAdministrationRouteFacts(
            protectedRecordExists: true,
            helperAnswersPing: await probe(),
            runningAppIsPinnedCopy: true)
    }

    static func attemptUpdate() async -> HelperAdministrationFollowUp {
        guard let record = try? ProtectedHelperRecord.read() else { return .fallBackOnce }
        let transport = ProductionHelperIPC(trust: .protectedInstallation(record))
        let followUp = await perform(operation: .update, transport: transport)
        transport.invalidate()
        return followUp
    }

    static func attemptRemoval(record: ProtectedHelperRecord, transport: ProductionHelperIPC) async -> HelperAdministrationFollowUp {
        let facts = await removalFacts(record: record, transport: transport)
        guard facts.route == .helper else { return .fallBackOnce }
        return await perform(operation: .remove, transport: transport)
    }

    static func perform(operation: HelperAdministrationOperation, transport: ProductionHelperIPC) async -> HelperAdministrationFollowUp {
        guard await prepare(operation, transport: transport) else { return .fallBackOnce }
        switch await HelperAuthorizationPrompt.ask(operation: operation) {
        case .cancelled:
            return .cancelled
        case .denied:
            return .refused
        case .failed:
            return .fallBackOnce
        case .granted(let session):
            let followUp = await send(operation, session: session, transport: transport)
            session.release()
            return followUp
        }
    }

    private static func removalFacts(record: ProtectedHelperRecord,
                                    transport: ProductionHelperIPC) async -> HelperAdministrationRouteFacts {
        let pinned = runningAppMatches(record)
        let recordOK = (try? ProtectedHelperRecord.read(expectedInstallationID: record.installationID)) == record
        var answers = false
        if pinned && recordOK {
            do {
                _ = try await transport.connect()
                answers = true
            } catch {
                answers = false
            }
        }
        return HelperAdministrationRouteFacts(
            protectedRecordExists: recordOK,
            helperAnswersPing: answers,
            runningAppIsPinnedCopy: pinned)
    }

    private static func runningAppMatches(_ record: ProtectedHelperRecord) -> Bool {
        guard let executable = Bundle.main.executableURL else { return false }
        let policy = HelperTrustPolicy.protectedInstallation(record)
        return (try? policy.verifyExecutable(at: executable, helper: false)) != nil
    }

    private static func probe() async -> Bool {
        guard let record = try? ProtectedHelperRecord.read() else { return false }
        let transport = ProductionHelperIPC(trust: .protectedInstallation(record))
        let answered: Bool
        do {
            _ = try await transport.connect()
            answered = true
        } catch {
            answered = false
        }
        transport.invalidate()
        return answered
    }

    private static func prepare(_ operation: HelperAdministrationOperation, transport: ProductionHelperIPC) async -> Bool {
        let request = HelperRequest(command: .prepareAdministration, generation: UUID(), administration: operation)
        do {
            try transport.openConnection()
            let reply = try await transport.request(request)
            return reply.status == .administrationComplete
        } catch {
            return false
        }
    }

    private static func send(_ operation: HelperAdministrationOperation, session: HelperAuthorizationSession,
                             transport: ProductionHelperIPC) async -> HelperAdministrationFollowUp {
        let command: HelperCommand = operation == .remove ? .removeHelper : .updateHelper
        let request = HelperRequest(command: command, id: session.operationID, generation: UUID(),
                                    authorizationForm: session.externalForm)
        do {
            try transport.openConnection()
            let reply = try await transport.request(request)
            return HelperAdministrationTransportMapping.followUp(for: reply.engineResult)
        } catch {
            return HelperAdministrationTransportMapping.followUpAfterSend(error)
        }
    }
}

extension HelperReply {
    var engineResult: HelperAdministrationEngineResult {
        switch status {
        case .administrationComplete: return .complete
        case .administrationRefused: return .refused
        case .administrationNotStarted: return .notStarted
        case .administrationFailed: return .failed
        case .ready, .sourceUnvalidated, .preparingUpdate, .busy, .unavailable:
            return .failed
        }
    }
}
