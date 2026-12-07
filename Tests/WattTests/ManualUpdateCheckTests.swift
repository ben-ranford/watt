import AppKit
import CryptoKit
import SwiftUI
import XCTest
@testable import Watt

@MainActor
final class ManualUpdateCheckTests: XCTestCase {
    func testManualCheckOffersAPausedRolloutAndTheWindowShowsInstall() async throws {
        let storage = InMemoryStorage()
        try storage.write(JSONEncoder().encode(UpdateState.failed(.cancelled, nil)), key: "update.v1")
        let store = UpdateStore(storage: storage)
        XCTAssertEqual(store.state, .failed(.cancelled, nil))
        let rig = try makeRig(paused: true, percent: 0, bucket: 99)
        let router = AppRouter(updateService: rig.adapter, updates: store)
        XCTAssertTrue(router.canCheckForUpdates)
        let opened = SoftwareUpdateWindows()
        opened.install(on: router)

        XCTAssertTrue(router.checkForUpdatesNow())
        let window = try XCTUnwrap(opened.window)
        defer { window.close() }
        for _ in 0..<40 {
            if case .available = router.updates.state { break }
            await Task.yield()
        }
        XCTAssertEqual(router.updates.state, .available(version: "1.2.3"))
        let chrome = router.softwareUpdateChrome
        XCTAssertEqual(chrome, .offer("1.2.3"))
        XCTAssertTrue(chrome.isInstallOffer)
        XCTAssertFalse(chrome.isChecking)
        XCTAssertEqual(visibleSoftwareUpdateWindows().count, 1)
        XCTAssertEqual(window.identifier, SoftwareUpdateWindowMetrics.identifier)
        XCTAssertTrue(window.isVisible)
    }

    func testCheckingIdleAndFailedNeverShareChrome() {
        XCTAssertEqual(SoftwareUpdateChrome.presented(
            upToDate: false, couldntCheck: false, unattended: false, pendingRecovery: false,
            ready: false, downloadVersion: nil, state: .checking
        ), .checking)
        XCTAssertTrue(SoftwareUpdateChrome.presented(
            upToDate: false, couldntCheck: false, unattended: false, pendingRecovery: false,
            ready: false, downloadVersion: nil, state: .available(version: "1.2.3")
        ).isInstallOffer)
        for state in [UpdateState.idle, .failed(.cancelled, nil), .failed(.timedOut, nil)] {
            let chrome = SoftwareUpdateChrome.presented(
                upToDate: false, couldntCheck: false, unattended: false, pendingRecovery: false,
                ready: false, downloadVersion: nil, state: state
            )
            XCTAssertEqual(chrome, .finished, "\(state)")
            XCTAssertFalse(chrome.isChecking)
            XCTAssertFalse(chrome.isInstallOffer)
        }
        XCTAssertEqual(SoftwareUpdateChrome.presented(
            upToDate: true, couldntCheck: false, unattended: false, pendingRecovery: false,
            ready: false, downloadVersion: nil, state: .idle
        ), .alert)
        XCTAssertEqual(SoftwareUpdateChrome.presented(
            upToDate: false, couldntCheck: true, unattended: false, pendingRecovery: false,
            ready: false, downloadVersion: nil, state: .failed(.timedOut, nil)
        ), .alert)
    }

    func testIdleStoreCanCheckAndAPausedRolloutIsOffered() async throws {
        let store = UpdateStore(storage: InMemoryStorage())
        XCTAssertEqual(store.state, .idle)
        let rig = try makeRig(paused: true, percent: 0, bucket: 0)
        let router = AppRouter(updateService: rig.adapter, updates: store)
        XCTAssertTrue(router.canCheckForUpdates)
        XCTAssertTrue(router.checkForUpdatesNow())
        for _ in 0..<40 {
            if case .available = router.updates.state { break }
            await Task.yield()
        }
        XCTAssertEqual(router.updates.state, .available(version: "1.2.3"))
        XCTAssertFalse(router.upToDatePresented)
    }

