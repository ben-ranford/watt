import XCTest
import ServiceManagement
import Darwin
@testable import Watt
#if SWIFT_PACKAGE
@testable import WattMaintenanceShared
#endif

@MainActor
final class HarmlessMaintenanceWriter {
    let executable: String
    let pid: pid_t
    private let input: FileHandle
    private let launcher: Process

    init(directory: URL, reparent: Bool = false) throws {
        let source = directory.appendingPathComponent("held-writer.c")
        executable = directory.appendingPathComponent("held-writer").path
        try "#include <unistd.h>\nint main(void) { char byte; return read(0, &byte, 1) < 0; }"
            .write(to: source, atomically: true, encoding: .utf8)
        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: FixtureLocations.path("usr", "bin", "clang"))
        compiler.arguments = [source.path, "-o", executable]
        try compiler.run()
        compiler.waitUntilExit()
        guard compiler.terminationStatus == 0 else { throw CocoaError(.executableLoad) }

        let pipe = Pipe()
        input = pipe.fileHandleForWriting
        launcher = Process()
        launcher.standardInput = pipe
        launcher.standardError = FileHandle.nullDevice
        if reparent {
            let report = Pipe()
            launcher.executableURL = URL(fileURLWithPath: FixtureLocations.shell)
            launcher.arguments = ["-c", "exec 3<&0; \"$1\" <&3 >/dev/null & echo \"$!\"", "sh", executable]
            launcher.standardOutput = report
            try launcher.run()
            launcher.waitUntilExit()
            let output = String(decoding: report.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            pid = try XCTUnwrap(pid_t(output.trimmingCharacters(in: .whitespacesAndNewlines)))
        } else {
            launcher.executableURL = URL(fileURLWithPath: executable)
            launcher.standardOutput = FileHandle.nullDevice
            try launcher.run()
            pid = launcher.processIdentifier
        }
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while Self.path(of: pid) != executable, ContinuousClock.now < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
        guard Self.path(of: pid) == executable else {
            try? input.close()
            throw CocoaError(.executableLoad)
        }
    }

    static func path(of pid: pid_t) -> String? {
        var bytes = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        guard proc_pidpath(pid, &bytes, UInt32(bytes.count)) > 0 else { return nil }
        return HelperProcessInventory.terminatedUTF8(bytes)
    }

    func provesStopped(helperPath: String) -> Bool {
        MaintenanceProcessWitness.mutationProcessesAbsent(helperPath: helperPath, owner: geteuid(),
                                                          executable: executable, pids: [pid])
    }

    func release() {
        try? input.close()
        let deadline = ContinuousClock.now.advanced(by: .seconds(2))
        while Self.path(of: pid) == executable, ContinuousClock.now < deadline {
            Thread.sleep(forTimeInterval: 0.01)
        }
    }
}

