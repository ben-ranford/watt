import XCTest
import WattHelperShared
@testable import WattHelperRuntime
import Darwin

final class HelperProtocolTests: XCTestCase {
    func testRequestRoundTripAndUnknownFieldsRejected() throws {
        let request = HelperRequest(command: .diagnosticCapture, generation: UUID())
        let data = try HelperWire.encode(request)
        XCTAssertEqual(try HelperWire.decodeRequest(data), request)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        object["executable"] = FixtureLocations.shell
        XCTAssertThrowsError(try HelperWire.decodeRequest(JSONSerialization.data(withJSONObject: object)))
        object.removeValue(forKey: "executable")
        object["version"] = 999
        XCTAssertThrowsError(try HelperWire.decodeRequest(JSONSerialization.data(withJSONObject: object)))
    }

    func testOversizedRequestsRejectedBeforeParsing() {
        XCTAssertThrowsError(try HelperWire.decodeRequest(Data(repeating: 32, count: HelperLimits.requestBytes + 1))) {
            XCTAssertEqual($0 as? HelperProtocolError, .oversized)
        }
    }

    func testReplyCorrelationAndNormalCaptureRejection() throws {
        let request = HelperRequest(command: .ping, generation: UUID())
        let reply = HelperReply(request: request, build: "test", daemonInstance: UUID(), status: .ready)
        let data = try HelperWire.encode(reply)
        XCTAssertEqual(try HelperWire.decodeReply(data, for: request), reply)
        XCTAssertThrowsError(try HelperWire.decodeReply(data, for: .init(command: .ping, generation: UUID())))
        let capture = HelperCapture(
            startedAt: Date(),
            duration: 1,
            stdout: Data(),
            stderr: Data(),
            termination: .init(exitStatus: 0, status: .completed, terminationConfirmed: true)
        )
        XCTAssertThrowsError(try HelperWire.encode(HelperReply(request: request, build: "test", daemonInstance: UUID(),
                                                               status: .sourceUnvalidated, capture: capture)))
    }

    func testMaximumDiagnosticCaptureFitsSerializedBudget() throws {
        let request = HelperRequest(command: .diagnosticCapture, generation: UUID())
        let capture = HelperCapture(
            startedAt: Date(),
            duration: 1,
            stdout: Data(repeating: 0, count: HelperLimits.captureBytes),
            stderr: Data(),
            termination: .init(exitStatus: 0, status: .completed, terminationConfirmed: true)
        )
        let reply = HelperReply(request: request, build: "test", daemonInstance: UUID(), status: .sourceUnvalidated, capture: capture)
        let data = try HelperWire.encode(reply)
        XCTAssertLessThan(data.count, HelperLimits.diagnosticReplyBytes)
        XCTAssertEqual(try HelperWire.decodeReply(data, for: request), reply)
        let oversized = HelperCapture(
            startedAt: Date(),
            duration: 1,
            stdout: capture.stdout,
            stderr: Data([1]),
            termination: .init(exitStatus: 0, status: .completed, terminationConfirmed: true)
        )
        XCTAssertThrowsError(try HelperWire.encode(HelperReply(request: request, build: "test", daemonInstance: UUID(),
                                                               status: .sourceUnvalidated, capture: oversized)))
    }

    func testPrepareUpdateRequiresReceipt() {
        XCTAssertFalse(HelperRequest(command: .prepareUpdate, generation: UUID()).isAdmitted)
        XCTAssertTrue(HelperRequest(command: .prepareUpdate, generation: UUID(), receipt: UUID()).isAdmitted)
        XCTAssertTrue(HelperRequest(command: .ping, generation: UUID()).isAdmitted)
        XCTAssertTrue(HelperRequest(command: .sample, generation: UUID()).isAdmitted)
        XCTAssertTrue(HelperRequest(command: .diagnosticCapture, generation: UUID()).isAdmitted)
    }

    func testSampleReplyCarriesCaptureWithinDiagnosticBudget() throws {
        let request = HelperRequest(command: .sample, generation: UUID())
        let capture = HelperCapture(
            startedAt: Date(),
            duration: 1.2,
            stdout: Data(repeating: 0x20, count: 80_000),
            stderr: Data(),
            termination: .init(exitStatus: 0, status: .completed, terminationConfirmed: true)
        )
        let reply = HelperReply(request: request, build: "test", daemonInstance: UUID(),
                                status: .sourceUnvalidated, capture: capture)
        let data = try HelperWire.encode(reply)
        XCTAssertGreaterThan(data.count, HelperLimits.replyBytes)
        XCTAssertLessThan(data.count, HelperLimits.diagnosticReplyBytes)
        XCTAssertEqual(try HelperWire.decodeReply(data, for: request), reply)
    }

