import Darwin
import Foundation
import XCTest
#if SWIFT_PACKAGE
import WattHelperShared
#else
@testable import Watt
#endif

/// Launches the embedded helper. That process is what the coverage run records
/// for the WattHelper target.
final class HelperDaemonHostTests: XCTestCase {
    func testHelperWithoutValidatedTrustExitsInsteadOfListening() throws {
        let url = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/WattHelper")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: url.path), "Helper is embedded only in the app host")
        let result = try launch(helperURL: url, environment: [:], timeout: 5)
        XCTAssertEqual(result.status, 78, result.stderr)
        XCTAssertTrue(result.stderr.contains("validated trust configuration required"), result.stderr)
    }

    private func pinnedRecord() throws -> (helperURL: URL, directory: URL, recordURL: URL) {
        let helperURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/WattHelper")
        let maintenanceURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/WattMaintenance")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: helperURL.path), "Helper is embedded only in the app host")
        let app = try XCTUnwrap(Bundle.main.executableURL)
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".watt-helper-host-" + UUID().uuidString)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let record = try ProtectedHelperRecord(
            installationID: UUID(),
            generation: 1,
            build: 1,
            appHashes: ExactCodeIdentity.allHashes(at: app, identifier: HelperIdentity.appIdentifier),
            helperHashes: ExactCodeIdentity.allHashes(at: helperURL, identifier: HelperIdentity.helperIdentifier),
            maintenanceHashes: ExactCodeIdentity.allHashes(at: maintenanceURL, identifier: HelperIdentity.appIdentifier + ".maintenance")
        )
        let recordURL = directory.appendingPathComponent("helper-trust.json")
        try JSONEncoder().encode(record).write(to: recordURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: recordURL.path)
        return (helperURL, directory, recordURL)
    }

    func testPinnedRecordAcceptsPingAndRefusesAnUnboundUpdate() throws {
        let fixture = try pinnedRecord()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let helperURL = fixture.helperURL
        let recordURL = fixture.recordURL
        let directory = fixture.directory

        let ping = HelperRequest(command: .ping, generation: UUID())
        let pingReply = try ask(ping, helperURL: helperURL, recordURL: recordURL, directory: directory)
        XCTAssertEqual(pingReply.status, .ready)
        XCTAssertNil(pingReply.capture)
        XCTAssertEqual(pingReply.build, HelperIdentity.build)
        XCTAssertEqual(pingReply.requestID, ping.id)

        let unbound = HelperRequest(command: .prepareUpdate, generation: UUID())
        let unboundReply = try ask(unbound, helperURL: helperURL, recordURL: recordURL, directory: directory)
        XCTAssertEqual(unboundReply.status, .unavailable)
        XCTAssertNil(unboundReply.capture)
        XCTAssertEqual(unboundReply.requestID, unbound.id)
    }

    func testSampleCarriesRawOutputAndAReceiptStopsTheSampler() throws {
        let fixture = try pinnedRecord()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let sample = HelperRequest(command: .sample, generation: UUID())
        let sampleReply = try ask(sample, helperURL: fixture.helperURL, recordURL: fixture.recordURL, directory: fixture.directory, timeout: 10)
        XCTAssertEqual(sampleReply.status, .sourceUnvalidated)
        XCTAssertEqual(sampleReply.command, .sample)
        let capture = try XCTUnwrap(sampleReply.capture)
        XCTAssertLessThanOrEqual(capture.stdout.count + capture.stderr.count, HelperLimits.captureBytes)
        XCTAssertTrue(capture.duration.isFinite)
        XCTAssertGreaterThanOrEqual(capture.duration, 0)

        let bound = HelperRequest(command: .prepareUpdate, generation: UUID(), receipt: UUID())
        let boundReply = try ask(bound, helperURL: fixture.helperURL, recordURL: fixture.recordURL, directory: fixture.directory)
        XCTAssertEqual(boundReply.status, .preparingUpdate)
        XCTAssertNil(boundReply.capture)
        XCTAssertEqual(boundReply.receipt, bound.receipt)

        let raw = try askRaw(Data("not-json".utf8), helperURL: fixture.helperURL, recordURL: fixture.recordURL, directory: fixture.directory)
        XCTAssertTrue(raw.isEmpty)
    }

    func testConcurrentSamplesShareOneCaptureAndAFifthIsRefused() throws {
        let fixture = try pinnedRecord()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let generation = UUID()
        let samples = (0..<5).map { _ in HelperRequest(command: .sample, generation: generation) }
        let followUp = HelperRequest(command: .sample, generation: generation)
        let sequence = HelperSequence(steps: [
            .init(requests: samples),
            .init(requests: [followUp]),
        ])
        let replies = try runSequence(sequence, fixture: fixture, timeout: 12)
        var admitted: [HelperReply] = []
        for (request, data) in zip(samples.prefix(4), replies.prefix(4)) {
            admitted.append(try HelperWire.decodeReply(data, for: request))
        }
        XCTAssertEqual(admitted.map(\.status), Array(repeating: .sourceUnvalidated, count: 4))
        XCTAssertEqual(admitted.map(\.command), Array(repeating: .sample, count: 4))
        try assertOneCapture(admitted)
        XCTAssertTrue(replies[4].isEmpty)
        let busy = try HelperWire.decodeReply(replies[5], for: followUp)
        XCTAssertEqual(busy.status, .busy)
        XCTAssertNil(busy.capture)
        XCTAssertEqual(busy.command, .sample)
    }

    func testDiagnosticCaptureSharesTheSample() throws {
        let fixture = try pinnedRecord()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let generation = UUID()
        let diagnostic = HelperRequest(command: .diagnosticCapture, generation: generation)
        let sample = HelperRequest(command: .sample, generation: generation)
        let replies = try runSequence(HelperSequence(steps: [.init(requests: [diagnostic, sample])]), fixture: fixture, timeout: 12)
        let diagnosticReply = try HelperWire.decodeReply(replies[0], for: diagnostic)
        let sampleReply = try HelperWire.decodeReply(replies[1], for: sample)
        XCTAssertEqual(diagnosticReply.status, .sourceUnvalidated)
        XCTAssertEqual(diagnosticReply.command, .diagnosticCapture)
        XCTAssertEqual(sampleReply.status, .sourceUnvalidated)
        XCTAssertEqual(sampleReply.command, .sample)
        try assertOneCapture([diagnosticReply, sampleReply])
    }

    func testReceiptStopsTheRunningSampler() throws {
        let fixture = try pinnedRecord()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let generation = UUID()
        let sample = HelperRequest(command: .sample, generation: generation)
        let receipt = UUID()
        let bound = HelperRequest(command: .prepareUpdate, generation: generation, receipt: receipt)
        let later = HelperRequest(command: .sample, generation: generation)
        let replies = try runSequence(HelperSequence(steps: [
            .init(requests: [sample, bound], pauseAfterStartMilliseconds: 2000),
            .init(requests: [later]),
        ]), fixture: fixture, timeout: 12, extra: ["WATT_HELPER_TEST_SAMPLER": "ignoresTermination"])
        let sampleReply = try HelperWire.decodeReply(replies[0], for: sample)
        let boundReply = try HelperWire.decodeReply(replies[1], for: bound)
        let stopped = try XCTUnwrap(sampleReply.capture)
        XCTAssertEqual(sampleReply.status, .sourceUnvalidated)
        XCTAssertEqual(stopped.status, .cancelled)
        XCTAssertEqual(stopped.exitStatus, 128 + SIGKILL)
        XCTAssertTrue(stopped.terminationConfirmed)
        XCTAssertLessThan(stopped.duration, 2.5)
        XCTAssertEqual(boundReply.status, .preparingUpdate)
        XCTAssertNil(boundReply.capture)
        XCTAssertEqual(boundReply.receipt, receipt)
        let laterReply = try HelperWire.decodeReply(replies[2], for: later)
        XCTAssertEqual(laterReply.status, .busy)
        XCTAssertNil(laterReply.capture)
    }

    func testLegacyPingAndBothPinnedPowerModeRoutesUseHarmlessSetters() throws {
        let fixture = try pinnedRecord()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let ping = HelperRequest(command: .ping, generation: UUID())
        let legacyKeys: Set<String> = ["version", "id", "generation", "command"]
        let legacyData = try JSONSerialization.data(withJSONObject: [
            "version": 1, "id": ping.id.uuidString, "generation": ping.generation.uuidString, "command": "ping"
        ])
        let encoded = try XCTUnwrap(JSONSerialization.jsonObject(with: HelperWire.encode(ping)) as? [String: Any])
        XCTAssertEqual(Set(encoded.keys), legacyKeys)
        let pingData = try askRaw(legacyData, helperURL: fixture.helperURL, recordURL: fixture.recordURL,
                                  directory: fixture.directory)
        let reply = try XCTUnwrap(JSONSerialization.jsonObject(with: pingData) as? [String: Any])
        XCTAssertEqual(Set(reply.keys), ["version", "requestID", "generation", "command", "build", "daemonInstance", "status"])
        XCTAssertEqual(reply["status"] as? String, "ready")

        let write = HelperRequest(command: .setLowPowerMode, generation: UUID(), lowPowerModeEnabled: true)
        let direct = try ask(write, helperURL: fixture.helperURL, recordURL: fixture.recordURL,
                             directory: fixture.directory)
        XCTAssertEqual(direct.status, .ready)
        let sequence = HelperSequence(steps: [.init(requests: [write], sessionIndices: [1])])
        let replies = try runSequence(sequence, fixture: fixture, timeout: 8)
        XCTAssertEqual(try HelperWire.decodeReply(replies[0], for: write).status, .ready)
    }

    func testPowerModeWritesAcrossSessionsAndPrepareUpdateDrainTheChild() throws {
        let fixture = try pinnedRecord()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let generation = UUID()
        let write = HelperRequest(command: .setLowPowerMode, generation: generation, lowPowerModeEnabled: true)
        let overlapping = HelperRequest(command: .setLowPowerMode, generation: generation, lowPowerModeEnabled: false)
        let update = HelperRequest(command: .prepareUpdate, generation: generation, receipt: UUID())
        let blocked = HelperRequest(command: .setLowPowerMode, generation: generation, lowPowerModeEnabled: false)
        let sequence = HelperSequence(steps: [
            .init(requests: [write, overlapping], pauseAfterStartMilliseconds: 1500, sessionIndices: [0, 1]),
            .init(requests: [
                HelperRequest(command: .setLowPowerMode, generation: generation, lowPowerModeEnabled: true), update,
            ], pauseAfterStartMilliseconds: 1500, sessionIndices: [1, 0]),
            .init(requests: [blocked], sessionIndices: [1]),
        ])
        let replies = try runSequence(sequence, fixture: fixture, timeout: 12,
                                      extra: ["WATT_HELPER_TEST_MODE_SETTER": "ignoresTermination"])
        XCTAssertEqual(try HelperWire.decodeReply(replies[0], for: write).status, .unavailable)
        XCTAssertEqual(try HelperWire.decodeReply(replies[1], for: overlapping).status, .busy)
        XCTAssertEqual(try HelperWire.decodeReply(replies[2], for: sequence.steps[1].requests[0]).status, .unavailable)
        XCTAssertEqual(try HelperWire.decodeReply(replies[3], for: update).status, .preparingUpdate)
        XCTAssertEqual(try HelperWire.decodeReply(replies[4], for: blocked).status, .unavailable)
    }

    func testFixedChildrenTimeOutHitTheCapAndFinish() throws {
        let fixture = try pinnedRecord()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let ignored = try runFixture("ignoresTermination", fixture: fixture, timeout: 10)
        XCTAssertEqual(ignored.status, .timedOut)
        XCTAssertEqual(ignored.exitStatus, 128 + SIGKILL)
        XCTAssertTrue(ignored.terminationConfirmed)
        XCTAssertGreaterThanOrEqual(ignored.duration, 3.5)
        XCTAssertLessThan(ignored.duration, 4.5)

        let overflow = try runFixture("overflowingStreams", fixture: fixture, timeout: 8)
        XCTAssertEqual(overflow.status, .outputLimit)
        XCTAssertTrue(overflow.terminationConfirmed)
        XCTAssertGreaterThan(overflow.stdout.count, 0)
        XCTAssertGreaterThan(overflow.stderr.count, 0)
        XCTAssertEqual(overflow.stdout.count + overflow.stderr.count, HelperLimits.captureBytes)
        XCTAssertLessThan(overflow.duration, 4.5)

        let done = try runFixture("successful", fixture: fixture, timeout: 5)
        XCTAssertEqual(done.status, .completed)
        XCTAssertEqual(done.exitStatus, 0)
        XCTAssertTrue(done.terminationConfirmed)
        XCTAssertEqual(done.stdout, Data("fixture complete".utf8))
    }

    func testUnsafeRecordAndAmbiguousInvocationGetNoReply() throws {
        let fixture = try pinnedRecord()
        defer { try? FileManager.default.removeItem(at: fixture.directory) }
        let requestURL = fixture.directory.appendingPathComponent("request")
        let replyURL = fixture.directory.appendingPathComponent("reply")
        try Data("{}".utf8).write(to: requestURL)

        func expectRefusal(_ environment: [String: String], file: StaticString = #filePath, line: UInt = #line) throws {
            let result = try launch(helperURL: fixture.helperURL, environment: environment, timeout: 5)
            XCTAssertEqual(result.status, 78, result.stderr, file: file, line: line)
            XCTAssertTrue(result.stderr.contains("validated trust configuration required"), result.stderr, file: file, line: line)
        }

        try expectRefusal(["WATT_HELPER_TEST_RECORD": fixture.directory.path])
        try expectRefusal(["WATT_HELPER_TEST_RECORD": "helper-trust.json"])
        let link = fixture.directory.appendingPathComponent("record-link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: fixture.recordURL)
        try expectRefusal([
            "WATT_HELPER_TEST_RECORD": link.path,
            "WATT_HELPER_TEST_REQUEST": requestURL.path,
            "WATT_HELPER_TEST_REPLY": replyURL.path,
        ])
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: fixture.recordURL.path)
        try expectRefusal([
            "WATT_HELPER_TEST_RECORD": fixture.recordURL.path,
            "WATT_HELPER_TEST_REQUEST": requestURL.path,
            "WATT_HELPER_TEST_REPLY": replyURL.path,
        ])
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fixture.recordURL.path)

        let shortURL = fixture.directory.appendingPathComponent("short.json")
        let short: [String: Any] = [
            "installationID": UUID().uuidString,
            "generation": 1,
            "build": 1,
            "appHashes": [Data(repeating: 1, count: 20).base64EncodedString()],
            "helperHashes": [Data(repeating: 2, count: 19).base64EncodedString()],
            "maintenanceHashes": [Data(repeating: 3, count: 20).base64EncodedString()],
        ]
        try JSONSerialization.data(withJSONObject: short).write(to: shortURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: shortURL.path)
        try expectRefusal([
            "WATT_HELPER_TEST_RECORD": shortURL.path,
            "WATT_HELPER_TEST_REQUEST": requestURL.path,
            "WATT_HELPER_TEST_REPLY": replyURL.path,
        ])

        let mismatch = try ProtectedHelperRecord(
            installationID: UUID(), generation: 1, build: 1,
            appHashes: [Data(repeating: 4, count: 20)],
            helperHashes: [Data(repeating: 0xAB, count: 20)],
            maintenanceHashes: [Data(repeating: 5, count: 20)]
        )
        let mismatchURL = fixture.directory.appendingPathComponent("mismatch.json")
        try JSONEncoder().encode(mismatch).write(to: mismatchURL)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: mismatchURL.path)
        try expectRefusal([
            "WATT_HELPER_TEST_RECORD": mismatchURL.path,
            "WATT_HELPER_TEST_REQUEST": requestURL.path,
            "WATT_HELPER_TEST_REPLY": replyURL.path,
        ])
        XCTAssertFalse(FileManager.default.fileExists(atPath: replyURL.path))

        try expectRefusal([
            "WATT_HELPER_TEST_RECORD": fixture.recordURL.path,
            "WATT_HELPER_TEST_REQUEST": requestURL.path,
            "WATT_HELPER_TEST_REPLY": FixtureLocations.path("Library", "Watt", "not-a-reply"),
        ])
        try expectRefusal([
            "WATT_HELPER_TEST_RECORD": fixture.recordURL.path,
            "WATT_HELPER_TEST_REQUEST": requestURL.path,
            "WATT_HELPER_TEST_REPLY": replyURL.path,
            "WATT_HELPER_TEST_FIXTURE": "successful",
        ])
        XCTAssertFalse(FileManager.default.fileExists(atPath: replyURL.path))
        try expectRefusal([
            "WATT_HELPER_TEST_RECORD": fixture.recordURL.path,
            "WATT_HELPER_TEST_REPLY": replyURL.path,
            "WATT_HELPER_TEST_FIXTURE": "not-a-fixture",
        ])
        XCTAssertFalse(FileManager.default.fileExists(atPath: replyURL.path))
        try expectRefusal([
            "WATT_HELPER_TEST_FIXTURE": "successful",
            "WATT_HELPER_TEST_REPLY": replyURL.path,
        ])
    }

    private struct HelperSequence: Encodable {
        struct Step: Encodable {
            var requests: [HelperRequest]
            var pauseAfterStartMilliseconds: Int?
            var sessionIndices: [Int]?
        }
        var steps: [Step]
    }

    private func ask(_ request: HelperRequest, helperURL: URL, recordURL: URL, directory: URL, timeout: TimeInterval = 5) throws -> HelperReply {
        let data = try askRaw(try HelperWire.encode(request), helperURL: helperURL, recordURL: recordURL, directory: directory, name: request.id.uuidString, timeout: timeout)
        return try HelperWire.decodeReply(data, for: request)
    }

    private func askRaw(_ request: Data, helperURL: URL, recordURL: URL, directory: URL, name: String = UUID().uuidString, timeout: TimeInterval = 5) throws -> Data {
        let requestURL = directory.appendingPathComponent("request-\(name)")
        let replyURL = directory.appendingPathComponent("reply-\(name)")
        try request.write(to: requestURL)
        let result = try launch(helperURL: helperURL, environment: [
            "WATT_HELPER_TEST_RECORD": recordURL.path,
            "WATT_HELPER_TEST_REQUEST": requestURL.path,
            "WATT_HELPER_TEST_REPLY": replyURL.path,
        ], timeout: timeout)
        XCTAssertEqual(result.status, 0, result.stderr)
        return try Data(contentsOf: replyURL)
    }

    private func runSequence(_ sequence: HelperSequence, fixture: (helperURL: URL, directory: URL, recordURL: URL), timeout: TimeInterval, extra: [String: String] = [:]) throws -> [Data] {
        let url = fixture.directory.appendingPathComponent("sequence-\(UUID().uuidString).json")
        try JSONEncoder().encode(sequence).write(to: url)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        var environment = [
            "WATT_HELPER_TEST_RECORD": fixture.recordURL.path,
            "WATT_HELPER_TEST_SEQUENCE": url.path,
        ]
        for (key, value) in extra { environment[key] = value }
        let result = try launch(helperURL: fixture.helperURL, environment: environment, timeout: timeout)
        XCTAssertEqual(result.status, 0, result.stderr)
        return try sequence.steps.flatMap(\.requests).map { request in
            try Data(contentsOf: fixture.directory.appendingPathComponent("reply-\(request.id.uuidString)"))
        }
    }

    private func runFixture(_ name: String, fixture: (helperURL: URL, directory: URL, recordURL: URL), timeout: TimeInterval) throws -> HelperCapture {
        let replyURL = fixture.directory.appendingPathComponent("fixture-\(name).json")
        let result = try launch(helperURL: fixture.helperURL, environment: [
            "WATT_HELPER_TEST_RECORD": fixture.recordURL.path,
            "WATT_HELPER_TEST_REPLY": replyURL.path,
            "WATT_HELPER_TEST_FIXTURE": name,
        ], timeout: timeout)
        XCTAssertEqual(result.status, 0, result.stderr)
        return try JSONDecoder().decode(HelperCapture.self, from: Data(contentsOf: replyURL))
    }

    private func assertOneCapture(_ replies: [HelperReply]) throws {
        var captures: [HelperCapture] = []
        for reply in replies {
            captures.append(try XCTUnwrap(reply.capture))
        }
        XCTAssertEqual(Set(captures.map(\.acquisitionID)).count, 1)
        for capture in captures {
            XCTAssertLessThanOrEqual(capture.stdout.count + capture.stderr.count, HelperLimits.captureBytes)
            XCTAssertTrue(capture.duration.isFinite)
            XCTAssertGreaterThanOrEqual(capture.duration, 0)
            XCTAssertTrue(capture.terminationConfirmed)
        }
    }

    private struct HelperExit {
        var status: Int32
        var stderr: String
    }

    private func launch(helperURL: URL, environment extra: [String: String], timeout: TimeInterval) throws -> HelperExit {
        let process = Process()
        process.executableURL = helperURL
        var environment = ProcessInfo.processInfo.environment
        for key in [
            "WATT_HELPER_TEST_RECORD",
            "WATT_HELPER_TEST_REQUEST",
            "WATT_HELPER_TEST_REPLY",
            "WATT_HELPER_TEST_SEQUENCE",
            "WATT_HELPER_TEST_FIXTURE",
            "WATT_HELPER_TEST_SAMPLER",
            "WATT_HELPER_TEST_MODE_SETTER",
        ] {
            environment.removeValue(forKey: key)
        }
        for (key, value) in extra { environment[key] = value }
        if let profile = environment["LLVM_PROFILE_FILE"], !profile.isEmpty {
            let expanded = profile
                .replacingOccurrences(of: "%p", with: "helper")
                .replacingOccurrences(of: "%h", with: "host")
                .replacingOccurrences(of: "%m", with: "mod")
            let profileDirectory = URL(fileURLWithPath: expanded).deletingLastPathComponent()
            environment["LLVM_PROFILE_FILE"] = profileDirectory
                .appendingPathComponent("watt-helper-\(UUID().uuidString).profraw").path
        }
        process.environment = environment
        let error = Pipe()
        process.standardError = error
        process.standardOutput = Pipe()
        try process.run()
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            XCTFail("helper did not answer")
            throw ProtectedTrustError.invalidCode
        }
        let stderr = String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        return HelperExit(status: process.terminationStatus, stderr: stderr)
    }
}
