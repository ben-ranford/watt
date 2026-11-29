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

    func testPinnedRecordAcceptsPingAndRefusesAnUnboundUpdate() throws {
        let helperURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/WattHelper")
        let appURL = Bundle.main.executableURL
        let maintenanceURL = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/WattMaintenance")
        try XCTSkipUnless(FileManager.default.isExecutableFile(atPath: helperURL.path), "Helper is embedded only in the app host")
        let app = try XCTUnwrap(appURL)
        let directory = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(".watt-helper-host-" + UUID().uuidString)
            .resolvingSymlinksInPath()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        defer { try? FileManager.default.removeItem(at: directory) }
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
        let endpointURL = directory.appendingPathComponent("endpoint")
        let process = Process()
        process.executableURL = helperURL
        var environment = ProcessInfo.processInfo.environment
        environment["WATT_HELPER_TEST_RECORD"] = recordURL.path
        environment["WATT_HELPER_TEST_ENDPOINT"] = endpointURL.path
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
        defer {
            if process.isRunning { process.terminate() }
        }
        let deadline = Date().addingTimeInterval(5)
        while !FileManager.default.fileExists(atPath: endpointURL.path) && process.isRunning && Date() < deadline {
            Thread.sleep(forTimeInterval: 0.05)
        }
        if !FileManager.default.fileExists(atPath: endpointURL.path) {
            let stderr = String(decoding: error.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
            XCTFail("helper did not publish an endpoint: \(stderr)")
            return
        }
        let endpointData = try Data(contentsOf: endpointURL)
        let endpoint = try XCTUnwrap(try NSKeyedUnarchiver.unarchivedObject(ofClass: NSXPCListenerEndpoint.self, from: endpointData))
        let connection = NSXPCConnection(listenerEndpoint: endpoint)
        connection.remoteObjectInterface = NSXPCInterface(with: WattHelperXPC.self)
        let helperRequirement = try ExactCodeIdentity.requirement(hashes: record.helperHashes, identifier: HelperIdentity.helperIdentifier)
        connection.setCodeSigningRequirement(helperRequirement)
        connection.resume()
        defer { connection.invalidate() }

        let ping = HelperRequest(command: .ping, generation: UUID())
        let pingReply = try exchange(ping, over: connection)
        XCTAssertEqual(pingReply.status, .ready)
        XCTAssertNil(pingReply.capture)
        XCTAssertEqual(pingReply.build, HelperIdentity.build)
        XCTAssertEqual(pingReply.requestID, ping.id)

        let unbound = HelperRequest(command: .prepareUpdate, generation: UUID())
        let unboundReply = try exchange(unbound, over: connection)
        XCTAssertEqual(unboundReply.status, .unavailable)
        XCTAssertNil(unboundReply.capture)
        XCTAssertEqual(unboundReply.requestID, unbound.id)
    }

    private func exchange(_ request: HelperRequest, over connection: NSXPCConnection) throws -> HelperReply {
        let proxy = connection.remoteObjectProxyWithErrorHandler { error in
            XCTFail("helper connection failed: \(error.localizedDescription)")
        } as? WattHelperXPC
        let service = try XCTUnwrap(proxy)
        let data = try HelperWire.encode(request)
        let box = ReplyBox()
        service.exchange(data) { box.finish($0) }
        let replyData = box.wait(timeout: 3)
        return try HelperWire.decodeReply(replyData, for: request)
    }
}

private final class ReplyBox: @unchecked Sendable {
    private let lock = NSLock()
    private let semaphore = DispatchSemaphore(value: 0)
    private var data = Data()

    func finish(_ data: Data) {
        lock.withLock { self.data = data }
        semaphore.signal()
    }

    func wait(timeout: TimeInterval) -> Data {
        _ = semaphore.wait(timeout: .now() + timeout)
        return lock.withLock { data }
    }
}
