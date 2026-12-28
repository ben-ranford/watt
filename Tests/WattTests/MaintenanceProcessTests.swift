import Foundation
import XCTest
import Security
@testable import Watt
#if SWIFT_PACKAGE
@testable import WattMaintenanceShared
#endif

@MainActor
final class MaintenanceProcessTests: XCTestCase {
    func testRealChildIdentityAndExitWitnessRejectPIDReuseClaims() async throws {
        let child = Process()
        child.executableURL = URL(fileURLWithPath: FixtureLocations.sleep)
        child.arguments = ["20"]
        try child.run()
        defer { if child.isRunning { child.terminate(); child.waitUntilExit() } }
        let witness = try MaintenanceProcessWitness.observeLive(pid: child.processIdentifier)
        let observed = witness.identity
        XCTAssertTrue(try MaintenanceProcessWitness.matches(observed))
        XCTAssertFalse(try witness.hasExited())
        let timedOut = try await witness.waitForExit(timeout: 0.01)
        XCTAssertFalse(timedOut)
        let forged = MaintenanceProcessIdentity(pid: observed.pid, uid: observed.uid,
            startedAtMicroseconds: observed.startedAtMicroseconds + 1, codeDirectoryHash: observed.codeDirectoryHash)
        XCTAssertFalse(try MaintenanceProcessWitness.matches(forged))
        // Exit during the actual wait, rather than only testing an already-dead child.
        let terminate = Task { @MainActor in
            try await Task.sleep(for: .milliseconds(50))
            if child.isRunning { child.terminate() }
        }
        defer { terminate.cancel() }
        let exitedWithinLimit = try await witness.waitForExit(timeout: 2)
        XCTAssertTrue(exitedWithinLimit)
        child.waitUntilExit()
        XCTAssertTrue(try witness.hasExited())
        let alreadyExited = try await witness.waitForExit(timeout: 2)
        XCTAssertTrue(alreadyExited)
    }

    nonisolated func testProductionMaintenancePollingUsesLeewayAndAbsoluteCap() async throws {
        let start = ContinuousClock.now
        var time = start
        var polls = 0
        var pauses = 0
        let exited = try await MaintenanceProcessWitness.waitForExit(
            timeout: 60,
            hasExited: { polls += 1; return false },
            now: { time },
            pause: { wake, tolerance in
                if pauses == 0 {
                    XCTAssertEqual(time.duration(to: wake), .milliseconds(250))
                    XCTAssertEqual(tolerance, .milliseconds(25))
                }
                XCTAssertLessThanOrEqual(wake.advanced(by: tolerance),
                                         start.advanced(by: .seconds(60)))
                pauses += 1
                time = wake.advanced(by: tolerance)
            })
        XCTAssertFalse(exited)
        XCTAssertEqual(start.duration(to: time), .seconds(60))
        XCTAssertEqual(pauses, 219)
        XCTAssertEqual(polls, pauses + 1) // Includes final exit proof.
        print("Maintenance wait: \(pauses) bounded pauses with full leeway, 60-second elapsed cap")
    }

    nonisolated func testMaintenanceWaitAlreadyExitedAndCancellation() async throws {
        let start = ContinuousClock.now
        var polls = 0
        let alreadyExited = try await MaintenanceProcessWitness.waitForExit(
            timeout: 60, hasExited: { polls += 1; return true }, now: { start },
            pause: { _, _ in XCTFail("An already-exited process should not sleep") })
        XCTAssertTrue(alreadyExited)
        XCTAssertEqual(polls, 1)

        let waiting = Task {
            try await MaintenanceProcessWitness.waitForExit(
                timeout: 60, hasExited: { false }, now: { start },
                pause: { _, _ in FixtureCallbacks.cancelCurrentTask() })
        }
        do {
            _ = try await waiting.value
            XCTFail("Cancelled maintenance wait should throw")
        } catch is CancellationError {
            // No exit proof can be manufactured by cancellation.
        }
    }

    func testClosedReaderThrowsWithoutSIGPIPE() throws {
        let pipe = Pipe()
        try pipe.fileHandleForReading.close()
        XCTAssertThrowsError(try MaintenanceChannel.write(Data("request".utf8), to: pipe.fileHandleForWriting.fileDescriptor))
    }

    func testFramingRoundTripAndTruncationRefusal() throws {
        let pipe = Pipe()
        let payload = Data("exact receipt".utf8)
        try MaintenanceChannel.write(payload, to: pipe.fileHandleForWriting.fileDescriptor)
        XCTAssertEqual(try MaintenanceChannel.read(from: pipe.fileHandleForReading.fileDescriptor), payload)
        try pipe.fileHandleForWriting.close()
        XCTAssertThrowsError(try MaintenanceChannel.read(from: pipe.fileHandleForReading.fileDescriptor, timeout: 0.1))
    }

    func testMalformedRequestAndOversizeRejectBeforeDispatch() throws {
        XCTAssertThrowsError(try MaintenanceRequest.decode(Data(repeating: 0, count: 8193)))
        XCTAssertThrowsError(try MaintenanceRequest.decode(Data("{}".utf8)))
        let pipe = Pipe()
        XCTAssertThrowsError(try MaintenanceChannel.write(Data(repeating: 0, count: 1_048_577),
            to: pipe.fileHandleForWriting.fileDescriptor))
        XCTAssertThrowsError(try MaintenanceChannel.read(from: pipe.fileHandleForReading.fileDescriptor, timeout: 0.01))
    }
    #if SWIFT_PACKAGE
    func testActualBundledCompanionAuthenticatesPrivatePipeWithoutEffects() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let executable = root.appendingPathComponent(".build/out/Products/Debug/WattMaintenance").resolvingSymlinksInPath()
        guard FileManager.default.fileExists(atPath: executable.path) else {
            throw XCTSkip("SPM companion binary is not available at this toolchain's output location")
        }
        var code: SecStaticCode?
        XCTAssertEqual(SecStaticCodeCreateWithPath(executable as CFURL, [], &code), errSecSuccess)
        var info: CFDictionary?
        XCTAssertEqual(SecCodeCopySigningInformation(try XCTUnwrap(code), SecCSFlags(rawValue: kSecCSSigningInformation), &info), errSecSuccess)
        let hash = try XCTUnwrap((info as? [String: Any])?[kSecCodeInfoUnique as String] as? Data)
        let id = UUID()
        let handoff = try MaintenanceHandoff(executable: executable, expectedCodeHash: hash, installationID: id, generation: 1)
        let parent = try MaintenanceProcessWitness.observe(pid: ProcessInfo.processInfo.processIdentifier)
        let request = try MaintenanceRequest(receipt: MaintenanceReceipt(createdAt: Date()), installationID: id,
            generation: 1, operation: .removeHelper, parent: parent)
        try handoff.authenticateCompanion(for: request)
    }
    #endif

}
