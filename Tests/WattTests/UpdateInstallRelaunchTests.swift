import AppKit
import XCTest
@testable import Watt
#if canImport(WattMaintenanceShared)
import WattMaintenanceShared
#endif

/// Install relaunch, restored interface, and menu bar ownership. Fakes stand in
/// for the predecessor process, the relauncher, and NSStatusItem. No sleeps.
@MainActor
final class UpdateInstallRelaunchTests: XCTestCase {
    func testSuccessfulInstallArmsADetachedOpenAndThenQuits() async throws {
        let (router, receipt) = try await stageReady()
        let bundle = URL(fileURLWithPath: "/Applications/Watt.app")
        var armed: DetachedRelaunchCommand?
        var quit = false
        router.armUpdateRelaunch = {
            armed = UpdateInstallRelaunch.command(bundle: bundle, predecessorPID: 4242)
            return armed != nil
        }
        router.onMaintenanceHandoff = { quit = true }
        let presentation = try XCTUnwrap(router.beginReadyPresentation())
        XCTAssertTrue(router.chooseReadyUpdate(.installAndRelaunch, version: "1.1.0",
                                               generation: router.updates.generation, receipt: receipt, presentation: presentation))
        await waitUntil { quit }
        let command = try XCTUnwrap(armed)
        XCTAssertTrue(quit)
        XCTAssertTrue(command.detached)
        XCTAssertEqual(command.executable, UpdateInstallRelaunch.shell)
        XCTAssertEqual(command.bundleURL, bundle)
        XCTAssertEqual(command.waitsFor, 4242)
        XCTAssertEqual(command.arguments.last, bundle.path)
        let script = try XCTUnwrap(command.arguments.dropFirst().first)
        XCTAssertFalse(script.contains(bundle.path), "the bundle path stays a separate argument")
        XCTAssertTrue(script.contains("while kill -0 \"$1\""))
        XCTAssertTrue(script.contains("exec /usr/bin/open -n \"$2\""))
        XCTAssertTrue(script.contains(UpdateInstallRelaunch.argument))
        XCTAssertTrue(script.contains(UpdateInstallRelaunch.predecessorArgument))
        XCTAssertFalse(script.contains("Contents/MacOS"))
        XCTAssertEqual(router.updates.state, .completed(receipt))
    }

    func testFailedInstallLeavesTheAppAliveAndDoesNotRelaunch() async throws {
        let script = ReadyScript()
        script.next = [.failure(.invalidData)]
        let (router, receipt) = try await stageReady(script)
        var armed = 0
        var quit = false
        router.armUpdateRelaunch = { armed += 1; return true }
        router.onMaintenanceHandoff = { quit = true }
        let presentation = try XCTUnwrap(router.beginReadyPresentation())
        XCTAssertTrue(router.chooseReadyUpdate(.installAndRelaunch, version: "1.1.0",
                                               generation: router.updates.generation, receipt: receipt, presentation: presentation))
        await waitUntil { router.readyInstallFailure != nil }
        XCTAssertEqual(armed, 0)
        XCTAssertFalse(quit)
        XCTAssertEqual(router.updates.state, .staged(receipt))
        XCTAssertNotNil(router.beginReadyPresentation())
    }

    func testRelaunchThatCannotBeArmedDoesNotQuit() async throws {
        let (router, receipt) = try await stageReady()
        var quit = false
        router.armUpdateRelaunch = { false }
        router.onMaintenanceHandoff = { quit = true }
        let presentation = try XCTUnwrap(router.beginReadyPresentation())
        XCTAssertTrue(router.chooseReadyUpdate(.installAndRelaunch, version: "1.1.0",
                                               generation: router.updates.generation, receipt: receipt, presentation: presentation))
        await waitUntil { router.readyInstallFailure != nil }
        XCTAssertFalse(quit)
        XCTAssertEqual(router.readyInstallFailure?.message, AppRouter.readyInstallFailureMessage(.interruptedUpdate))
        XCTAssertNil(router.readyIntent)
    }