    func testAppEnergyHasIndependentBoundedCaptureAndReplyBudget() throws {
        let energy = HelperRequest(command: .appEnergySample, generation: UUID())
        let components = HelperRequest(command: .sample, generation: UUID())
        let capture = HelperCapture(
            startedAt: Date(),
            duration: 5.2,
            stdout: Data(repeating: 0x20, count: HelperLimits.appEnergyCaptureBytes),
            stderr: .init(),
            termination: .init(exitStatus: 0, status: .completed, terminationConfirmed: true)
        )
        let reply = HelperReply(request: energy, build: "test", daemonInstance: UUID(), status: .sourceUnvalidated, capture: capture)
        let encoded = try HelperWire.encode(reply)
        XCTAssertGreaterThan(encoded.count, HelperLimits.diagnosticReplyBytes)
        XCTAssertLessThan(encoded.count, HelperLimits.appEnergyReplyBytes)
        XCTAssertEqual(try HelperWire.decodeReply(encoded, for: energy), reply)
        XCTAssertThrowsError(try HelperWire.encode(HelperReply(request: components, build: "test", daemonInstance: UUID(),
                                                               status: .sourceUnvalidated, capture: capture)))
        let oversized = HelperCapture(
            startedAt: capture.startedAt,
            duration: capture.duration,
            stdout: capture.stdout,
            stderr: Data([1]),
            termination: .init(exitStatus: 0, status: .completed, terminationConfirmed: true)
        )
        XCTAssertThrowsError(try HelperWire.encode(HelperReply(request: energy, build: "test", daemonInstance: UUID(),
                                                               status: .sourceUnvalidated, capture: oversized)))
    }

    func testFixedCommandMatchesLocalHelp() {
        XCTAssertEqual(FixedPowerSampler.executable, FixtureLocations.powerMetrics)
        XCTAssertEqual(FixedPowerSampler.arguments, ["-f", "plist", "-n", "1", "-i", "1000", "-s", "cpu_power,gpu_power"])
        XCTAssertEqual(FixedPowerSampler.appEnergyArguments, ["-f", "plist", "-a", "0", "-i", "5000", "-n", "1", "-s", "tasks", "--show-process-energy", "--show-process-coalition", "--show-responsible-pid"])
    }
}

private actor CountingCaptureRunner: HelperCaptureRunning {
    var count = 0
    func capture() async -> HelperCapture {
        count += 1
        try? await Task.sleep(for: .milliseconds(50))
        return .init(
            startedAt: Date(),
            duration: 0.05,
            stdout: Data(),
            stderr: Data(),
            termination: .init(exitStatus: 0, status: .completed, terminationConfirmed: true)
        )
    }
}

private actor CancellationCaptureRunner: HelperCaptureRunning {
    private(set) var starts = 0
    private(set) var cancellations = 0

    func capture() async -> HelperCapture {
        starts += 1
        do {
            try await Task.sleep(for: .seconds(30))
            return .init(
                startedAt: Date(),
                duration: 30,
                stdout: .init(),
                stderr: .init(),
                termination: .init(exitStatus: 0, status: .completed, terminationConfirmed: true)
            )
        } catch {
            cancellations += 1
            return .init(
                startedAt: Date(),
                duration: 0,
                stdout: .init(),
                stderr: .init(),
                termination: .init(exitStatus: nil, status: .cancelled, terminationConfirmed: true)
            )
        }
    }
}