    func testAutomaticCheckWithholdsAPausedRollout() async throws {
        let rig = try makeRig(paused: true, percent: 0, bucket: 0)
        let router = AppRouter(updateService: rig.adapter)
        var routes: [AppDestination] = []
        router.present = { routes.append($0) }
        var reported: ServiceOutcome<String?>?
        XCTAssertTrue(router.checkForUpdatesInBackground(isEnabled: { true }, finished: { reported = $0 }))
        for _ in 0..<40 {
            if reported != nil { break }
            await Task.yield()
        }
        XCTAssertEqual(router.updates.state, .idle)
        XCTAssertFalse(router.upToDatePresented)
        XCTAssertTrue(routes.isEmpty)
        guard case .success(nil) = reported else {
            return XCTFail("automatic paused check should stay quiet, got \(String(describing: reported))")
        }
    }

    func testSilentTransportTimesOutOnTheInjectedClockAndCanCheckAgain() async {
        let scheduler = ManualUpdateScheduler(clock: FakeWattClock())
        let router = AppRouter(updateService: SilentTransport())
        router.updateCheckScheduler = scheduler
        router.updateCheckTimeout = 15
        XCTAssertTrue(router.checkForUpdatesNow())
        XCTAssertEqual(router.updates.state, .checking)
        scheduler.advance(by: 14)
        XCTAssertEqual(router.updates.state, .checking)
        scheduler.advance(by: 1)
        XCTAssertEqual(router.updates.state, .failed(.timedOut, nil))
        XCTAssertTrue(router.couldntCheckPresented)
        XCTAssertTrue(router.canCheckForUpdates)
        XCTAssertEqual(router.softwareUpdateChrome, .alert)
        XCTAssertFalse(router.softwareUpdateChrome.isChecking)

        XCTAssertTrue(router.checkForUpdatesNow())
        XCTAssertEqual(router.updates.state, .checking)
        scheduler.advance(by: 15)
        XCTAssertEqual(router.updates.state, .failed(.timedOut, nil))
        XCTAssertTrue(router.canCheckForUpdates)
    }

    func testCancelDuringCheckingClosesTheWindowAndAllowsAnotherCheck() async throws {
        let scheduler = ManualUpdateScheduler(clock: FakeWattClock())
        let router = AppRouter(updateService: SilentTransport())
        router.updateCheckScheduler = scheduler
        router.updateCheckTimeout = 60
        let opened = SoftwareUpdateWindows()
        opened.install(on: router)
        XCTAssertTrue(router.checkForUpdatesNow())
        let window = try XCTUnwrap(opened.window)
        XCTAssertEqual(window.identifier, SoftwareUpdateWindowMetrics.identifier)
        XCTAssertTrue(window.isVisible)
        XCTAssertEqual(router.softwareUpdateChrome, .checking)
        XCTAssertTrue(visibleSoftwareUpdateWindows().contains { $0 === window })
        XCTAssertTrue(router.cancelUpdateCheck())
        XCTAssertFalse(window.isVisible)
        XCTAssertFalse(visibleSoftwareUpdateWindows().contains { $0 === window })
        XCTAssertEqual(router.updates.state, .failed(.cancelled, nil))
        XCTAssertEqual(router.softwareUpdateChrome, .finished)
        XCTAssertFalse(router.softwareUpdateChrome.isChecking)
        XCTAssertTrue(router.canCheckForUpdates)

        let followUp = try makeRig(paused: true, percent: 0, bucket: 50)
        let stored = InMemoryStorage()
        try stored.write(JSONEncoder().encode(UpdateState.idle), key: "update.v1")
        let idle = UpdateStore(storage: stored)
        XCTAssertEqual(idle.state, .idle)
        let next = AppRouter(updateService: followUp.adapter, updates: idle)
        XCTAssertTrue(next.canCheckForUpdates)
        let openedOffer = SoftwareUpdateWindows()
        openedOffer.install(on: next)
        XCTAssertTrue(next.checkForUpdatesNow())
        let offer = try XCTUnwrap(openedOffer.window)
        defer { offer.close() }
        for _ in 0..<40 {
            if case .available = next.updates.state { break }
            await Task.yield()
        }
        XCTAssertEqual(next.updates.state, .available(version: "1.2.3"))
        XCTAssertEqual(next.softwareUpdateChrome, .offer("1.2.3"))
        XCTAssertTrue(next.softwareUpdateChrome.isInstallOffer)
        XCTAssertFalse(next.softwareUpdateChrome.isChecking)
        XCTAssertTrue(offer.isVisible)
        XCTAssertEqual(offer.identifier, SoftwareUpdateWindowMetrics.identifier)
        XCTAssertTrue(visibleSoftwareUpdateWindows().contains { $0 === offer })
    }

