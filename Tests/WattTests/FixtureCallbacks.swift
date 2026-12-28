import Foundation
import XCTest
@testable import Watt

/// Callback double for presentation tests that exercise no navigation effects.
enum FixtureCallbacks {
    static func cancelCurrentTask() {
        withUnsafeCurrentTask { $0?.cancel() }
    }

    static func ignore() {
        // Visual-state tests do not open settings, quit, or mutate setup.
    }

    static func ignore<Value>(_: Value) {
        // The fixture has no consumer for this event.
    }

    static func ignore<First, Second>(_: First, _: Second) {
        // The fixture has no consumer for these events.
    }
}

/// Update tests that exercise offer or release-note state require an installation driver,
/// but have no staged files or external app to install, replace or launch.
@MainActor
final class IdleUpdateInstallationDriver: UpdateInstallationDriver {
    func stage(_ _: Data, manifest _: UpdateManifest, receipt _: OperationReceipt) throws { () }
    func verifyStaged(manifest _: UpdateManifest, receipt _: OperationReceipt) throws { () }
    func replace(manifest _: UpdateManifest, receipt _: OperationReceipt) throws { () }
    func placement(manifest _: UpdateManifest, receipt _: OperationReceipt) throws -> UpdatePlacement { .original }
    func rollback(receipt _: OperationReceipt) throws { () }
    func launch(manifest _: UpdateManifest, receipt _: OperationReceipt) throws { () }
    func launched(manifest _: UpdateManifest, receipt _: OperationReceipt) throws -> Bool { false }
    func discard(receipt _: OperationReceipt) throws { () }
    func stagingAbsent(receipt _: OperationReceipt) throws -> Bool { true }
}

@MainActor
func assertAsyncFailure<Value>(_ expression: @autoclosure () async throws -> Value,
                               _ message: String = "Expected an error",
                               file: StaticString = #filePath, line: UInt = #line) async {
    do {
        _ = try await expression()
    } catch {
        return
    }
    XCTFail(message, file: file, line: line)
}
