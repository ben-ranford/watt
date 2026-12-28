import AppKit
import CryptoKit
import XCTest
@testable import Watt
#if SWIFT_PACKAGE
import WattHelperShared
import WattMaintenanceShared
#endif

@MainActor
final class UpdateHandoffTests: XCTestCase {
    func testHandoffQuitsOnlyAfterTheProtectedCopyHasLaunched() async throws {
        let managed = FileManager.default.temporaryDirectory.appendingPathComponent("handoff-\(UUID().uuidString).app")
        try FileManager.default.createDirectory(at: managed, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: managed) }
        var launched = false
        let opened = await ManagedCopyPolicy.openManagedCopy(managed) { url in
            XCTAssertEqual(url, managed)
            try await Task.sleep(nanoseconds: 50_000_000)
            launched = true
        }
        XCTAssertTrue(opened)
        XCTAssertTrue(launched, "the caller may quit only once the protected copy is running")
    }

    func testFailedHandoffKeepsThisCopyRunning() async throws {
        let managed = FileManager.default.temporaryDirectory.appendingPathComponent("handoff-\(UUID().uuidString).app")
        try FileManager.default.createDirectory(at: managed, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: managed) }
        let opened = await ManagedCopyPolicy.openManagedCopy(managed) { _ in throw CocoaError(.fileReadNoPermission) }
        XCTAssertFalse(opened, "a launch that failed must not quit the only running copy")
        var called = false
        let missing = await ManagedCopyPolicy.openManagedCopy(managed.appendingPathComponent("gone.app")) { _ in called = true }
        XCTAssertFalse(missing)
        XCTAssertFalse(called)
    }

    func testEncodedBuildIsTheMarketingVersionInTheOfferHeadline() {
        XCTAssertEqual(manifest(1_001_000).offerVersion, "1.1.0")
        XCTAssertEqual(manifest(1_000_001).offerVersion, "1.0.1")
        XCTAssertEqual(manifest(1_002_003).offerVersion, "1.2.3")
        XCTAssertEqual(manifest(2).offerVersion, "2")
        XCTAssertEqual(UpdateAvailableContent.headline(version: "1.1.0"), "Watt? 1.1.0 is out")
        XCTAssertNotEqual(UpdateAvailableContent.headline(version: manifest(1_001_000).offerVersion), "Watt? 1001000 is out")
    }

    func testCheckOffersTheMarketingVersionAndNotesFollowThatString() async throws {
        let key = Curve25519.Signing.PrivateKey()
        let bytes = Data("watt-1.1.0".utf8)
        let signed = try sign(key, manifest(1_001_000, sha256: Data(SHA256.hash(data: bytes)), notes: "### Fixes\n\n* relaunch"))
        let source = OfferSource()
        source.release = signed
        let trust = UpdateTrust(identity: "test.watt", currentBuild: 1_000_001,
                                hostSystemVersion: OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0),
                                publicKey: key.publicKey)
        let adapter = UpdateAdapter(source: source, driver: IdleUpdateInstallationDriver(), storage: InMemoryStorage(), trust: trust)
        guard case .success("1.1.0") = await adapter.check() else {
            return XCTFail("expected marketing version, state \(adapter.state)")
        }
        XCTAssertEqual(adapter.state, .available(version: "1.1.0"))
        XCTAssertEqual(adapter.releaseNotes(for: "1.1.0"), "### Fixes\n\n* relaunch")
        XCTAssertNil(adapter.releaseNotes(for: "1001000"))
    }

    func testCompletedRelaunchQuitsAndTimeoutKeepsTheReadyInstallRetryable() async throws {
        let script = InstallScript()
        script.next = [.failure(.timedOut), .success(.completed(OperationReceipt(createdAt: Date())))]
        let (router, receipt) = try await stageReady(script)
        var quit = false
        router.onMaintenanceHandoff = { quit = true }
        let presentation = try XCTUnwrap(router.beginReadyPresentation())
        XCTAssertTrue(router.chooseReadyUpdate(.installAndRelaunch, version: "1.1.0",
                                               generation: router.updates.generation, receipt: receipt, presentation: presentation))
        await waitUntil { router.readyInstallFailure != nil }
        XCTAssertFalse(quit)
        XCTAssertNil(router.readyIntent)
        XCTAssertEqual(router.updates.state, .staged(receipt))
        XCTAssertEqual(router.readyInstallFailure?.message, AppRouter.readyInstallFailureMessage(.timedOut))
        XCTAssertEqual(router.readyReceipt, receipt)

        let retry = try XCTUnwrap(router.beginReadyPresentation())
        XCTAssertTrue(router.chooseReadyUpdate(.installAndRelaunch, version: "1.1.0",
                                               generation: router.updates.generation, receipt: receipt, presentation: retry))
        await waitUntil { quit }
        XCTAssertTrue(quit)
        XCTAssertEqual(script.calls, 2)
        XCTAssertEqual(router.updates.state, .completed(receipt))
    }

    func testOtherInstallFailureReenablesTheButtons() async throws {
        let script = InstallScript()
        script.next = [.failure(.invalidData)]
        let (router, receipt) = try await stageReady(script)
        let presentation = try XCTUnwrap(router.beginReadyPresentation())
        XCTAssertTrue(router.chooseReadyUpdate(.installAndRelaunch, version: "1.1.0",
                                               generation: router.updates.generation, receipt: receipt, presentation: presentation))
        await waitUntil { router.readyInstallFailure != nil }
        XCTAssertNil(router.readyIntent)
        XCTAssertEqual(router.updates.state, .staged(receipt))
        XCTAssertEqual(router.readyInstallFailure?.message, AppRouter.readyInstallFailureMessage(.invalidData))
        XCTAssertNotNil(router.beginReadyPresentation())
    }

    func testHandoffAcceptedQuitsEvenWhenConfirmQuitWouldCancel() async throws {
        XCTAssertEqual(UpdateHandoffQuit.reply(handoffRequiresQuit: true, confirmationAllowsQuit: false), .terminateNow)
        XCTAssertEqual(UpdateHandoffQuit.reply(handoffRequiresQuit: false, confirmationAllowsQuit: false), .terminateCancel)
        let delegate = WattApplicationDelegate()
        WattApplicationDelegate.handoffRequiresQuit = true
        defer { WattApplicationDelegate.handoffRequiresQuit = false }
        XCTAssertEqual(delegate.applicationShouldTerminate(NSApplication.shared), .terminateNow)

        let script = InstallScript()
        script.next = [.success(.handoffAccepted(OperationReceipt(createdAt: Date())))]
        let (router, receipt) = try await stageReady(script)
        var quit = false
        router.onMaintenanceHandoff = { quit = true }
        let presentation = try XCTUnwrap(router.beginReadyPresentation())
        XCTAssertTrue(router.chooseReadyUpdate(.installAndRelaunch, version: "1.1.0",
                                               generation: router.updates.generation, receipt: receipt, presentation: presentation))
        await waitUntil { quit }
        XCTAssertTrue(quit)
        XCTAssertEqual(router.updates.state, .handoffAccepted(receipt))
    }

    func testSupersededInstallDoesNotLeaveTheButtonsDisabled() async throws {
        let script = InstallScript()
        let (router, receipt) = try await stageReady(script)
        router.configureUpdateInstallation { [weak router] _ in
            _ = await router?.updates.renewGeneration()
            return .failure(.timedOut)
        }
        let presentation = try XCTUnwrap(router.beginReadyPresentation())
        XCTAssertTrue(router.chooseReadyUpdate(.installAndRelaunch, version: "1.1.0",
                                               generation: router.updates.generation, receipt: receipt, presentation: presentation))
        await waitUntil { router.readyIntent == nil && router.readyInstallFailure != nil }
        XCTAssertNil(router.readyIntent)
        XCTAssertEqual(router.readyInstallFailure?.message, AppRouter.readyInstallFailureMessage(.cancelled))
        XCTAssertEqual(router.updates.state, .staged(receipt))
    }

    func testHandshakeTransportTimeoutIsDistinctFromAnOversizedFrame() {
        let timedOut = AuthenticatedUpdateProcessWitness.classifyHandshakeTransportError(MaintenanceProtocolError.invalidRequest)
        guard let failure = timedOut as? ServiceFailure else { return XCTFail("timeout must be a service failure") }
        XCTAssertEqual(failure, .timedOut)
        let oversized = AuthenticatedUpdateProcessWitness.classifyHandshakeTransportError(MaintenanceProtocolError.oversized)
        guard let protocolError = oversized as? MaintenanceProtocolError, case .oversized = protocolError else {
            return XCTFail("oversized frames stay protocol errors")
        }
    }

    func testStartupEvidenceDoesNotKeepTheProcessAHandshakeChild() throws {
        let request = try UpdateLaunchRequest(receipt: OperationReceipt(createdAt: Date()), identity: "test.watt",
                                              build: 1_001_000, minimumSystemVersion: "13.0", challenge: Data(repeating: 3, count: 32))
        UpdateLaunchAcknowledgementService.retainStartupEvidenceForTesting(request)
        defer { UpdateLaunchAcknowledgementService.retireHandshakeEvidence() }
        XCTAssertTrue(UpdateLaunchAcknowledgementService.isHandshakeChild)
        XCTAssertEqual(UpdateLaunchAcknowledgementService.acceptedRequest, request as UpdateLaunchRequest?)
        UpdateLaunchAcknowledgementService.retireHandshakeEvidence()
        XCTAssertFalse(UpdateLaunchAcknowledgementService.isHandshakeChild)
        XCTAssertNil(UpdateLaunchAcknowledgementService.acceptedRequest)
    }

    func testLowerBuildIsAskedToQuitThenForced() {
        let registry = FakeInstances()
        registry.currentVersion = 1_001_000
        registry.versions = [10: 1_000_001, 11: 1_000_000]
        registry.instances = [
            AppInstance(processIdentifier: 10, bundleIdentifier: "io.github.ben-ranford.watt"),
            AppInstance(processIdentifier: 11, bundleIdentifier: "io.github.ben-ranford.watt"),
            AppInstance(processIdentifier: 12, bundleIdentifier: "other.app"),
            AppInstance(processIdentifier: 99, bundleIdentifier: "io.github.ben-ranford.watt")
        ]
        registry.polite = [10]
        let outcome = SingleInstanceClaim.becomeOnlyInstance(bundleIdentifier: "io.github.ben-ranford.watt",
                                                             currentProcessIdentifier: 99, registry: registry)
        XCTAssertEqual(registry.queried, ["io.github.ben-ranford.watt"])
        XCTAssertEqual(registry.requested, [10, 11])
        XCTAssertEqual(registry.forced, [11])
        XCTAssertEqual(outcome.stopped, [10, 11])
        XCTAssertNil(outcome.activated)
        XCTAssertFalse(outcome.terminatedSelf)
        XCTAssertFalse(registry.requested.contains(99))
        XCTAssertFalse(registry.forced.contains(12))
        XCTAssertTrue(registry.activated.isEmpty)
    }

    func testSameOrHigherBuildIsActivatedAndThisProcessQuits() {
        let same = claim(current: 1_001_000, other: 1_001_000, otherPID: 20)
        XCTAssertTrue(same.registry.requested.isEmpty)
        XCTAssertTrue(same.registry.forced.isEmpty)
        XCTAssertEqual(same.outcome.activated, 20)
        XCTAssertTrue(same.outcome.terminatedSelf)
        XCTAssertTrue(same.outcome.stopped.isEmpty)

        let higher = claim(current: 1_001_000, other: 1_002_000, otherPID: 21)
        XCTAssertTrue(higher.registry.requested.isEmpty)
        XCTAssertTrue(higher.registry.forced.isEmpty)
        XCTAssertEqual(higher.outcome.activated, 21)
        XCTAssertTrue(higher.outcome.terminatedSelf)

        let mixed = FakeInstances()
        mixed.currentVersion = 1_001_000
        mixed.versions = [5: 1_000_001, 6: 1_002_000, 7: 1_001_000]
        mixed.instances = [5, 6, 7].map { AppInstance(processIdentifier: $0, bundleIdentifier: "io.github.ben-ranford.watt") }
        let both = SingleInstanceClaim.becomeOnlyInstance(bundleIdentifier: "io.github.ben-ranford.watt",
                                                          currentProcessIdentifier: 99, registry: mixed)
        XCTAssertEqual(mixed.requested, [5])
        XCTAssertEqual(mixed.forced, [5])
        XCTAssertEqual(both.activated, 6)
        XCTAssertTrue(both.terminatedSelf)
        XCTAssertFalse(mixed.requested.contains(6))
        XCTAssertFalse(mixed.requested.contains(7))
    }

    func testHelperCopyReplacesTheSameBuildRunningFromApplications() {
        let managed = URL(fileURLWithPath: FixtureLocations.managedApp)
        let registry = FakeInstances()
        registry.currentVersion = 1_003_001
        registry.versions = [40: 1_003_001]
        registry.locations = [40: URL(fileURLWithPath: FixtureLocations.installedApp)]
        registry.polite = [40]
        registry.instances = [AppInstance(processIdentifier: 40, bundleIdentifier: "io.github.ben-ranford.watt")]
        let outcome = SingleInstanceClaim.becomeOnlyInstance(bundleIdentifier: "io.github.ben-ranford.watt",
                                                             currentProcessIdentifier: 99, registry: registry,
                                                             managedBundle: managed)
        XCTAssertEqual(outcome.stopped, [40])
        XCTAssertNil(outcome.activated)
        XCTAssertFalse(outcome.terminatedSelf, "the helper's copy is the one that keeps running")
    }

    func testHelperCopyStillYieldsToANewerBuildAndToItself() {
        let managed = URL(fileURLWithPath: FixtureLocations.managedApp)
        let newer = FakeInstances()
        newer.currentVersion = 1_003_001
        newer.versions = [41: 1_004_000]
        newer.locations = [41: URL(fileURLWithPath: FixtureLocations.installedApp)]
        newer.instances = [AppInstance(processIdentifier: 41, bundleIdentifier: "io.github.ben-ranford.watt")]
        let yielded = SingleInstanceClaim.becomeOnlyInstance(bundleIdentifier: "io.github.ben-ranford.watt",
                                                             currentProcessIdentifier: 99, registry: newer,
                                                             managedBundle: managed)
        XCTAssertTrue(newer.requested.isEmpty)
        XCTAssertEqual(yielded.activated, 41)
        XCTAssertTrue(yielded.terminatedSelf)

        let twin = FakeInstances()
        twin.currentVersion = 1_003_001
        twin.versions = [42: 1_003_001]
        twin.locations = [42: managed]
        twin.instances = [AppInstance(processIdentifier: 42, bundleIdentifier: "io.github.ben-ranford.watt")]
        let second = SingleInstanceClaim.becomeOnlyInstance(bundleIdentifier: "io.github.ben-ranford.watt",
                                                            currentProcessIdentifier: 99, registry: twin,
                                                            managedBundle: managed)
        XCTAssertTrue(twin.requested.isEmpty, "a second launch of the helper's copy leaves the first one running")
        XCTAssertEqual(second.activated, 42)

        let unknown = FakeInstances()
        unknown.currentVersion = 1_003_001
        unknown.versions = [43: 1_003_001]
        unknown.instances = [AppInstance(processIdentifier: 43, bundleIdentifier: "io.github.ben-ranford.watt")]
        let unplaced = SingleInstanceClaim.becomeOnlyInstance(bundleIdentifier: "io.github.ben-ranford.watt",
                                                              currentProcessIdentifier: 99, registry: unknown,
                                                              managedBundle: managed)
        XCTAssertTrue(unknown.requested.isEmpty, "an unreadable location is never stopped")
        XCTAssertEqual(unplaced.activated, 43)
    }

    func testCopyOutsideTheHelperCopyGetsNoPreference() {
        let registry = FakeInstances()
        registry.currentVersion = 1_003_001
        registry.versions = [44: 1_003_001]
        registry.locations = [44: URL(fileURLWithPath: FixtureLocations.managedApp)]
        registry.instances = [AppInstance(processIdentifier: 44, bundleIdentifier: "io.github.ben-ranford.watt")]
        let outcome = SingleInstanceClaim.becomeOnlyInstance(bundleIdentifier: "io.github.ben-ranford.watt",
                                                             currentProcessIdentifier: 99, registry: registry)
        XCTAssertTrue(registry.requested.isEmpty)
        XCTAssertEqual(outcome.activated, 44)
        XCTAssertTrue(outcome.terminatedSelf)
    }

    func testUnreadableBuildYieldsInsteadOfQuittingTheOtherCopy() throws {
        let missing = claim(current: 1_001_000, other: nil, otherPID: 30)
        XCTAssertTrue(missing.registry.requested.isEmpty)
        XCTAssertTrue(missing.registry.forced.isEmpty)
        XCTAssertEqual(missing.outcome.activated, 30)
        XCTAssertTrue(missing.outcome.terminatedSelf)

        let ownMissing = FakeInstances()
        ownMissing.currentVersion = nil
        ownMissing.versions = [31: 1]
        ownMissing.instances = [AppInstance(processIdentifier: 31, bundleIdentifier: "io.github.ben-ranford.watt")]
        let yielded = SingleInstanceClaim.becomeOnlyInstance(bundleIdentifier: "io.github.ben-ranford.watt",
                                                             currentProcessIdentifier: 99, registry: ownMissing)
        XCTAssertTrue(ownMissing.requested.isEmpty)
        XCTAssertEqual(yielded.activated, 31)
        XCTAssertTrue(yielded.terminatedSelf)

        let root = FileManager.default.temporaryDirectory.appendingPathComponent("watt-build-" + UUID().uuidString, isDirectory: true)
        let contents = root.appendingPathComponent("Watt.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: contents, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let plist = contents.appendingPathComponent("Info.plist")
        let bundle = root.appendingPathComponent("Watt.app")
        XCTAssertNil(BundleBuildNumber.read(bundleURL: bundle))
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleVersion": "1001000"], format: .xml, options: 0).write(to: plist)
        XCTAssertEqual(BundleBuildNumber.read(bundleURL: bundle), 1_001_000)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleVersion": "1.1.0"], format: .xml, options: 0).write(to: plist)
        XCTAssertNil(BundleBuildNumber.read(bundleURL: bundle))
        let downloads = root.appendingPathComponent("Downloads/Watt.app/Contents", isDirectory: true)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        try PropertyListSerialization.data(fromPropertyList: ["CFBundleVersion": "1001001"], format: .xml, options: 0).write(to: downloads.appendingPathComponent("Info.plist"))
        XCTAssertNil(BundleBuildNumber.read(bundleURL: downloads.deletingLastPathComponent(), home: root.path),
                     "A readable build inside Downloads is treated as unreadable, so the other copy is not quit")
        XCTAssertNil(BundleBuildNumber.parse("01"))
        XCTAssertNil(BundleBuildNumber.parse(nil))
    }

    private func claim(current: UInt64, other: UInt64?, otherPID: Int32) -> (registry: FakeInstances, outcome: SingleInstanceOutcome) {
        let registry = FakeInstances()
        registry.currentVersion = current
        if let other { registry.versions[otherPID] = other }
        registry.instances = [AppInstance(processIdentifier: otherPID, bundleIdentifier: "io.github.ben-ranford.watt")]
        let outcome = SingleInstanceClaim.becomeOnlyInstance(bundleIdentifier: "io.github.ben-ranford.watt",
                                                             currentProcessIdentifier: 99, registry: registry)
        return (registry, outcome)
    }

    func testRelaunchedProcessDeliversTheHelperFollowUpOnce() async throws {
        let storage = InMemoryStorage()
        let receipt = OperationReceipt(createdAt: Date())
        try storage.write(JSONEncoder().encode(UpdateState.completed(receipt)), key: "update.v1")
        let store = UpdateStore(storage: storage)
        XCTAssertEqual(store.state, .completed(receipt))
        let key = Curve25519.Signing.PrivateKey()
        let trust = UpdateTrust(identity: "test.watt", currentBuild: 1,
                                hostSystemVersion: OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0),
                                publicKey: key.publicKey)
        let adapter = UpdateAdapter(source: OfferSource(), driver: IdleUpdateInstallationDriver(), storage: InMemoryStorage(), trust: trust)
        let router = AppRouter(updateService: adapter, updates: store)
        var routes: [AppDestination] = []
        router.present = { routes.append($0) }
        router.helperChangedAfterUpdate = { true }
        await router.recoverUpdateStartup(adapter: adapter)
        router.notePresentationReady()
        XCTAssertEqual(routes, [.update])
        router.notePresentationReady()
        XCTAssertEqual(routes, [.update])
    }

    func testIntentLaunchDoesNotStopOrReplaceTheRunningInstance() {
        let registry = FakeInstances()
        registry.currentVersion = 1_002_000
        registry.versions = [20: 1_001_000, 21: 1_002_000]
        registry.instances = [20, 21].map { AppInstance(processIdentifier: $0, bundleIdentifier: "io.github.ben-ranford.watt") }
        let outcome = SingleInstanceClaim.becomeOnlyInstance(bundleIdentifier: "io.github.ben-ranford.watt",
                                                             currentProcessIdentifier: 99, registry: registry,
                                                             intentLaunch: true)
        XCTAssertTrue(outcome.deferredForIntent)
        XCTAssertTrue(outcome.stopped.isEmpty)
        XCTAssertNil(outcome.activated)
        XCTAssertFalse(outcome.terminatedSelf)
        XCTAssertTrue(registry.requested.isEmpty)
        XCTAssertTrue(registry.forced.isEmpty)
        XCTAssertTrue(registry.activated.isEmpty)
        XCTAssertFalse(registry.terminatedSelf)
    }

    func testSingleInstanceDoesNothingWhenThisProcessIsAlone() {
        let registry = FakeInstances()
        registry.instances = [AppInstance(processIdentifier: 4, bundleIdentifier: "io.github.ben-ranford.watt")]
        let outcome = SingleInstanceClaim.becomeOnlyInstance(bundleIdentifier: "io.github.ben-ranford.watt",
                                                             currentProcessIdentifier: 4, registry: registry)
        XCTAssertEqual(outcome, SingleInstanceOutcome())
        XCTAssertTrue(registry.requested.isEmpty)
        XCTAssertTrue(registry.forced.isEmpty)
        XCTAssertFalse(registry.terminatedSelf)
        XCTAssertEqual(SingleInstanceClaim.becomeOnlyInstance(bundleIdentifier: "", currentProcessIdentifier: 4, registry: registry), SingleInstanceOutcome())
    }

    private func manifest(_ build: UInt64, sha256: Data = Data(repeating: 1, count: 32), notes: String? = nil) -> UpdateManifest {
        UpdateManifest(identity: "test.watt", build: build, sha256: sha256, minimumSystemVersion: "13.0", notes: notes)
    }

    private func sign(_ key: Curve25519.Signing.PrivateKey, _ manifest: UpdateManifest) throws -> SignedUpdate {
        let payload = try JSONEncoder().encode(manifest)
        return SignedUpdate(payload: payload, signature: try key.signature(for: payload))
    }

    private func stageReady(_ script: InstallScript) async throws -> (AppRouter, OperationReceipt) {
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
private final class InstallScript {
    var calls = 0
    var next: [ServiceOutcome<UpdateState>] = []
    func run(_ receipt: OperationReceipt) async -> ServiceOutcome<UpdateState> {
        calls += 1
        guard !next.isEmpty else { return .failure(.invalidData) }
        switch next.removeFirst() {
        case .success(.completed): return .success(.completed(receipt))
        case .success(.handoffAccepted): return .success(.handoffAccepted(receipt))
        case let other: return other
        }
    }
}

@MainActor
private final class FakeInstances: AppInstanceRegistry {
    var instances: [AppInstance] = []
    var versions: [Int32: UInt64] = [:]
    var currentVersion: UInt64?
    var polite: Set<Int32> = []
    var queried: [String] = []
    var requested: [Int32] = []
    var forced: [Int32] = []
    var activated: [Int32] = []
    var terminatedSelf = false
    var locations: [Int32: URL] = [:]

    func runningInstances(bundleIdentifier: String) -> [AppInstance] {
        queried.append(bundleIdentifier)
        return instances
    }

    func currentBundleVersion() -> UInt64? { currentVersion }

    func bundleVersion(of instance: AppInstance) -> UInt64? { versions[instance.processIdentifier] }

    func requestTermination(_ instance: AppInstance) -> Bool {
        requested.append(instance.processIdentifier)
        guard polite.contains(instance.processIdentifier) else { return false }
        instances.removeAll { $0.processIdentifier == instance.processIdentifier }
        return true
    }

    func forceTermination(_ instance: AppInstance) -> Bool {
        forced.append(instance.processIdentifier)
        instances.removeAll { $0.processIdentifier == instance.processIdentifier }
        return true
    }

    func activate(_ instance: AppInstance) {
        activated.append(instance.processIdentifier)
    }

    func terminateCurrentProcess() {
        terminatedSelf = true
    }

    func bundleURL(of instance: AppInstance) -> URL? { locations[instance.processIdentifier] }
}

@MainActor
private final class OfferSource: UpdateSource {
    var release: SignedUpdate?
    func check() async throws -> SignedUpdate? { release }
    func download(_ _: SignedUpdate) async throws -> Data { Data() }
}



@MainActor
final class LaunchHelperUpdateTests: XCTestCase {
    private let managed = URL(fileURLWithPath: FixtureLocations.managedApp)
    private let updatedCopy = URL(fileURLWithPath: FixtureLocations.path("Library", "Application Support", "Watt", "generations", "11111111-2222-4333-8444-555555555555-3", "Watt.app"))
    private let applications = URL(fileURLWithPath: FixtureLocations.installedApp)

    private struct Placement {
        var protectedCopy = false
        var url: URL? = nil
        var protectedPins = true
        var runningPins = false
    }

    private func facts(
        installed: Bool = true,
        launching: UInt64? = 1_003_002,
        helperBuild: UInt64? = 1_003_001,
        placement: Placement = .init(),
        journal: Bool = false,
        allowUpdate: Bool = true
    ) -> LaunchHelperFacts {
        LaunchHelperFacts(
            helperInstalled: installed,
            launchingBuild: launching,
            installedBuild: installed ? helperBuild : nil,
            runningIsProtectedCopy: placement.protectedCopy,
            protectedCopyURL: installed ? (placement.url ?? managed) : nil,
            protectedCopyMatchesPins: placement.protectedPins,
            runningMatchesPins: placement.runningPins,
            unfinishedInstallJournal: journal,
            automaticHelperUpdateAllowed: allowUpdate)
    }

    private func expect(_ label: String, _ facts: LaunchHelperFacts, _ plan: LaunchHelperPlan,
                        file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(LaunchHelperPolicy.plan(for: facts), plan, label, file: file, line: line)
    }

    func testLaunchLeavesAMissingHelperAlone() {
        expect("nothing installed", facts(installed: false, launching: 1_003_002, helperBuild: nil), .stay)
        expect("journal without a helper is not an install",
               facts(installed: false, journal: true), .stay)
        expect("certificate build does not auto-install",
               facts(installed: false, allowUpdate: false), .stay)
    }

    func testSameBuildKeepsTheProtectedCopyHandover() {
        expect("same pins",
               facts(
                   launching: 1_003_002,
                   helperBuild: 1_003_002,
                   placement: .init(protectedPins: true, runningPins: true)
               ),
               .handOver(managed))
        expect("same build still hands over when a journal remains",
               facts(
                   launching: 1_003_002,
                   helperBuild: 1_003_002,
                   placement: .init(protectedPins: true, runningPins: true),
                   journal: true
               ),
               .handOver(managed))
        expect("same build with different bytes does not rotate or open a mismatched copy",
               facts(
                   launching: 1_003_002,
                   helperBuild: 1_003_002,
                   placement: .init(protectedPins: false, runningPins: false)
               ),
               .stay)
        expect("same build number does not start an automatic upgrade",
               facts(
                   launching: 1_004_005,
                   helperBuild: 1_004_005,
                   placement: .init(protectedPins: false, runningPins: false)
               ),
               .stay)
        expect("unreadable builds still hand over when both copies match the pins",
               facts(
                   launching: nil,
                   helperBuild: nil,
                   placement: .init(protectedPins: true, runningPins: true)
               ),
               .handOver(managed))
        expect("an unreadable launching build is not treated as newer",
               facts(
                   launching: nil,
                   helperBuild: 1_003_002,
                   placement: .init(protectedPins: false, runningPins: false)
               ),
               .stay)
        expect("a certificate build of the same version still hands over",
               facts(
                   launching: 1_003_002,
                   helperBuild: 1_003_002,
                   placement: .init(protectedPins: true, runningPins: true),
                   allowUpdate: false
               ),
               .handOver(managed))
    }

    func testNewerLaunchUpdatesBeforeAnyHandoverToTheOlderCopy() {
        expect("newer Homebrew copy",
               facts(launching: 1_003_002, helperBuild: 1_003_001),
               .updateInstalledHelper)
        expect("newer copy with an unfinished journal resumes through that update",
               facts(launching: 1_003_002, helperBuild: 1_003_001, journal: true),
               .updateInstalledHelper)
        expect("newer copy does not open a protected bundle that fails its own pins first",
               facts(launching: 1_003_002, helperBuild: 1_003_001, placement: .init(protectedPins: false)),
               .updateInstalledHelper)
        expect("the protected copy does not reinstall itself",
               facts(
                   launching: 1_003_002,
                   helperBuild: 1_003_001,
                   placement: .init(protectedCopy: true),
                   journal: true
               ),
               .stay)
        expect("a certificate build does not rotate the protected helper on launch",
               facts(launching: 1_003_002, helperBuild: 1_003_001, allowUpdate: false),
               .stay)
    }

    func testOlderLaunchNeverDowngradesAndHandsOverToTheNewerCopy() {
        expect("older copy opens the newer protected copy",
               facts(
                   launching: 1_003_000,
                   helperBuild: 1_003_002,
                   placement: .init(protectedPins: true, runningPins: false)
               ),
               .handOver(managed))
        expect("a leftover journal does not turn an older launch into a downgrade",
               facts(launching: 1_003_000, helperBuild: 1_003_002, journal: true),
               .handOver(managed))
        expect("a protected copy that fails its own pins is never opened",
               facts(launching: 1_003_000, helperBuild: 1_003_002, placement: .init(protectedPins: false)),
               .stay)
        let older = facts(launching: 1_003_000, helperBuild: 1_003_002)
        let cause = LaunchHelperPolicy.updateCause(
            facts: older, placement: .differentBuildElsewhere(managed: managed))
        XCTAssertEqual(cause, .helperCopyElsewhere)
        XCTAssertFalse(cause.message.localizedCaseInsensitiveContains("turn on the helper"))
        let newer = LaunchHelperPolicy.updateCause(
            facts: facts(launching: 1_003_002, helperBuild: 1_003_001),
            placement: .differentBuildElsewhere(managed: managed))
        XCTAssertEqual(newer, .helperCopyDiffers)
    }

    func testPlacementFromFactsMatchesPinPlacement() {
        let same = facts(
            launching: 1_003_002,
            helperBuild: 1_003_002,
            placement: .init(protectedPins: true, runningPins: true)
        )
        XCTAssertEqual(LaunchHelperPolicy.placement(for: same, running: applications),
                       .sameBuildElsewhere(managed: managed))
        let broken = facts(
            launching: 1_003_002,
            helperBuild: 1_003_001,
            placement: .init(protectedPins: false, runningPins: true)
        )
        XCTAssertEqual(LaunchHelperPolicy.placement(for: broken, running: applications),
                       .differentBuildElsewhere(managed: managed))
        XCTAssertEqual(LaunchHelperPolicy.placement(for: same, running: managed), .managed)
        XCTAssertEqual(LaunchHelperPolicy.placement(for: facts(installed: false), running: applications),
                       .noProtectedInstallation)
    }

    func testSuccessfulUpdateHandsOverOnlyToTheNewPinnedCopy() {
        XCTAssertNil(LaunchHelperPolicy.sameBuildHandoverURL(.differentBuildElsewhere(managed: managed)))
        XCTAssertNil(LaunchHelperPolicy.sameBuildHandoverURL(.managed))
        XCTAssertNil(LaunchHelperPolicy.sameBuildHandoverURL(.noProtectedInstallation))
        XCTAssertEqual(LaunchHelperPolicy.sameBuildHandoverURL(.sameBuildElsewhere(managed: updatedCopy)), updatedCopy)
    }

    func testUpdateRunsOnceAndAFailureDoesNotOpenTheOlderCopy() async {
        for failure in [ServiceFailure.cancelled, .timedOut, .adminRequired, .unknownStatus] {
            var updates = 0
            var rereads = 0
            let result = await LaunchHelperStartup.continuation(plan: .updateInstalledHelper, update: {
                updates += 1
                return updates == 1 ? failure : nil
            }, protectedCopyAfterUpdate: {
                rereads += 1
                return self.updatedCopy
            })
            XCTAssertEqual(result, .stay(helperUpdated: false, failure: failure), "\(failure)")
            XCTAssertEqual(updates, 1, "\(failure) is not retried")
            XCTAssertEqual(rereads, 0, "\(failure) does not look up a handover copy")
        }
    }

    func testSuccessfulUpdateUsesTheRereadCopyAndNotThePreviousOne() async {
        var updates = 0
        let result = await LaunchHelperStartup.continuation(plan: .updateInstalledHelper, update: {
            updates += 1
            return nil
        }, protectedCopyAfterUpdate: { self.updatedCopy })
        XCTAssertEqual(result, .handOver(updatedCopy, helperUpdated: true))
        XCTAssertEqual(updates, 1)
        let unchanged = await LaunchHelperStartup.continuation(plan: .updateInstalledHelper, update: {
            nil
        }, protectedCopyAfterUpdate: { nil })
        XCTAssertEqual(unchanged, .stay(helperUpdated: true, failure: nil))
    }

    func testStayAndSameBuildHandoverDoNotUpdate() async {
        var updates = 0
        let update: () async -> ServiceFailure? = {
            updates += 1
            return nil
        }
        let stayed = await LaunchHelperStartup.continuation(plan: .stay, update: update, protectedCopyAfterUpdate: { self.managed })
        XCTAssertEqual(stayed, .stay(helperUpdated: false, failure: nil))
        let handed = await LaunchHelperStartup.continuation(
            plan: .handOver(managed), update: update, protectedCopyAfterUpdate: { self.updatedCopy })
        XCTAssertEqual(handed, .handOver(managed, helperUpdated: false))
        XCTAssertEqual(updates, 0)
    }

    func testLaunchUpdateRotatesSoAnInterruptedInstallCanResume() async {
        let bundle = URL(fileURLWithPath: FixtureLocations.installedApp)
        let digest = String(repeating: "ab", count: 32)
        var commands: [HelperBundleInstall.Command] = []
        let cancelled = await LaunchHelperUpdate.install(bundle: bundle, executable: { _ in true }) { command in
            commands.append(command)
            if command.arguments.first == "--preflight" {
                return .success("Approval: \(digest)\n")
            }
            return .failure(.cancelled)
        }
        XCTAssertEqual(cancelled, .cancelled)
        XCTAssertEqual(commands.map(\.privileged), [false, true])
        XCTAssertEqual(commands[0].arguments, ["--preflight", "--source", bundle.path])
        XCTAssertEqual(commands[1].arguments.first, "--rotate-reviewed")
        XCTAssertEqual(commands[1].arguments, ["--rotate-reviewed", "--source", bundle.path, "--approval", digest])

        var privileged = 0
        let preflightFailed = await LaunchHelperUpdate.install(bundle: bundle, executable: { _ in true }) { command in
            if command.privileged { privileged += 1 }
            return .failure(.unknownStatus)
        }
        XCTAssertEqual(preflightFailed, .unknownStatus)
        XCTAssertEqual(privileged, 0, "a failed preflight does not ask for an administrator password")

        var calls = 0
        let missing = await LaunchHelperUpdate.install(bundle: bundle, executable: { _ in false }) { _ in
            calls += 1
            return .success("")
        }
        XCTAssertEqual(missing, .unknownStatus)
        XCTAssertEqual(calls, 0)
    }

    func testCancelledLaunchUpdateStaysUsableAndDoesNotRetry() {
        let setup = SettingsHelperSetup()
        setup.unavailableReason = .installationRequired
        var installs = 0
        setup.installHelper = { installs += 1; return .cancelled }
        setup.noteLaunchHelperUpdateStarted()
        XCTAssertTrue(setup.isInstalling)
        setup.noteLaunchHelperUpdateFinished()
        setup.presenceProbe = { .otherCopy }
        setup.recordLaunchHelperUpdateFailure(.cancelled, presence: .otherCopy)
        XCTAssertFalse(setup.isInstalling)
        XCTAssertEqual(installs, 0, "recording the failure does not start another install")
        XCTAssertEqual(setup.message, "The helper update was cancelled. You can update it again in Settings. Watt? will keep running.")
        XCTAssertTrue(setup.canInstallHelper, "Settings can still install later, without a launch loop")
        XCTAssertTrue(setup.canRetryHelperUpdate)
        XCTAssertEqual(setup.helperInstallButtonTitle, "Update Helper…")
        XCTAssertEqual(setup.statusTitle, "Needs update")
        XCTAssertNotEqual(setup.statusTitle, "Other copy")

        XCTAssertEqual(SettingsHelperSetup.launchUpdateFailureMessage(.timedOut),
                       "Updating the helper took too long, so Watt? stopped waiting. You can update it again in Settings. Watt? will keep running.")
        XCTAssertEqual(SettingsHelperSetup.launchUpdateFailureMessage(.adminRequired),
                       "Watt? couldn’t update the helper. You can update it again in Settings. It will keep running.")
        setup.recordLaunchHelperUpdateFailure(.untrustedIdentity, presence: .unfinished, connectedAfterUpdate: true)
        XCTAssertEqual(setup.message, SettingsHelperSetup.launchUpdateConnectionMessage)
        XCTAssertEqual(setup.installPresence, .unfinished)
        for text in [setup.message, SettingsHelperSetup.launchUpdateConnectionMessage,
                     SettingsHelperSetup.launchUpdateFailureMessage(.cancelled),
                     SettingsHelperSetup.launchUpdateFailureMessage(.timedOut),
                     SettingsHelperSetup.launchUpdateFailureMessage(.unknownStatus)].compactMap({ $0 }) {
            XCTAssertFalse(text.contains("\u{2014}"), text)
            XCTAssertFalse(text.localizedCaseInsensitiveContains("not installed"), text)
        }
    }

    func testLaunchSourceUpdatesTheHelperBeforeOpeningAProtectedCopy() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("App/WattApp.swift"), encoding: .utf8)
        let plan = try XCTUnwrap(app.range(of: "LaunchHelperPolicy.plan(for: launchFacts)"))
        let install = try XCTUnwrap(app.range(of: "await LaunchHelperUpdate.install"))
        let open = try XCTUnwrap(app.range(of: "ManagedCopyPolicy.openManagedCopy"))
        let claim = try XCTUnwrap(app.range(of: "await WattIntentSession.finishLaunchClaim()"))
        XCTAssertLessThan(plan.lowerBound, install.lowerBound)
        XCTAssertLessThan(install.lowerBound, open.lowerBound)
        XCTAssertLessThan(open.lowerBound, claim.lowerBound)
        XCTAssertEqual(app.components(separatedBy: "LaunchHelperUpdate.install").count, 2,
                       "launch installs the helper once")
        XCTAssertFalse(app[plan.lowerBound..<claim.upperBound].contains("while "))
        XCTAssertEqual(app.components(separatedBy: "ProductionHelperComposition.configured()").count, 2)
        XCTAssertEqual(app.components(separatedBy: "noteOlderHelperUpdateSucceeded()").count, 3,
                       "a finished update clears the needs-update state on both stay and handover")
        let noted = try XCTUnwrap(app.range(of: "noteOlderHelperNeedsUpdate()"))
        XCTAssertLessThan(noted.lowerBound, install.lowerBound)
    }
}