    private func visibleSoftwareUpdateWindows() -> [NSWindow] {
        NSApp.windows.filter {
            $0.identifier == SoftwareUpdateWindowMetrics.identifier && $0.isVisible
        }
    }

    private func makeRig(paused: Bool, percent: Int, bucket: Int) throws -> CheckRig {
        let key = Curve25519.Signing.PrivateKey()
        let artifact = Data("watt-bytes".utf8)
        let rollout = UpdateRollout(basis: 1_700_000_000, interval: 86_400,
                                    steps: [1, 2, 5, 10, 20, 50, 100],
                                    paused: paused, percent: percent, critical: false, halted: false)
        let manifest = UpdateManifest(identity: "dev.watt.example", build: 1_002_003,
                                      sha256: Data(SHA256.hash(data: artifact)), minimumSystemVersion: "13.0",
                                      notes: "### Fixes\n\n* manual check", rollout: rollout)
        let payload = try JSONEncoder().encode(manifest)
        let source = ReadySource()
        source.release = SignedUpdate(payload: payload, signature: try key.signature(for: payload))
        let trust = UpdateTrust(identity: "dev.watt.example", currentBuild: 1_002_000,
                                hostSystemVersion: .init(majorVersion: 14, minorVersion: 0, patchVersion: 0),
                                publicKey: key.publicKey)
        let adapter = UpdateAdapter(source: source, driver: IdleDriver(), storage: InMemoryStorage(), trust: trust)
        adapter.rolloutBucket = bucket
        adapter.rolloutNow = { Date(timeIntervalSince1970: 1_700_000_000) }
        return CheckRig(adapter: adapter)
    }
}

private extension AppRouter {
    var softwareUpdateChrome: SoftwareUpdateChrome {
        SoftwareUpdateChrome.presented(
            upToDate: upToDatePresented,
            couldntCheck: couldntCheckPresented,
            unattended: isUnattendedInstall,
            pendingRecovery: pendingProtectedReceipt != nil,
            ready: readyReceipt != nil,
            downloadVersion: downloadVersion,
            state: updates.state
        )
    }
}

@MainActor
private final class SoftwareUpdateWindows {
    var window: NSWindow?
    func install(on router: AppRouter) {
        _ = NSApplication.shared
        router.present = { [weak self] destination in
            guard destination == .softwareUpdate else { return }
            let made = SoftwareUpdateWindowMetrics.makeWindow(
                content: UpdateRootView(softwareUpdate: true).environmentObject(router))
            made.isReleasedWhenClosed = false
            made.center()
            made.makeKeyAndOrderFront(nil)
            self?.window = made
        }
    }
}

private struct CheckRig {
    let adapter: UpdateAdapter
}

@MainActor
private final class ReadySource: UpdateSource {
    var release: SignedUpdate?
    func check() async throws -> SignedUpdate? { release }
    func download(_ release: SignedUpdate) async throws -> Data { Data() }
}

@MainActor
private final class IdleDriver: UpdateInstallationDriver {
    func stage(_ bytes: Data, manifest: UpdateManifest, receipt: OperationReceipt) throws {}
    func verifyStaged(manifest: UpdateManifest, receipt: OperationReceipt) throws {}
    func replace(manifest: UpdateManifest, receipt: OperationReceipt) throws {}
    func placement(manifest: UpdateManifest, receipt: OperationReceipt) throws -> UpdatePlacement { .original }
    func rollback(receipt: OperationReceipt) throws {}
    func launch(manifest: UpdateManifest, receipt: OperationReceipt) throws {}
    func launched(manifest: UpdateManifest, receipt: OperationReceipt) throws -> Bool { false }
    func discard(receipt: OperationReceipt) throws {}
    func stagingAbsent(receipt: OperationReceipt) throws -> Bool { true }
}

