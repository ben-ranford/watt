import AppKit
import Foundation
import XCTest
#if SWIFT_PACKAGE
import WattHelperShared
@testable import WattHelperRuntime
#endif
@testable import Watt

final class LowPowerModeWireTests: XCTestCase, @unchecked Sendable {
    func testWriteRequiresBooleanAndRejectsOtherFields() throws {
        for enabled in [true, false] {
            let request = HelperRequest(command: .setLowPowerMode, generation: UUID(), lowPowerModeEnabled: enabled)
            let data = try HelperWire.encode(request)
            XCTAssertEqual(try HelperWire.decodeRequest(data), request)
            var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
            for value: Any in [1, 0, "true", NSNull(), ["value": true], [true]] {
                object["lowPowerModeEnabled"] = value
                XCTAssertThrowsError(try HelperWire.decodeRequest(JSONSerialization.data(withJSONObject: object)))
            }
            object["lowPowerModeEnabled"] = nil
            XCTAssertThrowsError(try HelperWire.decodeRequest(JSONSerialization.data(withJSONObject: object)))
            object["lowPowerModeEnabled"] = enabled
            for field in ["executable", "arguments", "receipt"] {
                object[field] = NSNull()
                XCTAssertThrowsError(try HelperWire.decodeRequest(JSONSerialization.data(withJSONObject: object)))
                object[field] = nil
            }
            object["command"] = "ping"
            XCTAssertThrowsError(try HelperWire.decodeRequest(JSONSerialization.data(withJSONObject: object)))
        }
    }

    func testFixedInvocationForBothBooleansUsesOnlyInjectedRunner() async {
        for enabled in [true, false] {
            let setter = FixedLowPowerModeSetter { executable, arguments in
                XCTAssertEqual(executable, "/usr/bin/pmset")
                XCTAssertEqual(arguments, ["-a", "lowpowermode", enabled ? "1" : "0"])
                return fixtureCapture()
            }
            let result = await setter.setEnabled(enabled)
            XCTAssertEqual(result.exitStatus, 0)
        }
    }
}

private func fixtureCapture(status: HelperCaptureStatus = .completed, exit: Int32? = 0, reaped: Bool = true) -> HelperCapture {
    .init(startedAt: Date(), duration: 0, stdout: Data(), stderr: Data(),
          exitStatus: exit, status: status, terminationConfirmed: reaped)
}

private actor HeldSetter: LowPowerModeSetting {
    let entered: XCTestExpectation
    let cancelled: XCTestExpectation
    private var finish: CheckedContinuation<HelperCapture, Never>?

    init(entered: XCTestExpectation, cancelled: XCTestExpectation) {
        self.entered = entered
        self.cancelled = cancelled
    }

    func setEnabled(_ enabled: Bool) async -> HelperCapture {
        await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                finish = continuation
                entered.fulfill()
            }
        } onCancel: {
            cancelled.fulfill()
        }
    }

    func exit() {
        finish?.resume(returning: fixtureCapture(status: .cancelled, exit: 137))
        finish = nil
    }
}

private final class ModeTestFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.withLock { value } }
    func set() { lock.withLock { value = true } }
}

private struct StubSetter: LowPowerModeSetting {
    let capture: HelperCapture
    func setEnabled(_ enabled: Bool) async -> HelperCapture { capture }
}

final class LowPowerModeMutationTests: XCTestCase, @unchecked Sendable {
    func testUpdateClosesAdmissionAndWaitsForCancellationToReapChild() async {
        let entered = expectation(description: "First client started the setter")
        let cancelled = expectation(description: "Maintenance cancelled the running setter")
        let stoppedEarly = expectation(description: "Update returned before the child exited")
        stoppedEarly.isInverted = true
        let exitStarted = ModeTestFlag()
        let runner = HeldSetter(entered: entered, cancelled: cancelled)
        let mutation = LowPowerModeMutation(setter: runner)
        let write = Task { await mutation.setEnabled(true) }
        await fulfillment(of: [entered], timeout: 2)
        let overlapping = await mutation.setEnabled(false)
        XCTAssertEqual(overlapping, .busy)
        let update = Task {
            let reaped = await mutation.stop()
            if !exitStarted.isSet { stoppedEarly.fulfill() }
            return reaped
        }
        await fulfillment(of: [cancelled], timeout: 2)
        await fulfillment(of: [stoppedEarly], timeout: 0.05)
        let lateWrite = await mutation.setEnabled(false)
        XCTAssertEqual(lateWrite, .unavailable)
        // A second stop can only finish once the same fake child exits.
        let secondUpdate = Task { await mutation.stop() }
        exitStarted.set()
        await runner.exit()
        let status = await write.value
        let firstReaped = await update.value
        let secondReaped = await secondUpdate.value
        XCTAssertEqual(status, .unavailable)
        XCTAssertTrue(firstReaped)
        XCTAssertTrue(secondReaped)
    }