@MainActor
final class LaunchHelperUpdateWaitTests: XCTestCase {
    func testPasswordWaitIgnoresTheClockUntilThePersonAnswersOrCancels() {
        var session = LaunchHelperUpdateSession()
        let start: TimeInterval = 25
        session.begin(.untilThePersonAnswers, now: start)
        session.advance(to: start + HelperBundleInstall.preflightTimeout + 86_400)
        XCTAssertEqual(session.phase, .waiting(.untilThePersonAnswers))
        XCTAssertTrue(session.isWaitingOnThePerson)
        XCTAssertFalse(session.canRetry)
        let prompt = HelperInstallWait.forCommand(
            .init(executable: FixtureLocations.path("usr", "bin", "osascript"), arguments: ["-e", ""], privileged: true))
        XCTAssertEqual(prompt, .untilThePersonAnswers)
        XCTAssertNil(prompt.processTimeout)
        XCTAssertFalse(prompt.expired(startedAt: start, now: start + 86_400))
        session.record(.cancelled)
        XCTAssertEqual(session.phase, .needsRetry(.cancelled))
        XCTAssertTrue(session.canRetry)
        session.retry(now: start + 90_000)
        XCTAssertEqual(session.phase, .waiting(.untilThePersonAnswers))
        session.finish(nil)
        XCTAssertEqual(session.phase, .succeeded)
        XCTAssertFalse(session.canRetry)
    }

