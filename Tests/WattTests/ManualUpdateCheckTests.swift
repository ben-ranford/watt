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
