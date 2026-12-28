import Foundation
import Security
import XCTest
#if SWIFT_PACKAGE
import WattHelperShared
#endif
@testable import Watt

private final class AdministrationCounts: @unchecked Sendable {
    private let lock = NSLock()
    private var helper = 0
    private var scripts = 0
    func addHelper() { lock.withLock { helper += 1 } }
    func addOsascript() { lock.withLock { scripts += 1 } }
    var helperCalls: Int { lock.withLock { helper } }
    var osascript: Int { lock.withLock { scripts } }
}

@MainActor
final class HelperAdministrationTests: XCTestCase {
    private func record() throws -> ProtectedHelperRecord {
        let installation = try XCTUnwrap(UUID(uuidString: "11111111-2222-4333-8444-555555555555"))
        return try ProtectedHelperRecord(
            installationID: installation, generation: 2, build: 1_003_001,
            appHashes: [Data(repeating: 1, count: 20)],
            helperHashes: [Data(repeating: 2, count: 20)],
            maintenanceHashes: [Data(repeating: 3, count: 20)])
    }

    private func form(_ byte: UInt8 = 7, count: Int = 32) -> Data {
        Data(repeating: byte, count: count)
    }

    private func request(_ command: HelperCommand, id: UUID = UUID(), form: Data? = nil,
                         administration: HelperAdministrationOperation? = nil) -> HelperRequest {
        HelperRequest(command: command, id: id, generation: UUID(), authorizationForm: form, administration: administration)
    }