    func testBoundedStepEndsOnTheInjectedClockAndRetryWaitsForThePerson() {
        var session = LaunchHelperUpdateSession()
        let limit = HelperBundleInstall.preflightTimeout
        session.begin(.bounded(limit), now: 0)
        session.advance(to: limit - 0.001)
        XCTAssertEqual(session.phase, .waiting(.bounded(limit)))
        session.advance(to: limit)
        XCTAssertEqual(session.phase, .needsRetry(.timedOut))
        let direct = HelperInstallWait.forCommand(
            .init(executable: FixtureLocations.path("Applications", "Watt.app", "Contents", "MacOS", "WattHelperInstaller"),
                  arguments: ["--preflight"], privileged: false))
        XCTAssertEqual(direct.processTimeout, limit)
        session.retry(now: limit + 1)
        XCTAssertTrue(session.isWaitingOnThePerson)
        session.advance(to: limit + 86_400)
        XCTAssertTrue(session.isWaitingOnThePerson, "a retry shows the password dialog, which has no app deadline")
    }

    func testSettingsKeepsThePasswordWaitAndOffersUpdateAfterCancel() async {
        let setup = preparedSetup()
        var now: TimeInterval = 100
        setup.helperUpdateNow = { now }
        setup.noteOlderHelperNeedsUpdate()
        XCTAssertEqual(setup.statusTitle, "Needs update")
        XCTAssertEqual(setup.statusSubtitle, "The helper is older than this copy of Watt?. Update it to use it with this copy.")
        XCTAssertEqual(setup.componentsInstallSubtitle, "Helper needs an update")
        XCTAssertEqual(setup.helperInstallButtonTitle, "Update Helper…")
        XCTAssertTrue(setup.isInstalling)
        XCTAssertTrue(setup.launchUpdate.isWaitingOnThePerson)
        now += 86_400
        setup.advanceHelperUpdateWait()
        XCTAssertTrue(setup.launchUpdate.isWaitingOnThePerson)
        XCTAssertNil(setup.installResult)
        XCTAssertTrue(setup.isInstalling)
        await setup.refreshStatus()
        setup.noteHelperResponding(false)
        XCTAssertEqual(setup.installPresence, .needsUpdate)
        setup.noteLaunchHelperUpdateFinished()
        setup.recordLaunchHelperUpdateFailure(.cancelled, presence: .otherCopy)
        XCTAssertEqual(setup.statusTitle, "Needs update")
        XCTAssertNotEqual(setup.statusTitle, "Other copy")
        XCTAssertEqual(setup.message, SettingsHelperSetup.launchUpdateFailureMessage(.cancelled))
        XCTAssertTrue(setup.message?.contains("Settings") == true)
        XCTAssertTrue(setup.canRetryHelperUpdate)
        await setup.refreshStatus()
        XCTAssertEqual(setup.installPresence, .needsUpdate, "opening Settings again does not relabel an older helper as another copy")
        var installs = 0
        setup.installHelper = {
            installs += 1
            return .cancelled
        }
        let retried = await setup.installFromInterface()
        XCTAssertEqual(retried, .cancelled)
        XCTAssertEqual(installs, 1, "Settings runs the helper update again without a relaunch")
        XCTAssertEqual(setup.statusTitle, "Needs update")
        XCTAssertTrue(setup.canRetryHelperUpdate)
        XCTAssertEqual(setup.message, SettingsHelperSetup.launchUpdateFailureMessage(.cancelled))
        for text in [setup.statusTitle, setup.statusSubtitle, setup.componentsInstallSubtitle,
                     setup.helperInstallButtonTitle, setup.message].compactMap({ $0 }) {
            XCTAssertFalse(text.contains("\u{2014}"), text)
        }
    }