    func testProtectedHandoffSavesInterfaceWithoutArmingTheInAppRelaunch() async throws {
        let script = ReadyScript()
        script.next = [.success(.handoffAccepted(OperationReceipt(createdAt: Date())))]
        let (router, receipt) = try await stageReady(script)
        var armed = 0
        var captured = 0
        var quit = false
        router.armUpdateRelaunch = { armed += 1; return true }
        router.captureUpdateInterface = { captured += 1 }
        router.onMaintenanceHandoff = { quit = true }
        let presentation = try XCTUnwrap(router.beginReadyPresentation())
        XCTAssertTrue(router.chooseReadyUpdate(.installAndRelaunch, version: "1.1.0",
                                               generation: router.updates.generation, receipt: receipt, presentation: presentation))
        await waitUntil { quit }
        XCTAssertEqual(armed, 0, "the helper's maintenance tool opens the new bundle")
        XCTAssertEqual(captured, 1)
        XCTAssertTrue(quit)
    }

    func testInterfaceRestoresOnlyAfterAnUpdateRelaunchAndLeavesPreferencesAlone() throws {
        let storage = InMemoryStorage()
        let preferences = Data("preferences-stay".utf8)
        try storage.write(preferences, key: "preferences.v1")
        let snapshot = UpdateInterfaceSnapshot(panelOpen: true, settingsOpen: false)
        try UpdateInterfaceStore.write(snapshot, to: storage)
        XCTAssertEqual(try storage.read(key: "preferences.v1"), preferences)

        XCTAssertNil(UpdateInterfaceStore.take(relaunch: false, from: storage))
        XCTAssertNil(UpdateInterfaceStore.take(relaunch: true, from: storage), "a normal launch clears the snapshot")

        try UpdateInterfaceStore.write(UpdateInterfaceSnapshot(panelOpen: true, settingsOpen: true), to: storage)
        XCTAssertEqual(try storage.read(key: "preferences.v1"), preferences)
        let restored = UpdateInterfaceStore.take(relaunch: true, from: storage)
        XCTAssertEqual(restored, UpdateInterfaceSnapshot(panelOpen: true, settingsOpen: true))
        XCTAssertNil(UpdateInterfaceStore.take(relaunch: true, from: storage))
        XCTAssertEqual(try storage.read(key: "preferences.v1"), preferences)

        let router = AppRouter()
        var routes: [AppDestination] = []
        router.present = { routes.append($0) }
        router.applyPendingUpdateInterface()
        XCTAssertTrue(routes.isEmpty, "a normal launch has nothing pending")
        router.pendingUpdateInterface = restored
        router.applyPendingUpdateInterface()
        XCTAssertEqual(routes, [.settings, .statusPanel])
        router.applyPendingUpdateInterface()
        XCTAssertEqual(routes, [.settings, .statusPanel], "the snapshot is consumed once")

        router.pendingUpdateInterface = UpdateInterfaceSnapshot(panelOpen: true, settingsOpen: false)
        router.applyPendingUpdateInterface()
        XCTAssertEqual(routes, [.settings, .statusPanel, .statusPanel])
    }

    func testRelaunchRefusesTranslocatedAndPrivacyPaths() {
        let home = "/Users/watt"
        let applications = URL(fileURLWithPath: "/Applications/Watt.app")
        XCTAssertNotNil(UpdateInstallRelaunch.command(bundle: applications, predecessorPID: 50, home: home))
        let managed = URL(fileURLWithPath: "/Library/Application Support/Watt/generations/copy/Watt.app")
        XCTAssertEqual(UpdateInstallRelaunch.command(bundle: managed, predecessorPID: 50, home: home)?.bundleURL, managed)
        XCTAssertNil(UpdateInstallRelaunch.command(
            bundle: URL(fileURLWithPath: home + "/Downloads/Watt.app"), predecessorPID: 50, home: home))
        XCTAssertNil(UpdateInstallRelaunch.command(
            bundle: URL(fileURLWithPath: "/private/var/folders/ab/AppTranslocation/Watt.app"),
            predecessorPID: 50, home: home))
        XCTAssertNil(UpdateInstallRelaunch.command(bundle: applications, predecessorPID: 1, home: home))
        XCTAssertNil(UpdateInstallRelaunch.command(
            bundle: URL(fileURLWithPath: "/Applications/Watt.app/Contents/MacOS/Watt"), predecessorPID: 50, home: home))
    }