/// Launch reconciliation for a persisted staged update.
@MainActor
final class StaleUpdateHarness {
    let key = Curve25519.Signing.PrivateKey()
    let source = StaleUpdateSource()
    let driver = StaleUpdateDriver()
    let journal = InMemoryStorage()
    let defaults = InMemoryStorage()
    let adapter: UpdateAdapter
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    init(currentBuild: UInt64) {
        let trust = UpdateTrust(identity: "test.watt", currentBuild: currentBuild,
                                hostSystemVersion: OperatingSystemVersion(majorVersion: 14, minorVersion: 0, patchVersion: 0),
                                publicKey: key.publicKey)
        adapter = UpdateAdapter(source: source, driver: driver, storage: journal, trust: trust)
    }

    @discardableResult
    func stage(build: UInt64, createdAt: Date, bytes: Data = Data("payload".utf8),
               files: Bool = true, badSignature: Bool = false,
               phase: UpdateTransaction.Phase = .staged, installed: Bool = false) throws -> OperationReceipt {
        let manifest = UpdateManifest(identity: "test.watt", build: build,
                                      sha256: Data(SHA256.hash(data: bytes)), minimumSystemVersion: "13.0")
        let payload = try JSONEncoder().encode(manifest)
        let signature = badSignature ? Data(repeating: 9, count: 64) : try key.signature(for: payload)
        let receipt = OperationReceipt(createdAt: createdAt)
        if files { driver.payloads[receipt.id] = bytes }
        if installed { driver.installed = bytes }
        let entry = UpdateTransaction(receipt: receipt, release: SignedUpdate(payload: payload, signature: signature), phase: phase)
        var entries = try journal.read(key: UpdateAdapter.transactionStorageKey).map {
            try JSONDecoder().decode([UpdateTransaction].self, from: $0)
        } ?? []
        entries.append(entry)
        try journal.write(JSONEncoder().encode(entries), key: UpdateAdapter.transactionStorageKey)
        try defaults.write(JSONEncoder().encode(UpdateState.staged(receipt)), key: "update.v1")
        return receipt
    }

    func publish(build: UInt64, bytes: Data) throws {
        source.bytes = bytes
        let manifest = UpdateManifest(identity: "test.watt", build: build,
                                      sha256: Data(SHA256.hash(data: bytes)), minimumSystemVersion: "13.0")
        let payload = try JSONEncoder().encode(manifest)
        source.release = SignedUpdate(payload: payload, signature: try key.signature(for: payload))
    }

    func phases() throws -> [UpdateTransaction.Phase] {
        guard let data = try journal.read(key: UpdateAdapter.transactionStorageKey) else { return [] }
        return try JSONDecoder().decode([UpdateTransaction].self, from: data).map(\.phase)
    }

    func persistedUpdate() throws -> UpdateState? {
        guard let data = try defaults.read(key: "update.v1") else { return nil }
        return try JSONDecoder().decode(UpdateState.self, from: data)
    }

    func router() -> (AppRouter, UpdateStore) {
        let store = UpdateStore(storage: defaults)
        return (AppRouter(updateService: adapter, updates: store), store)
    }
}

@MainActor
final class StaleUpdateSource: UpdateSource {
    var release: SignedUpdate?
    var bytes = Data()
    func check() async throws -> SignedUpdate? { release }
    func download(_ release: SignedUpdate) async throws -> Data { bytes }
}

@MainActor
final class StaleUpdateDriver: UpdateInstallationDriver {
    var payloads: [UUID: Data] = [:]
    var installed: Data?
    var running: OperationReceipt?