    func testCallerCancellationWaitsForExitAndLeavesNextRequestEligible() async {
        let entered = expectation(description: "Setter started")
        let cancelled = expectation(description: "Running setter observed request cancellation")
        let runner = HeldSetter(entered: entered, cancelled: cancelled)
        let mutation = LowPowerModeMutation(setter: runner)
        let first = Task { await mutation.setEnabled(true) }
        await fulfillment(of: [entered], timeout: 2)
        first.cancel()
        await fulfillment(of: [cancelled], timeout: 2)
        let whileExiting = await mutation.setEnabled(false)
        XCTAssertEqual(whileExiting, .busy)
        await runner.exit()
        let cancelledStatus = await first.value
        let capability = await mutation.capability
        XCTAssertEqual(cancelledStatus, .unavailable)
        XCTAssertEqual(capability, .ready)
    }

    func testTimeoutNonzeroExitAndUnprovenTerminationNeverConfirm() async {
        for capture in [
            fixtureCapture(status: .timedOut, exit: 137),
            fixtureCapture(exit: 1),
            fixtureCapture(status: .interrupted, exit: nil, reaped: false)
        ] {
            let coordinator = LowPowerModeMutation(setter: StubSetter(capture: capture))
            let result = await coordinator.setEnabled(true)
            let safeToUpdate = await coordinator.stop()
            XCTAssertEqual(result, .unavailable)
            XCTAssertEqual(safeToUpdate, capture.terminationConfirmed)
        }
    }
}

@MainActor
private final class FakeModeHelper: LowPowerModeHelping {
    var available = true
    var succeeds = true
    private(set) var writes: [Bool] = []

    func probe() async -> Bool { available }
    func setEnabled(_ enabled: Bool) async -> Bool {
        writes.append(enabled)
        return succeeds
    }
}

private actor ModeReads {
    private var samples: [LowPowerModeSnapshot]

    init(_ samples: [LowPowerModeSnapshot]) { self.samples = samples }

    func next() -> LowPowerModeSnapshot {
        guard let next = samples.first else { return .unknown }
        samples.removeFirst()
        return next
    }
}

private actor DelayedModeRead {
    let entered: XCTestExpectation
    let current: LowPowerModeSnapshot
    private var first = true
    private var oldReply: CheckedContinuation<LowPowerModeSnapshot, Never>?

    init(entered: XCTestExpectation, current: LowPowerModeSnapshot) {
        self.entered = entered
        self.current = current
    }

    func read() async -> LowPowerModeSnapshot {
        guard first else { return current }
        first = false
        return await withCheckedContinuation { continuation in
            oldReply = continuation
            entered.fulfill()
        }
    }

    func deliverOldValue(_ sample: LowPowerModeSnapshot) {
        oldReply?.resume(returning: sample)
        oldReply = nil
    }
}

@MainActor
final class LowPowerModeTests: XCTestCase {
    private func snapshot(_ output: String?, source: PowerModeSource = .ac,
                          battery: String = "0", ac: String = "0", capabilities: String = " lowpowermode") -> LowPowerModeSnapshot {
        SystemLowPowerMode.parse(active: output,
                                 custom: "Battery Power:\n powermode \(battery)\nAC Power:\n powermode \(ac)",
                                 capabilities: "Capabilities for \(source.rawValue):\n\(capabilities)",
                                 source: source)
    }

    func testStrictActiveModesAndCapabilityFromOnlyTheActiveSource() {
        XCTAssertEqual(snapshot(" powermode 0").active, .automatic)
        XCTAssertEqual(snapshot(" powermode 1").active, .low)
        XCTAssertEqual(snapshot(" powermode 2").active, .high)
        XCTAssertEqual(snapshot(" lowpowermode 0").active, .automatic)
        XCTAssertEqual(snapshot(" lowpowermode 1").active, .low)
        XCTAssertEqual(snapshot(" powermode 2\n lowpowermode 0").active, .high)
        for malformed in ["powermode 01", "powermode 3", "powermode", "lowpowermode 2", "powermode 1 extra",
                          "powermode 1\nlowpowermode 0", "powermode 1\npowermode 1", "muchlowpowermode 1"] {
            XCTAssertNil(snapshot(malformed).active, malformed)
        }
        XCTAssertEqual(snapshot("powermode 0", capabilities: " displaysleep").supportsLowOnActiveSource, false)
        XCTAssertNil(snapshot("powermode 0", capabilities: " lowpowermode 0").supportsLowOnActiveSource)
        let wrongCapabilitySource = SystemLowPowerMode.parse(active: "powermode 0",
            custom: "Battery Power:\n powermode 0\nAC Power:\n powermode 0",
            capabilities: "Capabilities for AC Power:\n lowpowermode", source: .battery)
        XCTAssertNil(wrongCapabilitySource.supportsLowOnActiveSource)
        XCTAssertFalse(wrongCapabilitySource.canWrite)
    }