final class HelperSamplerTests: XCTestCase, @unchecked Sendable {
    #if DEBUG
    func testLastEnergyWaiterCancelsSharedAcquisitionAndRetainsMinimumGap() async throws {
        let clock = HelperTestClock()
        let runner = CancellationCaptureRunner()
        let coordinator = HelperSamplerCoordinator(runner: CountingCaptureRunner(), energyRunner: runner, now: { clock.now() })
        let first = Task { await coordinator.capture(mode: .appEnergy) }
        let second = Task { await coordinator.capture(mode: .appEnergy) }
        defer { first.cancel(); second.cancel() }
        for _ in 0..<200 where await coordinator.activeEnergyWaiterCount != 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        let admitted = await coordinator.activeEnergyWaiterCount
        XCTAssertEqual(admitted, 2)
        first.cancel()
        for _ in 0..<200 where await coordinator.activeEnergyWaiterCount == 2 {
            try await Task.sleep(for: .milliseconds(5))
        }
        let remaining = await coordinator.activeEnergyWaiterCount
        let earlyCancellation = await runner.cancellations
        XCTAssertEqual(remaining, 1)
        XCTAssertEqual(earlyCancellation, 0)
        second.cancel()
        let firstResult = await first.value
        let secondResult = await second.value
        XCTAssertNil(firstResult)
        XCTAssertNil(secondResult)
        let starts = await runner.starts
        let cancellations = await runner.cancellations
        XCTAssertEqual(starts, 1)
        XCTAssertEqual(cancellations, 1)
        let skipped = await coordinator.capture()
        XCTAssertNil(skipped)
        clock.advance(3)
        let next = await coordinator.capture()
        XCTAssertNotNil(next)
    }
    #endif

    func testCancelledEnergyBeforeAdmissionDoesNotStartRunner() async {
        let runner = CountingCaptureRunner()
        let coordinator = HelperSamplerCoordinator(energyRunner: runner)
        let request = Task {
            while !Task.isCancelled { await Task.yield() }
            return await coordinator.capture(mode: .appEnergy)
        }
        request.cancel()
        let result = await request.value
        let starts = await runner.count
        XCTAssertNil(result)
        XCTAssertEqual(starts, 0)
    }

    func testConcurrentClientsShareAcquisitionAndNoQueuedSample() async {
        let runner = CountingCaptureRunner()
        let coordinator = HelperSamplerCoordinator(runner: runner, now: { 100 })
        async let a = coordinator.capture()
        async let b = coordinator.capture()
        let results = await (a, b)
        XCTAssertEqual(results.0?.acquisitionID, results.1?.acquisitionID)
        let count = await runner.count
        XCTAssertEqual(count, 1)
        let skipped = await coordinator.capture()
        XCTAssertNil(skipped)
        await coordinator.stop()
        let stopped = await coordinator.capture()
        XCTAssertNil(stopped)
    }

    func testDifferentModesDoNotShareOrBypassBudget() async {
        let clock = HelperTestClock()
        let componentRunner = CountingCaptureRunner()
        let appRunner = CountingCaptureRunner()
        let coordinator = HelperSamplerCoordinator(runner: componentRunner, energyRunner: appRunner, now: { clock.now() })
        let first = Task { await coordinator.capture() }
        while await componentRunner.count == 0 { await Task.yield() }
        let concurrent = await coordinator.capture(mode: .appEnergy)
        XCTAssertNil(concurrent)
        _ = await first.value
        let tooSoon = await coordinator.capture(mode: .appEnergy)
        XCTAssertNil(tooSoon)
        clock.advance(3)
        let energy = await coordinator.capture(mode: .appEnergy)
        XCTAssertNotNil(energy)
        let count = await appRunner.count
        XCTAssertEqual(count, 1)
        let blocked = await coordinator.capture()
        XCTAssertNil(blocked)
    }

    func testRealFixedChildIsBoundedAndReaped() async {
        let capture = await FixedPowerSampler().capture()
        XCTAssertTrue(capture.terminationConfirmed)
        XCTAssertLessThan(capture.duration, 4.5)
        XCTAssertLessThanOrEqual(capture.stdout.count + capture.stderr.count, HelperLimits.captureBytes)
        XCTAssertNotNil(capture.exitStatus)
        // This proves process plumbing only; an unprivileged host normally reports permission denied.
    }
}

private final class HelperTestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 100.0
    func now() -> Double { lock.withLock { value } }
    func advance(_ interval: Double) { lock.withLock { value += interval } }
}

private struct InterruptedCaptureRunner: HelperCaptureRunning {
    func capture() async -> HelperCapture {
        .init(
            startedAt: Date(),
            duration: 4,
            stdout: Data(),
            stderr: Data(),
            termination: .init(exitStatus: nil, status: .interrupted, terminationConfirmed: false)
        )
    }
}