    func testUpdateSuccessorStaysWhileThePredecessorExits() {
        let registry = SuccessorInstances()
        registry.currentVersion = 1_004_002
        registry.versions = [40: 1_004_002]
        registry.instances = [AppInstance(processIdentifier: 40, bundleIdentifier: "io.github.ben-ranford.watt")]
        registry.polite = [40]
        let outcome = SingleInstanceClaim.becomeOnlyInstance(
            bundleIdentifier: "io.github.ben-ranford.watt",
            currentProcessIdentifier: 90,
            registry: registry,
            updateSuccessor: true)
        XCTAssertEqual(registry.requested, [40])
        XCTAssertEqual(outcome.stopped, [40])
        XCTAssertNil(outcome.activated)
        XCTAssertFalse(outcome.terminatedSelf, "the relaunched copy must stay")

        let newer = SuccessorInstances()
        newer.currentVersion = 1_004_002
        newer.versions = [41: 1_004_003]
        newer.instances = [AppInstance(processIdentifier: 41, bundleIdentifier: "io.github.ben-ranford.watt")]
        let yielded = SingleInstanceClaim.becomeOnlyInstance(
            bundleIdentifier: "io.github.ben-ranford.watt",
            currentProcessIdentifier: 90,
            registry: newer,
            updateSuccessor: true)
        XCTAssertTrue(newer.requested.isEmpty)
        XCTAssertEqual(yielded.activated, 41)
        XCTAssertTrue(yielded.terminatedSelf, "a strictly newer copy is still left running")
    }

    func testStatusItemIsCreatedOnlyAfterThePredecessorExits() async {
        let processes = PredecessorTable(running: [4242])
        let owner = StatusItemOwner<RecordingMenuBarItem>()
        let probe = LaunchProbe()
        await StatusItemLaunchSequence.run(
            launchFinished: true,
            predecessorPID: 4242,
            maxPauses: 5,
            isRunning: { processes.isRunning($0) },
            pause: {
                XCTAssertFalse(owner.retainsItem)
                probe.pauses += 1
                if probe.pauses == 2 { processes.running.remove(4242) }
            },
            install: {
                probe.installedWhileRunning = processes.running.contains(4242)
                let item = RecordingMenuBarItem(identity: 7)
                item.isVisible = false
                item.autosaveName = "hidden"
                owner.claim(item)
                probe.installs += 1
            })
        XCTAssertFalse(probe.installedWhileRunning)
        XCTAssertEqual(probe.pauses, 2)
        XCTAssertEqual(probe.installs, 1)
        XCTAssertTrue(owner.retainsItem)
        XCTAssertEqual(owner.item?.isVisible, true)
        XCTAssertNil(owner.item?.autosaveName)
        XCTAssertEqual(owner.item?.identity, 7)
    }

    func testStatusItemIsInstalledWhenThePredecessorWaitRunsOut() async {
        let processes = PredecessorTable(running: [4242])
        let owner = StatusItemOwner<RecordingMenuBarItem>()
        let clock = PauseClock()
        await StatusItemLaunchSequence.run(
            launchFinished: true,
            predecessorPID: 4242,
            maxPauses: 3,
            isRunning: { pid in
                XCTAssertEqual(pid, 4242)
                return processes.isRunning(pid)
            },
            pause: {
                XCTAssertFalse(owner.retainsItem)
                clock.ticks += 1
            },
            install: {
                clock.installedWhileRunning = processes.running.contains(4242)
                let item = RecordingMenuBarItem(identity: 9)
                item.isVisible = false
                item.autosaveName = "still-hidden"
                owner.claim(item)
                clock.installs += 1
            })
        XCTAssertEqual(clock.ticks, 3)
        XCTAssertEqual(clock.installs, 1)
        XCTAssertTrue(clock.installedWhileRunning)
        XCTAssertTrue(processes.running.contains(4242))
        XCTAssertTrue(owner.retainsItem)
        XCTAssertEqual(owner.item?.isVisible, true)
        XCTAssertNil(owner.item?.autosaveName)
        XCTAssertEqual(owner.item?.identity, 9)
    }