    func stage(_ bytes: Data, manifest: UpdateManifest, receipt: OperationReceipt) throws {
        guard Data(SHA256.hash(data: bytes)) == manifest.sha256 else { throw ServiceFailure.invalidData }
        payloads[receipt.id] = bytes
    }
    func verifyStaged(manifest: UpdateManifest, receipt: OperationReceipt) throws {
        guard let bytes = payloads[receipt.id], Data(SHA256.hash(data: bytes)) == manifest.sha256 else {
            throw ServiceFailure.untrustedIdentity
        }
    }
    func replace(manifest: UpdateManifest, receipt: OperationReceipt) throws {
        try verifyStaged(manifest: manifest, receipt: receipt)
        installed = payloads[receipt.id]
    }
    func placement(manifest: UpdateManifest, receipt: OperationReceipt) throws -> UpdatePlacement {
        guard let installed, Data(SHA256.hash(data: installed)) == manifest.sha256 else { return .original }
        return .replacement
    }
    func rollback(receipt: OperationReceipt) throws { installed = nil }
    func launch(manifest: UpdateManifest, receipt: OperationReceipt) throws {
        guard try placement(manifest: manifest, receipt: receipt) == .replacement else { throw ServiceFailure.untrustedIdentity }
        running = receipt
    }
    func launched(manifest: UpdateManifest, receipt: OperationReceipt) throws -> Bool { running == receipt }
    func discard(receipt: OperationReceipt) throws { payloads[receipt.id] = nil }
    func stagingAbsent(receipt: OperationReceipt) throws -> Bool { payloads[receipt.id] == nil }
}

@MainActor
final class StaleStagedUpdateTests: XCTestCase {
    func testStaleOlderOrEqualBuildIsDiscardedAndTheButtonIsEnabled() async throws {
        for (running, stagedBuild) in [(UInt64(2), UInt64(2)), (UInt64(3), UInt64(2))] {
            let harness = StaleUpdateHarness(currentBuild: running)
            let receipt = try harness.stage(build: stagedBuild, createdAt: harness.now)
            let (router, _) = harness.router()
            XCTAssertFalse(router.canCheckForUpdates, "running \(running) staged \(stagedBuild)")
            router.reconcilePersistedUpdate(adapter: harness.adapter, now: harness.now)
            XCTAssertTrue(router.canCheckForUpdates, "running \(running) staged \(stagedBuild)")
            XCTAssertEqual(router.updates.state, .idle)
            XCTAssertEqual(try harness.phases(), [.discarded])
            XCTAssertTrue(try harness.driver.stagingAbsent(receipt: receipt))
            XCTAssertEqual(try harness.persistedUpdate(), .idle)
            guard case .success(nil) = await harness.adapter.check() else {
                return XCTFail("a discarded staged entry must not block the next check")
            }
            XCTAssertTrue(router.checkForUpdatesNow())
        }
    }