    private final class LaunchLog: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var calls: [(String, [String])] = []
        var results: [HelperProcessResult?] = []
        func run(executable: String, arguments: [String]) -> HelperProcessResult? {
            lock.lock()
            calls.append((executable, arguments))
            let result = results.isEmpty ? HelperProcessResult(status: 0, output: "") : results.removeFirst()
            lock.unlock()
            return result
        }
    }

    private func engine(record: ProtectedHelperRecord, launch: LaunchLog,
                        grant: HelperAdministrationGrant = .granted,
                        disk: Bool = true, identity: Bool = true,
                        definition: HelperAdministrationDefinitionCheck = .strict,
                        publish: Bool = true) -> HelperAdministrationEngine {
        HelperAdministrationEngine(record: record, dependencies: .init(
            grant: { _ in grant },
            diskMatches: { disk },
            installerIdentityMatches: { identity },
            definitionCheck: { _ in definition },
            publishRight: { _ in publish },
            launch: { launch.run(executable: $0, arguments: $1) }))
    }

    func testRouteChoice() {
        let pinned = HelperAdministrationRouteFacts(protectedRecordExists: true, helperAnswersPing: true, runningAppIsPinnedCopy: true)
        XCTAssertEqual(pinned.route, .helper)
        XCTAssertEqual(HelperAdministrationRouteFacts(protectedRecordExists: false, helperAnswersPing: true, runningAppIsPinnedCopy: true).route, .osascript)
        XCTAssertEqual(HelperAdministrationRouteFacts(protectedRecordExists: true, helperAnswersPing: false, runningAppIsPinnedCopy: true).route, .osascript)
        XCTAssertEqual(HelperAdministrationRouteFacts(protectedRecordExists: true, helperAnswersPing: true, runningAppIsPinnedCopy: false).route, .osascript)
        XCTAssertEqual(HelperAdministrationRouteFacts.unavailable.route, .osascript)
    }

    func testRightDefinitionStaysStrict() {
        let comment = HelperAdministrationRight.removeDescription
        let definition = HelperAdministrationRight.definition(comment: comment)
        XCTAssertEqual(definition["class"] as? String, "user")
        XCTAssertEqual(definition["group"] as? String, "admin")
        XCTAssertEqual(definition["authenticate-user"] as? Bool, true)
        XCTAssertEqual(definition["shared"] as? Bool, false)
        XCTAssertEqual(definition["session-owner"] as? Bool, false)
        XCTAssertEqual(definition["allow-root"] as? Bool, false)
        XCTAssertEqual(definition["timeout"] as? Int, 10)
        XCTAssertEqual(HelperAdministrationRight.externalFormLength, 32)
        XCTAssertEqual(HelperAdministrationRight.timeoutSeconds, 10)
        XCTAssertNil(definition["password-only"])
        XCTAssertNotEqual(definition["password-only"] as? Bool, true)
        XCTAssertTrue(HelperAdministrationRight.isStrict(definition, comment: comment))

        for weakenedKey in ["allow-root", "shared", "session-owner", "password-only"] {
            var weakened = definition
            weakened[weakenedKey] = true
            XCTAssertFalse(HelperAdministrationRight.isStrict(weakened, comment: comment), weakenedKey)
        }
        var otherGroup = definition
        otherGroup["group"] = "staff"
        XCTAssertFalse(HelperAdministrationRight.isStrict(otherGroup, comment: comment))
        var longTimeout = definition
        longTimeout["timeout"] = 300
        XCTAssertFalse(HelperAdministrationRight.isStrict(longTimeout, comment: comment))
        var oddPasswordOnly = definition
        oddPasswordOnly["password-only"] = "yes"
        XCTAssertFalse(HelperAdministrationRight.isStrict(oddPasswordOnly, comment: comment))
        let cocoa = NSDictionary(dictionary: [
            "class": "user", "group": "admin", "authenticate-user": true, "shared": false,
            "session-owner": false, "allow-root": false, "timeout": 10, "comment": comment, "password-only": true
        ])
        XCTAssertFalse(HelperAdministrationRight.isStrict(cocoa, comment: comment))
    }

    func testHelperCheckDoesNotAllowInteractionOrPreAuthorization() {
        XCTAssertEqual(HelperAdministrationAuthorizationFlags.helperCheck, .extendRights)
        XCTAssertFalse(HelperAdministrationAuthorizationFlags.helperCheck.contains(.interactionAllowed))
        XCTAssertFalse(HelperAdministrationAuthorizationFlags.helperCheck.contains(.preAuthorize))
        XCTAssertTrue(HelperAdministrationAuthorizationFlags.appPrompt.contains(.interactionAllowed))
        XCTAssertTrue(HelperAdministrationAuthorizationFlags.appPrompt.contains(.extendRights))
        XCTAssertFalse(HelperAdministrationAuthorizationFlags.appPrompt.contains(.preAuthorize))
    }

    func testAdministrationCopyHasNoDashes() {
        let strings = [
            SettingsRootView.helperRemovalNeedsAdministrator,
            HelperAdministrationRight.removeDescription,
            HelperAdministrationRight.updateDescription
        ]
        XCTAssertEqual(strings[0], "Removing the helper needs Touch ID or your administrator password. The helper is still on.")
        XCTAssertEqual(HelperAdministrationRight.removeDescription, "Watt? wants to remove its helper.")
        XCTAssertEqual(HelperAdministrationRight.updateDescription, "Watt? wants to update its helper.")
        for text in strings {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.contains("\u{2013}"), text)
        }
    }

    func testAdministrationRequestRoundTripRejectsAClientPath() throws {
        let request = HelperRequest(command: .removeHelper, generation: UUID(), authorizationForm: form())
        let data = try HelperWire.encode(request)
        XCTAssertEqual(try HelperWire.decodeRequest(data), request)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["source"] = FixtureLocations.path("tmp", "not-the-protected-copy")
        XCTAssertThrowsError(try HelperWire.decodeRequest(try JSONSerialization.data(withJSONObject: object)))
        XCTAssertFalse(HelperRequest(command: .removeHelper, generation: UUID()).isAdmitted)
        XCTAssertFalse(HelperRequest(command: .updateHelper, generation: UUID(), authorizationForm: form(count: 31)).isAdmitted)
        XCTAssertTrue(HelperRequest(command: .updateHelper, generation: UUID(), authorizationForm: form()).isAdmitted)
        XCTAssertFalse(HelperRequest(command: .prepareAdministration, generation: UUID()).isAdmitted)
        XCTAssertTrue(HelperRequest(command: .prepareAdministration, generation: UUID(), administration: .update).isAdmitted)
        XCTAssertFalse(HelperRequest(command: .prepareAdministration, generation: UUID(),
                                    authorizationForm: form(), administration: .remove).isAdmitted)
    }

    func testHelperRefusesAMissingMalformedOrUngrantedFormWithoutRunningTheInstaller() async throws {
        let installed = try record()
        for (label, request, grant) in [
            ("missing", self.request(.removeHelper), HelperAdministrationGrant.granted),
            ("short", self.request(.removeHelper, form: form(count: 31)), .granted),
            ("long", self.request(.updateHelper, form: form(count: 33)), .granted),
            ("denied", self.request(.removeHelper, form: form()), .denied),
            ("malformed", self.request(.updateHelper, form: form()), .malformed)
        ] as [(String, HelperRequest, HelperAdministrationGrant)] {
            let launch = LaunchLog()
            let result = await engine(record: installed, launch: launch, grant: grant).handle(request)
            XCTAssertEqual(result, .refused, label)
            XCTAssertTrue(launch.calls.isEmpty, label)
        }
    }

    func testHelperRefusesAReplayedOperationWithoutRunningTheInstallerAgain() async throws {
        let installed = try record()
        let launch = LaunchLog()
        let administration = engine(record: installed, launch: launch)
        let id = UUID()
        let first = await administration.handle(request(.removeHelper, id: id, form: form()))
        let replayed = await administration.handle(request(.removeHelper, id: id, form: form()))
        XCTAssertEqual(first, .complete)
        XCTAssertEqual(replayed, .refused)
        XCTAssertEqual(launch.calls.count, 1)
    }

    func testHelperBuildsInstallerArgumentsFromTheRecordOnly() async throws {
        let installed = try record()
        let executable = FixtureLocations.path("Library", "Application Support", "Watt", "generations", "11111111-2222-4333-8444-555555555555-2", "Watt.app", "Contents", "MacOS", "WattHelperInstaller")
        XCTAssertEqual(HelperAdministrationArguments.installerExecutable(record: installed), executable)
        let remove = HelperAdministrationArguments.remove(record: installed)
        XCTAssertEqual(remove.executable, executable)
        XCTAssertEqual(remove.arguments, [
            "--remove-helper", "--installation", "11111111-2222-4333-8444-555555555555", "--generation", "2"
        ])

        let digest = String(repeating: "cd", count: 32)
        let launch = LaunchLog()
        launch.results = [
            HelperProcessResult(status: 0, output: "Approval: \(digest)\n"),
            HelperProcessResult(status: 0, output: "Installed\n")
        ]
        let administration = engine(record: installed, launch: launch)
        let updated = await administration.handle(request(.updateHelper, form: form(9)))
        XCTAssertEqual(updated, .complete)
        XCTAssertEqual(launch.calls.map(\.0), [executable, executable])
        XCTAssertEqual(launch.calls.map(\.1), [
            ["--preflight", "--source", installed.applicationURL.path],
            ["--rotate-reviewed", "--source", installed.applicationURL.path, "--approval", digest]
        ])
        let again = LaunchLog()
        again.results = [HelperProcessResult(status: 1, output: "refused\n")]
        let preflightFailed = await engine(record: installed, launch: again).handle(request(.updateHelper, form: form(3)))
        XCTAssertEqual(preflightFailed, .notStarted)
        XCTAssertEqual(again.calls.map(\.1), [["--preflight", "--source", installed.applicationURL.path]])
    }

    func testRecordMismatchIdentityFailureAndWeakenedRightDoNotRunTheInstaller() async throws {
        let installed = try record()
        for (label, disk, identity, definition, expected) in [
            ("record", false, true, HelperAdministrationDefinitionCheck.strict, HelperAdministrationEngineResult.refused),
            ("identity", true, false, .strict, .refused),
            ("weakened", true, true, .weakened, .refused),
            ("unread", true, true, .unavailable, .notStarted)
        ] as [(String, Bool, Bool, HelperAdministrationDefinitionCheck, HelperAdministrationEngineResult)] {
            let launch = LaunchLog()
            let result = await engine(record: installed, launch: launch, disk: disk, identity: identity, definition: definition)
                .handle(request(.removeHelper, form: form()))
            XCTAssertEqual(result, expected, label)
            XCTAssertTrue(launch.calls.isEmpty, label)
        }
    }

    func testAuthorizedRemovalDrainsPowerWritesBeforeLaunchingInstaller() async throws {
        let installed = try record()
        let launch = LaunchLog()
        let counts = AdministrationCounts()
        let denied = await engine(record: installed, launch: launch, grant: .denied)
            .handle(request(.removeHelper, form: form()), prepareForInstaller: { counts.addHelper(); return true })
        XCTAssertEqual(denied, .refused)
        XCTAssertEqual(counts.helperCalls, 0)
        let drainFailed = await engine(record: installed, launch: launch)
            .handle(request(.removeHelper, form: form()), prepareForInstaller: { counts.addHelper(); return false })
        XCTAssertEqual(drainFailed, .failed)
        XCTAssertEqual(counts.helperCalls, 1)
        XCTAssertTrue(launch.calls.isEmpty)
        let removed = await engine(record: installed, launch: launch)
            .handle(request(.removeHelper, form: form()), prepareForInstaller: { counts.addHelper(); return true })
        XCTAssertEqual(removed, .complete)
        XCTAssertEqual(counts.helperCalls, 2)
        XCTAssertEqual(launch.calls.count, 1)
    }

    func testReplyMappingDoesNotFallBackAfterTheInstallerStarts() throws {
        XCTAssertEqual(HelperAdministrationTransportMapping.followUp(for: .complete), .success)
        XCTAssertEqual(HelperAdministrationTransportMapping.followUp(for: .refused), .refused)
        XCTAssertEqual(HelperAdministrationTransportMapping.followUp(for: .notStarted), .fallBackOnce)
        XCTAssertEqual(HelperAdministrationTransportMapping.followUp(for: .failed), .failedAfterStart)
        XCTAssertEqual(HelperAdministrationTransportMapping.followUpAfterSend(HelperTransportFailure.timedOut), .failedAfterStart)
        let request = HelperRequest(command: .removeHelper, generation: UUID(), authorizationForm: form())
        let reply = HelperReply(request: request, build: "test", daemonInstance: UUID(), status: .unavailable)
        XCTAssertEqual(reply.engineResult, .failed)
    }

    func testProtectedRemovalKeepsOsascriptForTheFallbackAndSkipsItWhenTheHelperFinishes() async throws {
        let installed = try record()
        let expected = HelperBundleInstall.Command(
            executable: FixtureLocations.path("Library", "Application Support", "Watt", "generations", "11111111-2222-4333-8444-555555555555-2", "Watt.app", "Contents", "MacOS", "WattHelperInstaller"),
            arguments: ["--remove-helper", "--installation", "11111111-2222-4333-8444-555555555555", "--generation", "2"],
            privileged: true)
        var commands: [HelperBundleInstall.Command] = []
        let finished = ProtectedHelperLifecycle(record: installed, candidate: { throw ServiceFailure.untrustedIdentity },
                                                recordPresent: { true }, helperAbsent: { false },
                                                administrator: { commands.append($0); return .success("") },
                                                helperRemoval: { .success })
        try await finished.unregister(receipt: OperationReceipt(createdAt: Date()))
        XCTAssertTrue(commands.isEmpty)

        let cancelled = ProtectedHelperLifecycle(record: installed, candidate: { throw ServiceFailure.untrustedIdentity },
                                                 recordPresent: { true }, helperAbsent: { false },
                                                 administrator: { commands.append($0); return .success("") },
                                                 helperRemoval: { .cancelled })
        do {
            try await cancelled.unregister(receipt: OperationReceipt(createdAt: Date()))
            XCTFail("a cancelled authorization is not a removal")
        } catch {
            XCTAssertEqual(error as? ServiceFailure, .cancelled)
        }
        XCTAssertTrue(commands.isEmpty, "cancel does not show the password prompt")

        let fallback = ProtectedHelperLifecycle(record: installed, candidate: { throw ServiceFailure.untrustedIdentity },
                                                recordPresent: { true }, helperAbsent: { false },
                                                administrator: { commands.append($0); return .success("") },
                                                helperRemoval: { .fallBackOnce })
        try await fallback.unregister(receipt: OperationReceipt(createdAt: Date()))
        XCTAssertEqual(commands, [expected])
    }

    func testProtectedRemovalConfirmsAbsenceAfterHelperConnectionEnds() async throws {
        let installed = try record()
        var recordChecks = 0
        var absenceChecks = 0
        let lifecycle = ProtectedHelperLifecycle(record: installed, candidate: { throw ServiceFailure.untrustedIdentity },
                                                recordPresent: { recordChecks += 1; return recordChecks == 1 },
                                                helperAbsent: { absenceChecks += 1; return absenceChecks > 1 },
                                                administrator: { _ in XCTFail("Never install twice"); return .failure(.unknownStatus) },
                                                helperRemoval: { .failedAfterStart })
        try await lifecycle.unregister(receipt: OperationReceipt(createdAt: Date()))
        XCTAssertEqual(recordChecks, 3)
        XCTAssertEqual(absenceChecks, 2)
    }

    func testLaunchUpdateUsesTheHelperOnlyForThePinnedCopy() async {
        let bundle = URL(fileURLWithPath: FixtureLocations.installedApp)
        let pinned = HelperAdministrationRouteFacts(protectedRecordExists: true, helperAnswersPing: true, runningAppIsPinnedCopy: true)
        let unpinned = HelperAdministrationRouteFacts(protectedRecordExists: true, helperAnswersPing: true, runningAppIsPinnedCopy: false)
        let counts = AdministrationCounts()
        let finished = await LaunchHelperUpdate.install(bundle: bundle, executable: { _ in true }, administration: LaunchHelperAdministration(
            facts: { pinned }, update: { counts.addHelper(); return .success }
        ), run: { _ in
            counts.addOsascript()
            return .success("")
        })
        XCTAssertNil(finished)
        XCTAssertEqual(counts.helperCalls, 1)
        XCTAssertEqual(counts.osascript, 0)

        let cancelled = await LaunchHelperUpdate.install(bundle: bundle, executable: { _ in true }, administration: LaunchHelperAdministration(
            facts: { pinned }, update: { .cancelled }
        ), run: { _ in
            counts.addOsascript()
            return .success("")
        })
        XCTAssertEqual(cancelled, .cancelled)
        XCTAssertEqual(counts.osascript, 0)

        let digest = String(repeating: "ab", count: 32)
        var commands: [HelperBundleInstall.Command] = []
        let fellBack = await LaunchHelperUpdate.install(bundle: bundle, executable: { _ in true }, administration: LaunchHelperAdministration(
            facts: { pinned }, update: { .fallBackOnce }
        ), run: { command in
            commands.append(command)
            if command.arguments.first == "--preflight" { return .success("Approval: \(digest)\n") }
            return .success("installed\n")
        })
        XCTAssertNil(fellBack)
        XCTAssertEqual(commands.count, 2)
        XCTAssertEqual(commands[0].privileged, false)
        XCTAssertEqual(commands[1].arguments, ["--rotate-reviewed", "--source", bundle.path, "--approval", digest])

        let stayed = await LaunchHelperUpdate.install(bundle: bundle, executable: { _ in true }, administration: LaunchHelperAdministration(
            facts: { unpinned }, update: {
                XCTFail("a newer unpinned copy stays on the password prompt")
                return .success
            }
        ), run: { command in
            commands.append(command)
            if command.arguments.first == "--preflight" { return .success("Approval: \(digest)\n") }
            return .failure(.cancelled)
        })
        XCTAssertEqual(stayed, .cancelled)
        XCTAssertEqual(commands.count, 4)
    }
}