    func testOrdinaryLaunchCreatesTheStatusItemWithoutWaiting() async {
        let probe = LaunchProbe()
        await StatusItemLaunchSequence.run(
            launchFinished: true,
            predecessorPID: nil,
            maxPauses: 3,
            isRunning: { _ in
                probe.probed = true
                return true
            },
            pause: { probe.pauses += 1 },
            install: { probe.installs += 1 })
        XCTAssertEqual(probe.installs, 1)
        XCTAssertEqual(probe.pauses, 0)
        XCTAssertFalse(probe.probed)
        XCTAssertEqual(
            StatusItemLaunchGate.action(launchFinished: true, predecessorPID: 42, predecessorIsRunning: true),
            .wait)
        XCTAssertEqual(
            StatusItemLaunchGate.action(launchFinished: false, predecessorPID: nil, predecessorIsRunning: false),
            .wait)
    }

    func testDelegateWaitsForThePredecessorBeforeInstalling() async {
        let delegate = WattApplicationDelegate()
        let processes = PredecessorTable(running: [5150])
        let owner = StatusItemOwner<RecordingMenuBarItem>()
        await delegate.installStatusItemAfterLaunch(
            predecessorPID: 5150,
            maxPauses: 4,
            isRunning: { processes.isRunning($0) },
            pause: { processes.running.remove(5150) },
            install: {
                let item = RecordingMenuBarItem(identity: 3)
                item.isVisible = false
                item.autosaveName = "restored-hidden"
                owner.claim(item)
            })
        XCTAssertTrue(owner.retainsItem)
        XCTAssertEqual(owner.item?.isVisible, true)
        XCTAssertNil(owner.item?.autosaveName)
        XCTAssertFalse(processes.running.contains(5150))
    }

    func testRelaunchArgumentsAreARealLaunchAndNameThePredecessor() {
        let configuration = ManagedCopyPolicy.launchConfiguration(predecessorPID: 5150)
        XCTAssertEqual(configuration.arguments, ["--watt-predecessor-pid", "5150"])
        XCTAssertTrue(configuration.createsNewApplicationInstance)
        let arguments = ["Watt", UpdateInstallRelaunch.argument] + configuration.arguments
        XCTAssertEqual(RelaunchPredecessor.pid(in: arguments, currentPID: 6000), 5150)
        XCTAssertNil(RelaunchPredecessor.pid(in: arguments, currentPID: 5150))
        XCTAssertFalse(LaunchMode.isHarness(arguments))
        XCTAssertFalse(LaunchMode.isHarness(["Watt", "--watt-update-handshake"]))
        XCTAssertTrue(LaunchMode.isHarness(["Watt", "--watt-fixture", "J1.1/base"]))
    }

