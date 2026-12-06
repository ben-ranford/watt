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
        let process = Process()
        process.executableURL = url
        var environment = ProcessInfo.processInfo.environment
        if let profile = environment["LLVM_PROFILE_FILE"], !profile.isEmpty {
            let expanded = profile
                .replacingOccurrences(of: "%p", with: "helper")
                .replacingOccurrences(of: "%h", with: "host")
                .replacingOccurrences(of: "%m", with: "mod")
            let directory = URL(fileURLWithPath: expanded).deletingLastPathComponent()
            environment["LLVM_PROFILE_FILE"] = directory
                .appendingPathComponent("watt-helper-\(UUID().uuidString).profraw").path
        }
        process.environment = environment
        let error = Pipe()
        process.standardError = error
        process.standardOutput = Pipe()
        try process.run()
        let deadline = Date().addingTimeInterval(5)
        while process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if process.isRunning {
            process.terminate()
            XCTFail("helper kept listening without a validated trust record")
            return
        }
        let stderr = String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        XCTAssertEqual(process.terminationStatus, 78)
        XCTAssertTrue(stderr.contains("validated trust configuration required"))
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

    private func ask(_ request: HelperRequest, helperURL: URL, recordURL: URL, directory: URL, timeout: TimeInterval = 5) throws -> HelperReply {
        let data = try askRaw(try HelperWire.encode(request), helperURL: helperURL, recordURL: recordURL, directory: directory, name: request.id.uuidString, timeout: timeout)
        return try HelperWire.decodeReply(data, for: request)
    }

    private func askRaw(_ request: Data, helperURL: URL, recordURL: URL, directory: URL, name: String = UUID().uuidString, timeout: TimeInterval = 5) throws -> Data {
        let requestURL = directory.appendingPathComponent("request-\(name)")
        let replyURL = directory.appendingPathComponent("reply-\(name)")
        try request.write(to: requestURL)
        let process = Process()
        process.executableURL = helperURL
        var environment = ProcessInfo.processInfo.environment
        environment["WATT_HELPER_TEST_RECORD"] = recordURL.path
        environment["WATT_HELPER_TEST_REQUEST"] = requestURL.path
        environment["WATT_HELPER_TEST_REPLY"] = replyURL.path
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
        XCTAssertEqual(process.terminationStatus, 0, stderr)
        return try Data(contentsOf: replyURL)
    }
}