    func testBoundedSettingsWaitTimesOutWithoutSleepingAndCanBeRetried() async {
        let setup = preparedSetup()
        var now: TimeInterval = 0
        setup.helperUpdateNow = { now }
        var installs = 0
        setup.installHelper = {
            installs += 1
            return nil
        }
        setup.beginHelperUpdateWait(.bounded(HelperBundleInstall.preflightTimeout))
        now = HelperBundleInstall.preflightTimeout - 1
        setup.advanceHelperUpdateWait()
        XCTAssertNil(setup.installResult)
        XCTAssertTrue(setup.isInstalling)
        XCTAssertEqual(installs, 0)
        now = HelperBundleInstall.preflightTimeout
        setup.advanceHelperUpdateWait()
        XCTAssertFalse(setup.isInstalling)
        XCTAssertEqual(setup.launchUpdate.phase, .needsRetry(.timedOut))
        XCTAssertEqual(setup.statusTitle, "Needs update")
        XCTAssertEqual(setup.statusSubtitle, "The helper is older than this copy of Watt?. Update it to use it with this copy.")
        XCTAssertEqual(setup.message, SettingsHelperSetup.launchUpdateFailureMessage(.timedOut))
        XCTAssertTrue(setup.canRetryHelperUpdate)
        XCTAssertEqual(setup.helperInstallButtonTitle, "Update Helper…")
        let retried = await setup.installFromInterface()
        XCTAssertNil(retried)
        XCTAssertEqual(installs, 1)
        XCTAssertFalse(setup.canRetryHelperUpdate)
        XCTAssertFalse(setup.isInstalling)
    }