    func testLaunchWiringArmsTheRelaunchBeforeQuittingAndWaitsToShowTheItem() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("App/WattApp.swift"), encoding: .utf8)
        let arm = try XCTUnwrap(app.range(of: "appRouter.armUpdateRelaunch"))
        let quit = try XCTUnwrap(app.range(of: "WattApplicationDelegate.quitAfterUpdateHandoff()"))
        XCTAssertLessThan(arm.lowerBound, quit.lowerBound)
        XCTAssertNotNil(app.range(of: "UpdateInstallRelaunch.spawn(command)"))
        XCTAssertNotNil(app.range(of: "releaseLaunchedProcess()"))
        XCTAssertNotNil(app.range(of: "UpdateInterfaceStore.take(relaunch:"))
        let finish = try XCTUnwrap(app.range(of: "func applicationDidFinishLaunching"))
        let next = app.range(of: "\n    func ", range: finish.upperBound..<app.endIndex)
        let body = app[finish.lowerBound..<(next?.lowerBound ?? app.endIndex)]
        XCTAssertNotNil(body.range(of: "installStatusItemAfterLaunch"))
        XCTAssertNotNil(body.range(of: "RelaunchPredecessor.pid"))
        XCTAssertNil(body.range(of: "asyncAfter"))
        let session = try String(contentsOf: root.appendingPathComponent("MaintenanceShared/ProtectedUpdateSession.swift"), encoding: .utf8)
        XCTAssertNotNil(session.range(of: "POSIX_SPAWN_SETSID"))
        XCTAssertNotNil(session.range(of: "try armRelaunch(environment.application(installed))"))
        let router = try String(contentsOf: root.appendingPathComponent("App/AppRouter.swift"), encoding: .utf8)
        let guardArm = try XCTUnwrap(router.range(of: "guard armUpdateRelaunch() else"))
        let handoff = try XCTUnwrap(router.range(of: "onMaintenanceHandoff()", range: guardArm.upperBound..<router.endIndex))
        XCTAssertLessThan(guardArm.lowerBound, handoff.lowerBound)
    }

    func testDetachedSpawnStartsAndReturns() throws {
        XCTAssertNoThrow(try UpdateInstallRelaunch.spawnDetached(executable: "/bin/sh", arguments: ["-c", "exit 0"]))
    }

    private func stageReady(_ script: ReadyScript = ReadyScript()) async throws -> (AppRouter, OperationReceipt) {
        let store = UpdateStore(storage: InMemoryStorage())
        store.accept(.checking, generation: store.generation)
        store.accept(.available(version: "1.1.0"), generation: store.generation)
        let router = AppRouter(updateService: FakeUpdateService(), updates: store)
        router.configureUpdateInstallation { await script.run($0) }
        XCTAssertTrue(router.startUpdateDownload(version: "1.1.0", generation: store.generation))
        for _ in 0..<40 { await Task.yield() }
        return (router, try XCTUnwrap(router.readyReceipt))
    }

    private func waitUntil(_ condition: () -> Bool) async {
        for _ in 0..<80 {
            if condition() { return }
            await Task.yield()
        }
    }
}

@MainActor
private final class ReadyScript {
    var next: [ServiceOutcome<UpdateState>] = [.success(.completed(OperationReceipt(createdAt: Date())))]
    func run(_ receipt: OperationReceipt) async -> ServiceOutcome<UpdateState> {
        guard !next.isEmpty else { return .failure(.invalidData) }
        switch next.removeFirst() {
        case .success(.completed): return .success(.completed(receipt))
        case .success(.handoffAccepted): return .success(.handoffAccepted(receipt))
        case let other: return other
        }
    }
}

@MainActor
private final class SuccessorInstances: AppInstanceRegistry {
    var instances: [AppInstance] = []
    var versions: [Int32: UInt64] = [:]
    var currentVersion: UInt64?
    var polite: Set<Int32> = []
    var requested: [Int32] = []
    func runningInstances(bundleIdentifier: String) -> [AppInstance] { instances }
    func currentBundleVersion() -> UInt64? { currentVersion }
    func bundleVersion(of instance: AppInstance) -> UInt64? { versions[instance.processIdentifier] }
    func requestTermination(_ instance: AppInstance) -> Bool {
        requested.append(instance.processIdentifier)
        guard polite.contains(instance.processIdentifier) else { return false }
        instances.removeAll { $0.processIdentifier == instance.processIdentifier }
        return true
    }
    func forceTermination(_ instance: AppInstance) -> Bool { false }
    func activate(_ instance: AppInstance) {}
    func terminateCurrentProcess() {}
}

/// Stands in for the predecessor poll. Each tick is one pause, with no sleep.
@MainActor
private final class PauseClock {
    var ticks = 0
    var installs = 0
    var installedWhileRunning = false
}

@MainActor
private final class LaunchProbe {
    var installs = 0
    var pauses = 0
    var probed = false
    var installedWhileRunning = false
}

@MainActor
private final class PredecessorTable {
    var running: Set<Int32>
    init(running: Set<Int32>) { self.running = running }
    func isRunning(_ pid: Int32) -> Bool { running.contains(pid) }
}

@MainActor
private final class RecordingMenuBarItem: StatusItemPresenting {
    var isVisible = false
    var autosaveName: String?
    let identity: Int
    init(identity: Int) { self.identity = identity }
    func clearAutosaveName() { autosaveName = nil }
}