@MainActor
final class ProductionHelperLifecycleTests: XCTestCase {
    final class System: HelperRegistrationSystem {
        var registrationStatus: SMAppService.Status = .notRegistered
        var registrations = 0
        var removals = 0
        var failRemoval = false
        var failRegistration = false
        var unregisterInFlight = false
        var timeoutWithPendingCallback = false
        var beforeUnregister: (() -> Void)?
        func register() throws {
            registrations += 1
            if failRegistration { throw ServiceFailure.denied }
            registrationStatus = .requiresApproval
        }
        func unregister() async throws {
            beforeUnregister?()
            removals += 1
            if timeoutWithPendingCallback {
                unregisterInFlight = true
                registrationStatus = .notRegistered
                throw ServiceFailure.timedOut
            }
            if failRemoval { throw ServiceFailure.denied }
            registrationStatus = .notRegistered
        }
    }
    func make(_ system: System, url: URL, absent: @escaping () -> Bool = { true },
              build: @escaping () -> String? = { "2" }) throws -> ProductionHelperLifecycle {
        try ProductionHelperLifecycle(system: system, journalURL: url, targetBuild: "2",
            candidate: { HelperPeer(identifier: "helper", team: "TEAM", protocolVersion: 1) },
            installedBuild: { build() }, processesAbsent: { absent() })
    }
    func testNativeStatusMappingDoesNotTreatLookupFailureAsAbsence() throws {
        XCTAssertThrowsError(try ProductionHelperLifecycle.map(.notFound))
        guard case .requiresApproval = try ProductionHelperLifecycle.map(.requiresApproval) else { return XCTFail() }
        guard case .absent = try ProductionHelperLifecycle.map(.notRegistered) else { return XCTFail() }
    }
    func testRegistrationReceiptSurvivesRestartWithoutRepeatingEffect() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let system = System()
        let receipt = OperationReceipt(createdAt: Date())
        let first = try make(system, url: url)
        try await first.register(receipt: receipt)
        let restarted = try make(system, url: url)
        try await restarted.register(receipt: receipt)
        XCTAssertEqual(system.registrations, 1)
        XCTAssertEqual(restarted.journal?.phase, .complete)
    }
    func testRemovalWaitsForIndependentCessationAndCanResume() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let system = System(); system.registrationStatus = .enabled
        let receipt = OperationReceipt(createdAt: Date())
        var absent = false
        let first = try make(system, url: url, absent: { absent })
        await assertAsyncFailure(try await first.unregister(receipt: receipt), "child still active")
        XCTAssertEqual(first.journal?.phase, .unregistered)
        absent = true
        let restarted = try make(system, url: url)
        try await restarted.unregister(receipt: receipt)
        XCTAssertEqual(system.removals, 1)
        XCTAssertEqual(restarted.journal?.phase, .complete)
    }
    func testPendingUnregisterNeverBlindlyRepeatsAndBlocksReplacement() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let system = System(); system.registrationStatus = .enabled; system.timeoutWithPendingCallback = true
        let receipt = OperationReceipt(createdAt: Date())
        let first = try make(system, url: url)
        await assertAsyncFailure(try await first.update(receipt: receipt))
        system.unregisterInFlight = true
        let restarted = try make(system, url: url)
        await assertAsyncFailure(try await restarted.update(receipt: receipt))
        XCTAssertEqual(system.removals, 1)
        XCTAssertEqual(system.registrations, 0)
        XCTAssertEqual(restarted.journal?.phase, .unregistering)
    }
    func testUpdateRequiresMatchingBuildAfterUnregisterCompletes() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let system = System(); system.registrationStatus = .enabled
        let receipt = OperationReceipt(createdAt: Date())
        var build = "1"
        let driver = try make(system, url: url, build: { build })
        await assertAsyncFailure(try await driver.update(receipt: receipt))
        XCTAssertEqual(driver.journal?.phase, .registering)
        build = "2"
        try await driver.update(receipt: receipt)
        let applied = try await driver.updateApplied(receipt: receipt)
        XCTAssertTrue(applied)
        XCTAssertEqual(system.removals, 1)
        XCTAssertEqual(system.registrations, 1)
    }

    func testCertificateReplacementWaitsForHeldMutationAcrossRestart() async throws {
        let directory = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".watt-writer-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let child = try HarmlessMaintenanceWriter(directory: directory)
        defer { child.release() }
        let helper = try XCTUnwrap(HarmlessMaintenanceWriter.path(of: getpid()))
        let provesStopped = { child.provesStopped(helperPath: helper) }
        XCTAssertTrue(child.provesStopped(helperPath: directory.appendingPathComponent("WattHelper").path))
        let unavailableChildPath: (pid_t) -> String? = { pid in
            if pid == child.pid { errno = ESRCH; return nil }
            return HarmlessMaintenanceWriter.path(of: pid)
        }
        // A failed path lookup still recognizes the live writer by name and lineage.
        XCTAssertFalse(MaintenanceProcessWitness.mutationProcessesAbsent(helperPath: helper, owner: geteuid(),
            executable: child.executable, pids: [child.pid], pathForPID: unavailableChildPath))
        // With both lookups unavailable, BSD info still shows a live matching UID.
        XCTAssertFalse(MaintenanceProcessWitness.mutationProcessesAbsent(helperPath: helper, owner: geteuid(),
            executable: child.executable, pids: [child.pid], pathForPID: unavailableChildPath,
            nameForPID: { _ in errno = ESRCH; return nil }))
        XCTAssertEqual(HarmlessMaintenanceWriter.path(of: child.pid), child.executable)
        let system = System(); system.registrationStatus = .enabled
        let receipt = OperationReceipt(createdAt: Date())
        let journalURL = directory.appendingPathComponent("lifecycle.json")
        let driver = try make(system, url: journalURL, absent: provesStopped)
        await assertAsyncFailure(try await driver.update(receipt: receipt), "Held child must block registration")
        XCTAssertEqual(system.registrations, 0)
        XCTAssertEqual(driver.journal?.phase, .unregistered)
        let restarted = try make(system, url: journalURL, absent: provesStopped)
        guard case .unknown = try await restarted.status() else { return XCTFail("Held child must block absence") }
        child.release()
        try await restarted.update(receipt: receipt)
        XCTAssertEqual(system.removals, 1)
        XCTAssertEqual(system.registrations, 1)
    }

    final class UpdateTransport: HelperIPCTransport {
        enum Drain { case acknowledged, unsupported, offline }
        let peer = HelperPeer(identifier: "helper", team: "TEAM", protocolVersion: 1)
        var messages: [HelperMessage] = []
        let drain: Drain
        init(drain: Drain) { self.drain = drain }
        func connect() async throws -> HelperPeer {
            if drain == .offline { throw ServiceFailure.disconnected }
            return peer
        }
        func send(_ request: HelperMessage) async throws -> HelperMessage {
            messages.append(request)
            if request.command == .prepareUpdate, drain == .unsupported { throw ServiceFailure.incompatibleVersion }
            return request
        }
        func invalidate() { () }
    }

    func testOwnedUpdateOffersDrainAndKeepsOldPeerRecovery() async throws {
        for drain in [UpdateTransport.Drain.acknowledged, .unsupported, .offline] {
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: url) }
            let system = System(); system.registrationStatus = .enabled
            let driver = try make(system, url: url)
            let transport = UpdateTransport(drain: drain)
            let service = HelperLifecycleAdapter(driver: driver, transport: transport, expectedPeer: transport.peer)
            let receipt = OperationReceipt(createdAt: Date())
            system.beforeUnregister = {
                if drain == .offline {
                    XCTAssertTrue(transport.messages.isEmpty)
                } else {
                    XCTAssertEqual(transport.messages.first?.command, .prepareUpdate)
                    XCTAssertEqual(transport.messages.first?.receiptID, receipt.id)
                }
            }
            let result = await service.update(receipt: receipt)
            guard case .success(.awaitingApproval) = result else { return XCTFail("Replacement must support old helpers") }
            XCTAssertEqual(system.removals, 1)
            XCTAssertEqual(system.registrations, 1)
        }
    }
    func testFailedRegisterCanRetryAfterRestart() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let system = System(); system.failRegistration = true
        let receipt = OperationReceipt(createdAt: Date())
        let first = try make(system, url: url)
        await assertAsyncFailure(try await first.register(receipt: receipt))
        XCTAssertEqual(first.journal?.phase, .registerFailed)
        system.failRegistration = false
        let restarted = try make(system, url: url)
        guard case .absent = try await restarted.status() else { return XCTFail() }
        try await restarted.register(receipt: receipt)
        XCTAssertEqual(system.registrations, 2)
    }

    func testFailedUnregisterCanRetryAfterRestart() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let system = System(); system.registrationStatus = .enabled; system.failRemoval = true
        let receipt = OperationReceipt(createdAt: Date())
        let first = try make(system, url: url)
        await assertAsyncFailure(try await first.unregister(receipt: receipt))
        system.failRemoval = false
        let restarted = try make(system, url: url)
        try await restarted.unregister(receipt: receipt)
        XCTAssertEqual(system.removals, 2)
        XCTAssertEqual(restarted.journal?.phase, .complete)
    }

    func testFailedUpdateRegistrationRetriesWithoutRepeatingUnregister() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let system = System(); system.registrationStatus = .enabled; system.failRegistration = true
        let receipt = OperationReceipt(createdAt: Date())
        let first = try make(system, url: url)
        await assertAsyncFailure(try await first.update(receipt: receipt))
        system.failRegistration = false
        let restarted = try make(system, url: url)
        XCTAssertEqual(restarted.updateReceipt(), receipt)
        try await restarted.update(receipt: receipt)
        XCTAssertEqual(system.removals, 1)
        XCTAssertEqual(system.registrations, 2)
    }

    func testDelayedNativeCallbackBlocksReplacementEvenAfterOSAbsence() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let system = System(); system.registrationStatus = .enabled; system.timeoutWithPendingCallback = true
        let receipt = OperationReceipt(createdAt: Date())
        let driver = try make(system, url: url)
        await assertAsyncFailure(try await driver.update(receipt: receipt))
        guard case .unknown = try await driver.status() else { return XCTFail() }
        await assertAsyncFailure(try await driver.update(receipt: receipt))
        XCTAssertEqual(system.registrations, 0)
        system.unregisterInFlight = false; system.timeoutWithPendingCallback = false
        try await driver.update(receipt: receipt)
        XCTAssertEqual(system.registrations, 1)
    }

    func testAbsenceAlwaysRequiresProcessCessationWithoutJournal() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let system = System()
        let driver = try make(system, url: url, absent: { false })
        guard case .unknown = try await driver.status() else { return XCTFail() }
        let adapter = HelperLifecycleAdapter(driver: driver, transport: DisconnectedTransport(),
            expectedPeer: HelperPeer(identifier: "helper", team: "TEAM", protocolVersion: 1))
        let result = await adapter.remove(receipt: OperationReceipt(createdAt: Date()))
        XCTAssertNotEqual(result, .verifiedAbsent)
    }

    func testCompletedRemovalReceiptCannotHideRemainingProcess() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let system = System(); system.registrationStatus = .enabled
        var absent = true
        let driver = try make(system, url: url, absent: { absent })
        let receipt = OperationReceipt(createdAt: Date())
        try await driver.unregister(receipt: receipt)
        absent = false
        guard case .unknown = try await driver.status() else { return XCTFail() }
        await assertAsyncFailure(try await driver.unregister(receipt: receipt))
    }

    final class DisconnectedTransport: HelperIPCTransport {
        func connect() async throws -> HelperPeer { throw ServiceFailure.disconnected }
        func send(_ _: HelperMessage) async throws -> HelperMessage { throw ServiceFailure.disconnected }
        func invalidate() { () }
    }
    func testDisconnectedOwnedRegistrationRemainsRemovableWithoutIPC() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let system = System(); system.registrationStatus = .enabled
        let driver = try make(system, url: url)
        let adapter = HelperLifecycleAdapter(driver: driver, transport: DisconnectedTransport(),
            expectedPeer: HelperPeer(identifier: "helper", team: "TEAM", protocolVersion: 1))
        let setup = SettingsHelperSetup(service: adapter)
        await setup.refreshStatus()
        XCTAssertFalse(setup.helperOn)
        XCTAssertTrue(setup.canRemoveHelper)
        let result = await adapter.remove(receipt: OperationReceipt(createdAt: Date()))
        XCTAssertEqual(result, .verifiedAbsent)
        XCTAssertEqual(system.removals, 1)
        XCTAssertFalse(adapter.registrationPresent)
    }

    func testProductionCompositionIsAfterFixtureReturnAndBeforeNormalStores() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let source = try String(contentsOf: root.appendingPathComponent("App/WattApp.swift"), encoding: .utf8)
        let normal = try XCTUnwrap(source.range(of: "let productionUpdate: ProductionUpdateComposition?"))
        let composition = try XCTUnwrap(source.range(of: "let productionHelper: ProductionHelperComposition?"))
        XCTAssertGreaterThan(composition.lowerBound, normal.upperBound)
        let stores = try XCTUnwrap(source.range(of: "let appPowerStore = PowerReadingStore"))
        XCTAssertLessThan(composition.upperBound, stores.lowerBound)
        XCTAssertEqual(source.components(separatedBy: "ProductionHelperComposition.configured()").count, 2,
                       "One factory result must serve lifecycle and telemetry")
        let normalComposition = String(source[normal.upperBound..<stores.lowerBound])
        XCTAssertTrue(normalComposition.contains("if Self.isHarnessLaunch || protectedFolder"))
        XCTAssertTrue(normalComposition.contains("appRouter.settingsHelperSetup.unavailableReason = .configurationFailure(error,"))
        XCTAssertTrue(normalComposition.contains("appRouter.settingsHelperSetup.service = helper.service"))
        XCTAssertTrue(normalComposition.contains("await helper.service.remove(receipt: receipt)"))
        let installer = String(source[stores.upperBound...])
        XCTAssertTrue(installer.contains("productionHelper?.usesAdministratorInstaller == true"),
                      "Initially enrolled protected copies also need the installer after removal")
        XCTAssertTrue(installer.contains("InstalledHelperAdoption.configureRetirement(of: helper, router: appRouter, powerStore: appPowerStore)"))
    }

    func testReadOnlyProcessInventoryCannotClaimCurrentExecutableAbsent() throws {
        var bytes = [CChar](repeating: 0, count: Int(4 * MAXPATHLEN))
        let length = bytes.withUnsafeMutableBytes { proc_pidpath(getpid(), $0.baseAddress, UInt32($0.count)) }
        XCTAssertGreaterThan(length, 0)
        XCTAssertFalse(HelperProcessInventory.absent(helperPath: try XCTUnwrap(HelperProcessInventory.terminatedUTF8(bytes))))
    }

    func testUnreadableUnrelatedExecutableNameDoesNotBlockInventory() {
        let helperPath = FixtureLocations.path("Applications", "Watt.app", "Contents", "MacOS", "WattHelper")
        XCTAssertTrue(HelperProcessInventory.unrelatedName("node", helperPath: helperPath))
        XCTAssertTrue(HelperProcessInventory.unrelatedName("codex", helperPath: helperPath))
        for name in [nil, "", "WattHelper", "powermetrics", "unknown/path"] as [String?] {
            XCTAssertFalse(HelperProcessInventory.unrelatedName(name, helperPath: helperPath))
        }
    }

    func testStatusAndRegisterFollowTheJournalWhenTheServiceIsAlreadyEnabled() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("watt-helper-journal-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let url = root.appendingPathComponent("helper-lifecycle.json")
        let receipt = OperationReceipt(createdAt: Date(timeIntervalSince1970: 40))
        let planted = HelperLifecycleJournal(receipt: receipt, action: .register, targetBuild: "2", phase: .registering)
        try JSONEncoder().encode(planted).write(to: url)
        let system = System()
        system.registrationStatus = .notRegistered
        let life = try make(system, url: url)
        guard case .absent = try await life.status() else { return XCTFail("A missing registration is absence") }
        let failed = try JSONDecoder().decode(HelperLifecycleJournal.self, from: Data(contentsOf: url))
        XCTAssertEqual(failed.phase, .registerFailed)

        let enabled = System()
        enabled.registrationStatus = .enabled
        let fresh = root.appendingPathComponent("enabled.json")
        let registered = try make(enabled, url: fresh)
        let created = OperationReceipt(createdAt: Date(timeIntervalSince1970: 41))
        try await registered.register(receipt: created)
        XCTAssertEqual(enabled.registrations, 0, "An already enabled helper is not registered again")
        let applied = try await registered.updateApplied(receipt: created)
        XCTAssertFalse(applied, "A register receipt is not proof that an update was applied")
        let replay = OperationReceipt(id: created.id, createdAt: created.createdAt.addingTimeInterval(1))
        do {
            try await registered.register(receipt: replay)
            XCTFail("A reused receipt id with a different time is not the same operation")
        } catch {
            XCTAssertEqual(error as? ServiceFailure, .invalidData)
        }
        guard case .enabled = try ProductionHelperLifecycle.map(.enabled) else { return XCTFail() }
        let minted = registered.removalReceipt()
        XCTAssertNotEqual(minted.id, created.id)
        XCTAssertTrue(minted.createdAt.timeIntervalSince1970.isFinite)
    }

    func testProcessStringsRejectMalformedOrUnterminatedUTF8() {
        XCTAssertEqual(HelperProcessInventory.terminatedUTF8([110, 111, 100, 101, 0]), "node")
        XCTAssertNil(HelperProcessInventory.terminatedUTF8([110, 111]))
        XCTAssertNil(HelperProcessInventory.terminatedUTF8([-1, 0]))
        XCTAssertNil(HelperProcessInventory.terminatedUTF8([0]))
    }

}