    func testADifferentCopyStaysOtherCopyWhenNoUpdateIsOutstanding() async {
        let setup = preparedSetup()
        setup.installBuildsProbe = { HelperInstallBuilds(candidate: 1_004_005, installed: 1_004_005) }
        setup.installPresence = .otherCopy
        await setup.refreshStatus()
        XCTAssertEqual(setup.statusTitle, "Other copy")
        XCTAssertEqual(setup.statusSubtitle, "The helper is set up for a different copy of Watt?. Install it again to use it with this copy.")
        XCTAssertTrue(setup.canInstallHelper)
        XCTAssertEqual(setup.helperInstallButtonTitle, "Install Helper…")
        XCTAssertFalse(setup.canRetryHelperUpdate)
        XCTAssertEqual(HelperInstallPresence.whileUpdateOutstanding(.otherCopy), .needsUpdate)
        XCTAssertEqual(HelperInstallPresence.whileUpdateOutstanding(.unfinished), .needsUpdate)
        XCTAssertEqual(HelperInstallPresence.whileUpdateOutstanding(.notInstalled), .notInstalled)
        XCTAssertEqual(HelperInstallPresence.whileUpdateOutstanding(.needsUpdate), .needsUpdate)
    }

    func testAnOlderCopyDoesNotOfferTheReinstallTheInstallerRefuses() async {
        let setup = preparedSetup()
        setup.installBuildsProbe = { HelperInstallBuilds(candidate: 1_004_004, installed: 1_004_005) }
        await setup.refreshStatus()
        XCTAssertEqual(setup.statusTitle, "Other copy")
        XCTAssertFalse(setup.canInstallHelper)
        XCTAssertFalse(setup.statusSubtitle.contains("Install it again"))
        XCTAssertTrue(setup.statusSubtitle.contains("older"))
        XCTAssertFalse(setup.statusSubtitle.contains("\u{2014}"))
        XCTAssertFalse(HelperReplacementPolicy.explicitReinstallAccepted(candidate: 1_004_004, installed: 1_004_005))
    }

    func testAFinishedUpdateDoesNotKeepTheNeedsUpdateLabel() {
        let setup = preparedSetup()
        setup.noteOlderHelperNeedsUpdate()
        XCTAssertEqual(setup.statusTitle, "Needs update")
        setup.noteLaunchHelperUpdateFinished()
        setup.noteOlderHelperUpdateSucceeded()
        XCTAssertEqual(setup.statusTitle, "Other copy")
        XCTAssertFalse(setup.isInstalling)
        XCTAssertFalse(setup.canRetryHelperUpdate)
        XCTAssertEqual(setup.launchUpdate.phase, .succeeded)
    }

    private func preparedSetup() -> SettingsHelperSetup {
        let setup = SettingsHelperSetup()
        setup.unavailableReason = .installationRequired
        setup.presenceProbe = { .otherCopy }
        setup.installHelper = { nil }
        return setup
    }
}