extension HelperSamplerTests {
    func testStartSpacingSkipsMissedIntervalsWithoutCatchup() async {
        let clock = HelperTestClock()
        let runner = CountingCaptureRunner()
        let coordinator = HelperSamplerCoordinator(runner: runner, now: { clock.now() })
        let first = await coordinator.capture()
        XCTAssertNotNil(first)
        clock.advance(2.99)
        let early = await coordinator.capture()
        XCTAssertNil(early)
        clock.advance(0.02)
        let next = await coordinator.capture()
        XCTAssertNotNil(next)
        clock.advance(100)
        let late = await coordinator.capture()
        XCTAssertNotNil(late)
        let burst = await coordinator.capture()
        XCTAssertNil(burst)
        let count = await runner.count
        XCTAssertEqual(count, 3)
    }

    func testUnprovenTerminationClosesAdmission() async {
        let coordinator = HelperSamplerCoordinator(runner: InterruptedCaptureRunner())
        let first = await coordinator.capture()
        XCTAssertEqual(first?.status, .interrupted)
        let subsequent = await coordinator.capture()
        XCTAssertNil(subsequent)
    }

    func testCancelledCaptureDoesNotLeaveOwnedChild() async {
        let task = Task { await FixedPowerSampler().capture() }
        task.cancel()
        let capture = await task.value
        XCTAssertTrue(capture.terminationConfirmed)
        XCTAssertLessThan(capture.duration, 4.5)
    }
}

private actor RecoveringFixtureRunner: HelperCaptureRunning {
    private var first = true
    func capture() async -> HelperCapture {
        let fixture: FixedPowerSampler.TestFixture = first ? .overflowingStreams : .successful
        first = false
        return await FixedPowerSampler.captureFixture(fixture)
    }
}

extension HelperSamplerTests {
    func testIgnoringTERMChildTimesOutIsKilledAndReaped() async throws {
        let capture = await FixedPowerSampler.captureFixture(.ignoresTermination)
        XCTAssertEqual(capture.status, .timedOut)
        XCTAssertEqual(capture.exitStatus, 128 + SIGKILL)
        XCTAssertTrue(capture.terminationConfirmed)
        XCTAssertGreaterThanOrEqual(capture.duration, 3.5)
        XCTAssertLessThan(capture.duration, 4.5)
        try assertFixtureReaped(capture)
    }

    func testBothPipesOverflowWithinCombinedCapAndRecoveryIsAllowed() async {
        let clock = HelperTestClock()
        let coordinator = HelperSamplerCoordinator(runner: RecoveringFixtureRunner(), now: { clock.now() })
        let first = await coordinator.capture()
        XCTAssertEqual(first?.status, .outputLimit)
        XCTAssertEqual(first?.terminationConfirmed, true)
        XCTAssertGreaterThan(first?.stdout.count ?? 0, 0)
        XCTAssertGreaterThan(first?.stderr.count ?? 0, 0)
        XCTAssertEqual((first?.stdout.count ?? 0) + (first?.stderr.count ?? 0), HelperLimits.captureBytes)
        XCTAssertLessThan(first?.duration ?? 99, 4.5)
        clock.advance(3)
        let second = await coordinator.capture()
        XCTAssertEqual(second?.status, .completed)
        XCTAssertEqual(second?.exitStatus, 0)
        XCTAssertEqual(second?.terminationConfirmed, true)
        XCTAssertEqual(second?.stdout, Data("fixture complete".utf8))
    }

    func testCancellationDuringLiveChildEscalatesToKILLAndReaps() async throws {
        let task = Task { await FixedPowerSampler.captureFixture(.ignoresTermination) }
        try await Task.sleep(for: .milliseconds(150))
        task.cancel()
        let capture = await task.value
        XCTAssertEqual(capture.status, .cancelled)
        XCTAssertEqual(capture.exitStatus, 128 + SIGKILL)
        XCTAssertTrue(capture.terminationConfirmed)
        XCTAssertLessThan(capture.duration, 2)
        try assertFixtureReaped(capture)
    }

    private func assertFixtureReaped(_ capture: HelperCapture) throws {
        let text = try XCTUnwrap(String(data: capture.stdout, encoding: .utf8))
        let pid = try XCTUnwrap(Int32(text.trimmingCharacters(in: .whitespacesAndNewlines)))
        var status: Int32 = 0
        XCTAssertEqual(waitpid(pid, &status, WNOHANG), -1)
        XCTAssertEqual(errno, ECHILD, "Runner must have reaped its owned fixture process")
    }
}
