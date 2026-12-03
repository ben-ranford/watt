import AppKit
import XCTest
@testable import Watt

/// Relaunch sequencing and menu bar item ownership. Fakes stand in for the
/// predecessor process and for NSStatusItem, so the tests do not touch a menu bar.
@MainActor
final class StatusItemRelaunchTests: XCTestCase {
    func testGateWaitsUntilLaunchHasFinishedAndThePredecessorHasExited() {
        XCTAssertEqual(
            StatusItemLaunchGate.action(launchFinished: false, predecessorPID: nil, predecessorIsRunning: false),
            .wait)
        XCTAssertEqual(
            StatusItemLaunchGate.action(launchFinished: false, predecessorPID: 42, predecessorIsRunning: false),
            .wait)
        XCTAssertEqual(
            StatusItemLaunchGate.action(launchFinished: true, predecessorPID: 42, predecessorIsRunning: true),
            .wait)
        XCTAssertEqual(
            StatusItemLaunchGate.action(launchFinished: true, predecessorPID: 42, predecessorIsRunning: false),
            .create)
        XCTAssertEqual(
            StatusItemLaunchGate.action(launchFinished: true, predecessorPID: nil, predecessorIsRunning: false),
            .create)
        XCTAssertEqual(
            StatusItemLaunchGate.action(launchFinished: true, predecessorPID: 1, predecessorIsRunning: true),
            .create, "pid 1 is not a handover predecessor")
    }

    func testStatusItemIsNotCreatedBeforeLaunchFinishes() async {
        let probe = LaunchProbe()
        await StatusItemLaunchSequence.run(
            launchFinished: false,
            predecessorPID: nil,
            maxPauses: 3,
            isRunning: { _ in
                probe.probed = true
                return false
            },
            pause: { probe.pauses += 1 },
            install: { probe.installs += 1 })
        XCTAssertEqual(probe.installs, 0)
        XCTAssertEqual(probe.pauses, 0)
        XCTAssertFalse(probe.probed)
    }

    func testRelaunchCreatesTheStatusItemOnlyAfterThePredecessorExits() async {
        let processes = FakeProcessTable(running: [4242])
        let owner = StatusItemOwner<FakeMenuBarItem>()
        let probe = LaunchProbe()
        await StatusItemLaunchSequence.run(
            launchFinished: true,
            predecessorPID: 4242,
            maxPauses: 5,
            isRunning: { processes.isRunning($0) },
            pause: {
                XCTAssertFalse(owner.retainsItem, "the item must not exist while the predecessor is running")
                probe.pauses += 1
                if probe.pauses == 2 { processes.running.remove(4242) }
            },
            install: {
                probe.installedWhileRunning = processes.running.contains(4242)
                let item = FakeMenuBarItem(identity: 7)
                item.isVisible = false
                item.autosaveName = "hidden"
                owner.claim(item)
                probe.installs += 1
            })
        XCTAssertFalse(probe.installedWhileRunning)
        XCTAssertEqual(probe.pauses, 2)
        XCTAssertEqual(probe.installs, 1)
        let kept = owner.item
        XCTAssertTrue(owner.retainsItem)
        XCTAssertEqual(kept?.identity, 7)
        XCTAssertEqual(kept?.isVisible, true)
        XCTAssertNil(kept?.autosaveName)
        let replacement = FakeMenuBarItem(identity: 8)
        replacement.isVisible = false
        replacement.autosaveName = "other"
        owner.claim(replacement)
        XCTAssertTrue(owner.item === kept)
        XCTAssertEqual(owner.item?.identity, 7, "a second claim must not replace the item this process already owns")
        XCTAssertFalse(replacement.isVisible)
        XCTAssertEqual(replacement.autosaveName, "other")
    }

    func testStatusItemStaysRetainedVisibleAndWithoutAnAutosaveName() {
        let owner = StatusItemOwner<FakeMenuBarItem>()
        let item = FakeMenuBarItem(identity: 1)
        item.isVisible = false
        item.autosaveName = "WattStatusItem"
        owner.claim(item)
        XCTAssertTrue(owner.item === item)
        XCTAssertTrue(owner.retainsItem)
        XCTAssertTrue(item.isVisible)
        XCTAssertNil(item.autosaveName)
        item.isVisible = false
        item.autosaveName = "hidden"
        StatusItemPresentation.show(item)
        XCTAssertTrue(item.isVisible)
        XCTAssertNil(item.autosaveName)
        XCTAssertTrue(owner.retainsItem, "showing the item again does not drop the owner's reference")
        owner.release()
        XCTAssertNil(owner.item)
        XCTAssertFalse(owner.retainsItem)
    }

    func testOverlappedPredecessorIsNotGivenAStatusItemWhenTheWaitRunsOut() async {
        let probe = LaunchProbe()
        await StatusItemLaunchSequence.run(
            launchFinished: true,
            predecessorPID: 90,
            maxPauses: 3,
            isRunning: { pid in
                XCTAssertEqual(pid, 90)
                return true
            },
            pause: {
                probe.pauses += 1
                XCTAssertEqual(probe.installs, 0)
            },
            install: { probe.installs += 1 })
        XCTAssertEqual(probe.pauses, 3)
        XCTAssertEqual(probe.installs, 0)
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
    }