    func testReadbackRequiresBothPersistedProfilesAndActiveSource() {
        XCTAssertTrue(snapshot("powermode 1", battery: "1", ac: "1").confirms(true))
        XCTAssertFalse(snapshot("powermode 1", battery: "0", ac: "1").confirms(true))
        XCTAssertFalse(snapshot("powermode 1", source: .battery, battery: "0", ac: "1").confirms(true))
        XCTAssertFalse(snapshot("powermode 2", battery: "2", ac: "2").confirms(false))
        XCTAssertTrue(snapshot("powermode 0", source: .battery).confirms(false))
        XCTAssertFalse(snapshot("powermode 0", battery: "?", ac: "0").canWrite)
    }

    func testWriteWithPartialReadbackFailsAndRetryRepeatsIntentAfterFreshRead() async {
        let off = snapshot("powermode 0")
        let partial = snapshot("powermode 1", battery: "0", ac: "1")
        let on = snapshot("powermode 1", source: .battery, battery: "1", ac: "1")
        let reads = ModeReads([off, off, partial, partial, on])
        let model = LowPowerModeModel(read: { await reads.next() })
        let helper = FakeModeHelper()
        model.attachHelper(helper)
        await model.refresh()?.value
        XCTAssertEqual(model.presentation.control, .ready)
        await model.toggle()
        XCTAssertEqual(model.presentation.control, .failed(true))
        XCTAssertEqual(model.presentation.active, .low, "Active source can change even when the all-source write failed verification")
        await model.retry()
        XCTAssertEqual(helper.writes, [true, true])
        XCTAssertEqual(model.presentation.control, .ready)
        XCTAssertEqual(model.presentation.active, .low)
    }

    func testMissingAndDisabledHelpersDoNotMaskConfirmedActiveModeOrWrite() async {
        let on = snapshot("lowpowermode 1", source: .battery, battery: "1", ac: "1")
        let model = LowPowerModeModel(read: { on })
        await model.refresh()?.value
        XCTAssertEqual(model.presentation.active, .low)
        XCTAssertEqual(model.presentation.control, .helperRequired)
        model.showHelperSetup()
        XCTAssertTrue(model.presentation.showsSetup)
        let disabled = FakeModeHelper()
        disabled.available = false
        model.attachHelper(disabled)
        await model.refresh()?.value
        await model.toggle()
        XCTAssertEqual(model.presentation.control, .helperRequired)
        XCTAssertEqual(disabled.writes, [])
    }

    func testNativeMenuStartsWithConfirmedCheckmarkAndRetainsCommands() async throws {
        let on = snapshot("powermode 1", battery: "1", ac: "1")
        let model = LowPowerModeModel(read: { on })
        model.attachHelper(FakeModeHelper())
        await model.refresh()?.value
        let router = AppRouter()
        router.lowPowerMode = model
        let preferences = PreferencesStore(storage: InMemoryStorage())
        let menu = StatusItemContextMenu.makeMenu(router: router, preferences: preferences)
        defer { StatusItemContextMenu.endPresentation(menu) }
        let first = try XCTUnwrap(menu.items.first)
        XCTAssertEqual(first.title, "Low Power Mode")
        XCTAssertEqual(first.state, .on)
        XCTAssertTrue(first.isEnabled)
        for retained in ["Show in Menu Bar", "Open Watt?", "Settings…", "About Watt?", "Check for Updates…", "Quit Watt?"] {
            XCTAssertTrue(menu.items.contains { $0.title == retained })
        }
        await model.refresh()?.value
    }

    func testUnavailableComponentsReplaceOldReadingsInInlineSetup() {
        let reading = PowerReading(mode: .charging, watts: 42.1, batteryPercentage: 64,
                                   components: [.init(name: "CPU", watts: 9.8)], batteryState: .charging,
                                   capabilities: .init(battery: .available, charger: .available,
                                                       systemDraw: .available, components: .available),
                                   source: .fixture, chargerWatts: 65, systemWatts: 22.9)
        let panel = StatusPanelModel(reading: reading, componentReadingsEnabled: false,
                                     componentReadingsUnavailable: "Helper not installed")
        XCTAssertTrue(panel.showsComponentSection)
        XCTAssertTrue(panel.components.isEmpty)
        XCTAssertEqual(panel.accessibilityRows.last?.spokenValue, "Unavailable, Helper not installed")
        XCTAssertTrue(panel.accessibilityRows.contains { $0.label == "Charger input" && $0.value == "65.0 W" })
    }

    func testExternalSourceSwitchDiscardsDelayedOldReply() async {
        let entered = expectation(description: "First observation awaiting old source")
        let on = snapshot("powermode 1", source: .ac, battery: "0", ac: "1")
        let off = snapshot("powermode 0", source: .battery, battery: "0", ac: "1")
        let reads = DelayedModeRead(entered: entered, current: off)
        let model = LowPowerModeModel(read: { await reads.read() })
        let old = model.refresh()
        await fulfillment(of: [entered], timeout: 2)
        model.attachHelper(FakeModeHelper())
        await model.refresh()?.value
        await reads.deliverOldValue(on)
        await old?.value
        XCTAssertEqual(model.presentation.active, .automatic)
        XCTAssertEqual(model.presentation.control, .ready)
    }
}