    func testMissingSignatureHashAndExpiredStagingAreDiscarded() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let expiredAt = now.addingTimeInterval(-(UpdateAdapter.readyUpdateMaximumAge + 60))
        let cases: [(String, (StaleUpdateHarness) throws -> OperationReceipt)] = [
            ("missing", { try $0.stage(build: 2, createdAt: now, files: false) }),
            ("signature", { try $0.stage(build: 2, createdAt: now, badSignature: true) }),
            ("hash", { harness in
                let receipt = try harness.stage(build: 2, createdAt: now, bytes: Data("signed".utf8))
                harness.driver.payloads[receipt.id] = Data("tampered".utf8)
                return receipt
            }),
            ("expired", { try $0.stage(build: 2, createdAt: expiredAt) }),
        ]
        for (name, prepare) in cases {
            let harness = StaleUpdateHarness(currentBuild: 1)
            let receipt = try prepare(harness)
            let (router, _) = harness.router()
            router.reconcilePersistedUpdate(adapter: harness.adapter, now: now)
            XCTAssertTrue(router.canCheckForUpdates, name)
            XCTAssertEqual(router.updates.state, .idle, name)
            XCTAssertEqual(try harness.phases(), [.discarded], name)
            XCTAssertTrue(try harness.driver.stagingAbsent(receipt: receipt), name)
            XCTAssertFalse(router.offersReadyInstall, name)
        }
    }

    func testValidNewerStagedUpdateIsOfferedAsInstall() throws {
        _ = NSApplication.shared
        let harness = StaleUpdateHarness(currentBuild: 1)
        let receipt = try harness.stage(build: 2, createdAt: harness.now)
        let (router, store) = harness.router()
        var presented: [AppDestination] = []
        router.present = { presented.append($0) }
        router.reconcilePersistedUpdate(adapter: harness.adapter, now: harness.now)
        XCTAssertEqual(store.state, .staged(receipt))
        XCTAssertEqual(router.readyReceipt, receipt)
        XCTAssertEqual(router.downloadVersion, "2")
        XCTAssertEqual(router.softwareUpdateChrome, .ready("2"))
        XCTAssertTrue(router.offersReadyInstall)
        XCTAssertFalse(router.canCheckForUpdates, "a real ready update is installed, not checked over")
        XCTAssertEqual(try harness.phases(), [.staged])
        XCTAssertFalse(try harness.driver.stagingAbsent(receipt: receipt))
        let windows = SoftwareUpdateWindows()
        let record = router.present
        windows.install(on: router)
        let openUpdate = router.present
        router.present = { destination in
            record(destination)
            openUpdate(destination)
        }
        router.notePresentationReady()
        XCTAssertEqual(presented, [.softwareUpdate])
        let readyWindow = try XCTUnwrap(windows.window)
        defer { readyWindow.close() }
        readyWindow.contentView?.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        readyWindow.contentView?.layoutSubtreeIfNeeded()
        let readyLabels = controlLabels(in: readyWindow.contentView ?? NSView())
        XCTAssertTrue(readyLabels.contains("Install and Relaunch"), "ready window offered \(readyLabels)")
        let relaunch = try XCTUnwrap(control(labeled: "Install and Relaunch", in: readyWindow.contentView ?? NSView()))
        XCTAssertTrue(relaunch.isEnabled)

        let preferences = PreferencesStore(storage: InMemoryStorage())
        preferences.onboarding.completed = true
        let menu = StatusItemContextMenu.makeMenu(router: router, preferences: preferences)
        let item = try XCTUnwrap(menu.items.first { $0.title == "Install Update…" })
        XCTAssertTrue(item.isEnabled)
        XCTAssertNil(menu.items.first { $0.title == "Check for Updates…" })
        presented.removeAll()
        _ = item.target?.perform(item.action, with: item)
        XCTAssertEqual(presented, [.softwareUpdate])

        let power = PowerReadingStore(currentReading: .unavailable)
        let host = NSHostingView(rootView: SettingsRootView()
            .environmentObject(router)
            .environmentObject(preferences)
            .environmentObject(power)
            .environment(\.wattMotionSuppressed, true))
        host.layoutSubtreeIfNeeded()
        let size = host.fittingSize
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size),
                              styleMask: [.titled, .resizable], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.orderFront(nil)
        host.layoutSubtreeIfNeeded()
        RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.15))
        host.layoutSubtreeIfNeeded()
        defer { window.close() }
        let install = try XCTUnwrap(control(labeled: "Install Update", in: host),
                                    "settings controls: \(controlLabels(in: host))")
        XCTAssertTrue(install.isEnabled)
        XCTAssertNil(control(labeled: "Check for Updates Now", in: host))
    }

    func testEntryClearedAfterSuccessfulInstall() async throws {
        let harness = StaleUpdateHarness(currentBuild: 1)
        let bytes = Data("payload-2".utf8)
        try harness.publish(build: 2, bytes: bytes)
        guard case .success(.some("2")) = await harness.adapter.check() else { return XCTFail("offer") }
        let store = UpdateStore(storage: harness.defaults)
        XCTAssertTrue(store.accept(.checking, generation: store.generation))
        XCTAssertTrue(store.accept(.available(version: "2"), generation: store.generation))
        let router = AppRouter(updateService: harness.adapter, updates: store)
        router.configureUpdateInstallation(adapter: harness.adapter)
        XCTAssertTrue(router.startUpdateDownload(version: "2", generation: store.generation))
        for _ in 0..<40 {
            if case .staged = store.state { break }
            await Task.yield()
        }
        let receipt = try XCTUnwrap(router.readyReceipt)
        let presentation = try XCTUnwrap(router.beginReadyPresentation())
        XCTAssertTrue(router.chooseReadyUpdate(.installAndRelaunch, version: "2", generation: store.generation,
                                               receipt: receipt, presentation: presentation))
        for _ in 0..<40 {
            if case .completed = store.state { break }
            await Task.yield()
        }
        XCTAssertEqual(store.state, .completed(receipt))
        XCTAssertEqual(try harness.phases(), [.completed])
        XCTAssertNotEqual(try harness.persistedUpdate(), .staged(receipt))
        let reloaded = UpdateStore(storage: harness.defaults)
        XCTAssertEqual(reloaded.state, .completed(receipt))
        XCTAssertTrue(AppRouter(updateService: harness.adapter, updates: reloaded).canCheckForUpdates)

        // The installing process died after the bundle was replaced and before it
        // could clear the staged marker. The successor is already that build.
        let successor = StaleUpdateHarness(currentBuild: 2)
        successor.driver.installed = bytes
        let stuck = try successor.stage(build: 2, createdAt: successor.now, bytes: bytes,
                                        phase: .awaitingRelaunch, installed: true)
        let (next, nextStore) = successor.router()
        XCTAssertFalse(next.canCheckForUpdates)
        next.reconcilePersistedUpdate(adapter: successor.adapter, now: successor.now)
        XCTAssertTrue(next.canCheckForUpdates)
        XCTAssertEqual(nextStore.state, .idle)
        XCTAssertEqual(try successor.phases(), [.completed])
        XCTAssertEqual(try successor.persistedUpdate(), .idle)
        XCTAssertTrue(try successor.driver.stagingAbsent(receipt: stuck))
        let recovered = await successor.adapter.recover(receipt: stuck)
        guard case .success(.completed(let completed)) = recovered, completed == stuck else {
            return XCTFail("a relaunched build must not demote a finished install, got \(recovered)")
        }
        XCTAssertEqual(try successor.phases(), [.completed])
    }

    private func buttonTitles(in view: NSView) -> [String] { buttons(in: view).map(\.title) }

    private func buttons(in view: NSView) -> [NSButton] {
        var found: [NSButton] = []
        func walk(_ candidate: NSView) {
            if let button = candidate as? NSButton { found.append(button) }
            candidate.subviews.forEach(walk)
        }
        walk(view)
        return found
    }

    private func controlLabels(in view: NSView) -> [String] {
        var labels: [String] = []
        func walk(_ candidate: NSView) {
            if let button = candidate as? NSButton, !button.title.isEmpty { labels.append(button.title) }
            if let control = candidate as? NSControl, let label = control.accessibilityLabel(), !label.isEmpty {
                labels.append(label)
            }
            candidate.subviews.forEach(walk)
        }
        walk(view)
        return labels
    }

    private func control(labeled name: String, in view: NSView) -> NSControl? {
        if let button = view as? NSButton, button.title == name { return button }
        if let control = view as? NSControl, control.accessibilityLabel() == name { return control }
        for subview in view.subviews {
            if let match = control(labeled: name, in: subview) { return match }
        }
        return nil
    }
}

@MainActor
private final class SilentTransport: UpdateService {
    func check() async -> ServiceOutcome<String?> {
        await withCheckedContinuation { (_: CheckedContinuation<ServiceOutcome<String?>, Never>) in }
    }
    func download(version: String, receipt: OperationReceipt) async -> ServiceOutcome<UpdateState> { .failure(.timedOut) }
    func install(receipt: OperationReceipt) async -> ServiceOutcome<UpdateState> { .failure(.timedOut) }
    func recover(receipt: OperationReceipt) async -> ServiceOutcome<UpdateState> { .failure(.timedOut) }
    func cancel(receipt: OperationReceipt) async -> ServiceOutcome<UpdateState> { .failure(.timedOut) }
    func discard(receipt: OperationReceipt) async -> ServiceOutcome<OperationReceipt> { .failure(.timedOut) }
}