    func testDelegateWaitsForThePredecessorThenKeepsAVisibleItem() async {
        let delegate = WattApplicationDelegate()
        let processes = FakeProcessTable(running: [5150])
        let owner = StatusItemOwner<FakeMenuBarItem>()
        let probe = LaunchProbe()
        await delegate.installStatusItemAfterLaunch(
            predecessorPID: 5150,
            maxPauses: 4,
            isRunning: { processes.isRunning($0) },
            pause: {
                probe.pauses += 1
                XCTAssertFalse(owner.retainsItem)
                processes.running.remove(5150)
            },
            install: {
                probe.installedWhileRunning = processes.running.contains(5150)
                let item = FakeMenuBarItem(identity: 3)
                item.isVisible = false
                item.autosaveName = "restored-hidden"
                owner.claim(item)
                probe.installs += 1
            })
        XCTAssertEqual(probe.pauses, 1)
        XCTAssertEqual(probe.installs, 1)
        XCTAssertFalse(probe.installedWhileRunning)
        XCTAssertTrue(owner.retainsItem)
        XCTAssertEqual(owner.item?.isVisible, true)
        XCTAssertNil(owner.item?.autosaveName)
        XCTAssertEqual(owner.item?.identity, 3)
    }

    func testHandoffNamesThePredecessorAndTheChildTreatsItAsARealLaunch() {
        let configuration = ManagedCopyPolicy.launchConfiguration(predecessorPID: 5150)
        XCTAssertEqual(configuration.arguments, ["--watt-predecessor-pid", "5150"])
        XCTAssertTrue(configuration.createsNewApplicationInstance)
        XCTAssertFalse(configuration.activates)
        let arguments = ["Watt"] + configuration.arguments
        XCTAssertEqual(RelaunchPredecessor.pid(in: arguments, currentPID: 6000), 5150)
        XCTAssertNil(RelaunchPredecessor.pid(in: arguments, currentPID: 5150), "a process does not wait for itself")
        XCTAssertFalse(LaunchMode.isHarness(arguments), "a handover must keep the production status item")
        XCTAssertEqual(
            StatusItemLaunchGate.action(launchFinished: true, predecessorPID: 5150, predecessorIsRunning: true),
            .wait)
        XCTAssertEqual(
            StatusItemLaunchGate.action(launchFinished: true, predecessorPID: 5150, predecessorIsRunning: false),
            .create)

        XCTAssertEqual(RelaunchPredecessor.launchArguments(pid: 0), [])
        XCTAssertEqual(RelaunchPredecessor.launchArguments(pid: 1), [])
        XCTAssertNil(RelaunchPredecessor.pid(in: ["Watt", "--watt-predecessor-pid", "1"], currentPID: 9))
        XCTAssertNil(RelaunchPredecessor.pid(in: ["Watt", "--watt-predecessor-pid", "0"], currentPID: 9))
        XCTAssertNil(RelaunchPredecessor.pid(in: ["Watt", "--watt-predecessor-pid", "05150"], currentPID: 9))
        XCTAssertNil(RelaunchPredecessor.pid(in: ["Watt", "--watt-predecessor-pid"], currentPID: 9))
        XCTAssertNil(RelaunchPredecessor.pid(in: ["Watt"], currentPID: 9))
        XCTAssertFalse(LaunchMode.isHarness(["Watt"]))
        XCTAssertFalse(LaunchMode.isHarness(["Watt", "--watt-update-handshake"]))
        XCTAssertTrue(LaunchMode.isHarness(["Watt", "--watt-fixture", "J1.1/base"]))
        XCTAssertTrue(LaunchMode.isHarness(["Watt", "--watt-predecessor-pid", "5150", "--watt-fixture", "J1.1/base"]))
    }

    func testFinishedLaunchInstallsThroughThePredecessorWait() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        let app = try String(contentsOf: root.appendingPathComponent("App/WattApp.swift"), encoding: .utf8)
        let finish = try XCTUnwrap(app.range(of: "func applicationDidFinishLaunching"))
        let next = app.range(of: "\n    func ", range: finish.upperBound..<app.endIndex)
        let body = app[finish.lowerBound..<(next?.lowerBound ?? app.endIndex)]
        XCTAssertNotNil(body.range(of: "installStatusItemAfterLaunch"))
        XCTAssertNotNil(body.range(of: "RelaunchPredecessor.pid"))
        XCTAssertNil(body.range(of: "asyncAfter"), "the item is not armed on a fixed delay from didFinishLaunching")
        let composition = try String(contentsOf: root.appendingPathComponent("Services/ProductionUpdateComposition.swift"), encoding: .utf8)
        XCTAssertNotNil(composition.range(of: "launchConfiguration(predecessorPID: getpid())"))
    }
}

@MainActor
private final class LaunchProbe {
    var installs = 0
    var pauses = 0
    var probed = false
    var installedWhileRunning = false
}

@MainActor
private final class FakeProcessTable {
    var running: Set<Int32>
    init(running: Set<Int32>) { self.running = running }
    func isRunning(_ pid: Int32) -> Bool { running.contains(pid) }
}

@MainActor
private final class FakeMenuBarItem: StatusItemPresenting {
    var isVisible = false
    var autosaveName: String?
    let identity: Int
    init(identity: Int) { self.identity = identity }
    func clearAutosaveName() { autosaveName = nil }
}
