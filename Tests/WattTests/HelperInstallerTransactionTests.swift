import Foundation
import CryptoKit
import Darwin
import XCTest
#if SWIFT_PACKAGE
import WattHelperShared
@testable import WattHelperInstaller
#else
@testable import Watt
#endif

/// The signed payload the installer accepts: identity, build, archive digest, and minimum system version.
private struct InstallerReleasePayload: Codable {
    var identity: String
    var build: UInt64
    var sha256: Data
    var minimumSystemVersion: String
}

private struct InstallerSignedPayload: Codable {
    var payload: Data
    var signature: Data
}

@MainActor
final class HelperInstallerTransactionTests: XCTestCase {
    private enum Simulated: Error { case interruption, processPresent }
    private func command(_ executable: String, _ arguments: [String]) throws {
        let process = Process(); process.executableURL = URL(fileURLWithPath: executable); process.arguments = arguments
        process.environment = ProcessInfo.processInfo.environment.merging(["COPYFILE_DISABLE": "1"]) { _, new in new }
        let pipe = Pipe(); process.standardOutput = pipe; process.standardError = pipe
        try process.run(); process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            XCTFail(String(decoding: pipe.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)); throw Simulated.interruption
        }
    }
    private func fixture() throws -> URL {
        let url = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".watt-installer-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        for name in ["helpers", "launchd"] { try FileManager.default.createDirectory(at: url.appendingPathComponent(name), withIntermediateDirectories: false) }
        installerEnvironment = InstallerEnvironment(root: url.appendingPathComponent("protected"),
            helperURL: url.appendingPathComponent("helpers/WattHelper"), plistURL: url.appendingPathComponent("launchd/helper.plist"),
            owner: geteuid(), launchd: FixtureCallbacks.ignore, stopped: FixtureCallbacks.ignore)
        return url
    }
    private func app(_ directory: URL, build: UInt64, marker: Int = 0) throws -> URL {
        let app = directory.appendingPathComponent(marker == 0 ? "source-\(build).app" : "source-\(build)-\(marker).app")
        let binaries = app.appendingPathComponent("Contents/MacOS")
        try FileManager.default.createDirectory(at: binaries, withIntermediateDirectories: true)
        let fields = ["CFBundleIdentifier": HelperIdentity.appIdentifier, "CFBundleExecutable": "Watt", "CFBundlePackageType": "APPL", "CFBundleVersion": String(build), "LSMinimumSystemVersion": "13.0"]
        try PropertyListSerialization.data(fromPropertyList: fields, format: .xml, options: 0).write(to: app.appendingPathComponent("Contents/Info.plist"))
        let c = directory.appendingPathComponent("fixture.c")
        let program = marker == 0 ? "int main(void) { return \(build); }" : "int main(void) { return \(build) + \(marker); }"
        try Data(program.utf8).write(to: c)
        for (name, identifier) in [("Watt", HelperIdentity.appIdentifier), ("WattHelper", HelperIdentity.helperIdentifier), ("WattMaintenance", HelperIdentity.appIdentifier + ".maintenance")] {
            let binary = binaries.appendingPathComponent(name)
            try command(FixtureLocations.path("usr", "bin", "clang"), [c.path, "-o", binary.path])
            try command(FixtureLocations.codeSign, ["--force", "--sign", "-", "--identifier", identifier, binary.path])
        }
        try command(FixtureLocations.codeSign, ["--force", "--sign", "-", "--identifier", HelperIdentity.appIdentifier, app.path])
        return app
    }
    private func approve(_ app: URL, in directory: URL) throws -> String {
        let copied = directory.appendingPathComponent("preflight-" + UUID().uuidString)
        let tree = try stage(app, at: copied)
        return try inventory(copied, tree: tree).approval
    }
    private func record() throws -> ProtectedHelperRecord {
        try ProtectedHelperRecord.read(at: installerEnvironment.root.appendingPathComponent("helper-trust.json"), requiredOwner: geteuid())
    }
    func testBootstrapRotationAndExactUninstallWithInjectedAuthority() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let first = try app(directory, build: 1)
        try install(source: first, approval: approve(first, in: directory), rotate: false)
        let original = try record()
        let second = try app(directory, build: 2)
        try install(source: second, approval: approve(second, in: directory), rotate: true)
        let replacement = try record()
        XCTAssertEqual(replacement.installationID, original.installationID)
        XCTAssertEqual(replacement.generation, 2)
        for expected in [original, replacement] {
            let path = installerEnvironment.root.appendingPathComponent("generations/\(expected.installationID.uuidString)-\(expected.generation)/record.json")
            let stored = try ProtectedHelperRecord.read(at: path, expectedInstallationID: expected.installationID, requiredOwner: geteuid())
            XCTAssertEqual(stored, expected)
            XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: path.path)[.posixPermissions] as? NSNumber)?.intValue, 0o644)
        }
        XCTAssertNotEqual(replacement.appHashes, original.appHashes)
        let unrelated = directory.appendingPathComponent("unrelated")
        try Data("preserve".utf8).write(to: unrelated)
        try removeHelper(installation: replacement.installationID, generation: replacement.generation, uninstall: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.root.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.helperURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.plistURL.path))
        XCTAssertEqual(try Data(contentsOf: unrelated), Data("preserve".utf8))
    }
    func testReenrollAfterRemovalPreservesGenerationReleaseTrustAndLegacyUninstall() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let source = try app(directory, build: 2)
        let approval = try approve(source, in: directory)
        try install(source: source, approval: approval, rotate: false)
        let original = try record()
        let key = Curve25519.Signing.PrivateKey().publicKey.rawRepresentation
        try provisionReleaseKey(installation: original.installationID, identity: HelperIdentity.appIdentifier, publicKey: key)
        let trust = installerEnvironment.root.appendingPathComponent("release-trust.json")
        let trustBytes = try Data(contentsOf: trust)
        try removeHelper(installation: original.installationID, generation: original.generation)
        let generations = installerEnvironment.root.appendingPathComponent("generations")
        let originalPath = generations.appendingPathComponent("\(original.installationID.uuidString)-\(original.generation)")
        // Simulate a validated generation left by the older bootstrap behavior.
        let historicalID = UUID()
        let historical = try ProtectedHelperRecord(installationID: historicalID, generation: 1, build: original.build,
            appHashes: original.appHashes, helperHashes: original.helperHashes, maintenanceHashes: original.maintenanceHashes)
        let historicalPath = generations.appendingPathComponent("\(historicalID.uuidString)-1")
        try FileManager.default.copyItem(at: originalPath, to: historicalPath)
        try JSONEncoder().encode(historical).write(to: historicalPath.appendingPathComponent("record.json"))
        let old = try app(directory, build: 1)
        XCTAssertThrowsError(try install(source: old, approval: approve(old, in: directory), rotate: false)) {
            XCTAssertEqual($0 as? InstallerError, .olderBuild)
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.helperURL.path))
        XCTAssertEqual(Set(try FileManager.default.contentsOfDirectory(atPath: generations.path)),
                       Set([originalPath.lastPathComponent, historicalPath.lastPathComponent]))
        try install(source: source, approval: approval, rotate: false)
        let reenrolled = try record()
        XCTAssertEqual(reenrolled.installationID, original.installationID)
        XCTAssertEqual(reenrolled.generation, original.generation + 1)
        XCTAssertEqual(try Data(contentsOf: trust), trustBytes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: historicalPath.path))
        try removeHelper(installation: reenrolled.installationID, generation: reenrolled.generation)
        try removeHelper(installation: reenrolled.installationID, generation: reenrolled.generation, uninstall: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.root.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.helperURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.plistURL.path))
    }

    func testReenrollmentRejectsAmbiguousBindingAndTamperedRetainedInventory() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let source = try app(directory, build: 2)
        let approval = try approve(source, in: directory)
        try install(source: source, approval: approval, rotate: false)
        let original = try record()
        try removeHelper(installation: original.installationID, generation: original.generation)
        let lock = installerEnvironment.root.appendingPathComponent("installer.lock")
        let lockBytes = try Data(contentsOf: lock)
        let foreign = try ProtectedHelperRecord(installationID: UUID(), generation: 1, build: original.build,
            appHashes: original.appHashes, helperHashes: original.helperHashes, maintenanceHashes: original.maintenanceHashes)
        try JSONEncoder().encode(foreign).write(to: lock)
        XCTAssertThrowsError(try install(source: source, approval: approval, rotate: false))
        try lockBytes.write(to: lock)
        let generation = installerEnvironment.root.appendingPathComponent("generations/\(original.installationID.uuidString)-\(original.generation)")
        let binary = generation.appendingPathComponent("Watt.app/Contents/MacOS/WattHelper")
        let mode = try FileManager.default.attributesOfItem(atPath: binary.path)[.posixPermissions] as! NSNumber
        XCTAssertEqual(chmod(binary.path, mode_t(mode.intValue | 0o022)), 0)
        XCTAssertThrowsError(try install(source: source, approval: approval, rotate: false))
        XCTAssertEqual(chmod(binary.path, mode_t(mode.intValue)), 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.helperURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.plistURL.path))
        XCTAssertEqual(try Data(contentsOf: lock), lockBytes)
        XCTAssertTrue(FileManager.default.fileExists(atPath: generation.path))
    }

    func testRemovalRecreatesAndKeepsMissingInstallationLock() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let source = try app(directory, build: 1)
        try install(source: source, approval: approve(source, in: directory), rotate: false)
        let installed = try record()
        let lock = installerEnvironment.root.appendingPathComponent("installer.lock")
        try FileManager.default.removeItem(at: lock)

        try removeHelper(installation: installed.installationID, generation: installed.generation)

        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.helperURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.plistURL.path))
        XCTAssertEqual(try JSONDecoder().decode(ProtectedHelperRecord.self, from: Data(contentsOf: lock)), installed)
        XCTAssertEqual((try FileManager.default.attributesOfItem(atPath: lock.path)[.posixPermissions] as? NSNumber)?.intValue, 0o600)
    }

    func testInterruptedPlacementRetainsOldPinsAndRecoveryActivatesOneGeneration() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let first = try app(directory, build: 1)
        try install(source: first, approval: approve(first, in: directory), rotate: false)
        let original = try record()
        let second = try app(directory, build: 2)
        installerEnvironment.journalCheckpoint = { if $0 == "placed" { throw Simulated.interruption } }
        XCTAssertThrowsError(try install(source: second, approval: approve(second, in: directory), rotate: true))
        XCTAssertEqual(try record(), original)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installerEnvironment.root.appendingPathComponent("installer-journal.json").path))
        installerEnvironment.journalCheckpoint = nil
        try recover(installation: original.installationID, generation: 2)
        XCTAssertEqual(try record().generation, 2)
        let oldRecordURL = installerEnvironment.root.appendingPathComponent("generations/\(original.installationID.uuidString)-1/record.json")
        XCTAssertEqual(try ProtectedHelperRecord.read(at: oldRecordURL, requiredOwner: geteuid()), original)
        let nextRecordURL = installerEnvironment.root.appendingPathComponent("generations/\(original.installationID.uuidString)-2/record.json")
        XCTAssertEqual(try ProtectedHelperRecord.read(at: nextRecordURL, requiredOwner: geteuid()), try record())
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.root.appendingPathComponent("installer-journal.json").path))
    }

    func testProtectedRotationCannotPublishStoppedWhileOrphanedWriterRemains() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let first = try app(directory, build: 1)
        try install(source: first, approval: approve(first, in: directory), rotate: false)
        let original = try record()
        let second = try app(directory, build: 2)
        let approval = try approve(second, in: directory)
        let child = try HarmlessMaintenanceWriter(directory: directory, reparent: true)
        defer { child.release() }
        installerEnvironment.mutationStopped = { child.provesStopped(helperPath: installerEnvironment.helperURL.path) }
        var commands: [String] = []
        var phases: [String] = []
        installerEnvironment.launchd = { if let command = $0.first { commands.append(command) } }
        installerEnvironment.journalCheckpoint = { phases.append($0) }
        XCTAssertThrowsError(try install(source: second, approval: approval, rotate: true))
        XCTAssertEqual(try record(), original)
        XCTAssertEqual(commands, ["bootout"])
        XCTAssertFalse(phases.contains("stopped"))
        XCTAssertEqual(HarmlessMaintenanceWriter.path(of: child.pid), child.executable)
        child.release()
        try recover(installation: original.installationID, generation: 2)
        XCTAssertEqual(try record().generation, 2)
        XCTAssertTrue(phases.contains("stopped"))
        XCTAssertEqual(commands, ["bootout", "bootout", "bootstrap"])
    }

    func testProtectedRemovalKeepsResourcesWhileOrphanedWriterRemains() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let source = try app(directory, build: 1)
        try install(source: source, approval: approve(source, in: directory), rotate: false)
        let original = try record()
        let child = try HarmlessMaintenanceWriter(directory: directory, reparent: true)
        defer { child.release() }
        installerEnvironment.mutationStopped = { child.provesStopped(helperPath: installerEnvironment.helperURL.path) }
        XCTAssertThrowsError(try removeHelper(installation: original.installationID, generation: 1))
        XCTAssertEqual(try record(), original)
        XCTAssertTrue(FileManager.default.fileExists(atPath: installerEnvironment.helperURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: installerEnvironment.plistURL.path))
        XCTAssertEqual(HarmlessMaintenanceWriter.path(of: child.pid), child.executable)
        child.release()
        try recover(installation: original.installationID, generation: 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.helperURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.plistURL.path))
    }
    func testChangedApprovalAndForeignResourceAndLiveProcessRefuseEffects() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let source = try app(directory, build: 1)
        XCTAssertThrowsError(try install(source: source, approval: String(repeating: "0", count: 64), rotate: false))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.helperURL.path))
        try install(source: source, approval: approve(source, in: directory), rotate: false)
        let installed = try record()
        let foreign = installerEnvironment.root.appendingPathComponent("foreign")
        try Data("preserve".utf8).write(to: foreign)
        XCTAssertThrowsError(try removeHelper(installation: installed.installationID, generation: 1, uninstall: true))
        XCTAssertEqual(try Data(contentsOf: foreign), Data("preserve".utf8))
        try FileManager.default.removeItem(at: foreign)
        installerEnvironment.stopped = { _, _ in throw Simulated.processPresent }
        XCTAssertThrowsError(try removeHelper(installation: installed.installationID, generation: 1, uninstall: true))
        XCTAssertEqual(try record(), installed)
    }
    func testInitialStagingInterruptionAndRemovalInterruptionRecoverFromJournal() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let source = try app(directory, build: 1)
        installerEnvironment.journalCheckpoint = { if $0 == "staged" { throw Simulated.interruption } }
        XCTAssertThrowsError(try install(source: source, approval: approve(source, in: directory), rotate: false))
        let journalURL = installerEnvironment.root.appendingPathComponent("installer-journal.json")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: journalURL)) as? [String: Any])
        let installation = try XCTUnwrap(UUID(uuidString: XCTUnwrap(json["installationID"] as? String)))
        installerEnvironment.journalCheckpoint = nil
        try recover(installation: installation, generation: 1)
        XCTAssertEqual(try record().installationID, installation)
        installerEnvironment.journalCheckpoint = { if $0 == "removed" { throw Simulated.interruption } }
        XCTAssertThrowsError(try removeHelper(installation: installation, generation: 1, uninstall: true))
        XCTAssertTrue(FileManager.default.fileExists(atPath: journalURL.path))
        installerEnvironment.journalCheckpoint = nil
        try recover(installation: installation, generation: 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.root.path))
    }

    func testAnUnrelatedAppUpdatedWhileRunningDoesNotBlockTheInstall() {
        let watched = [ProtectedHelperRecord.helperURL.path, FixtureLocations.powerMetrics, FixtureLocations.path("Applications", "Watt.app", "Contents", "MacOS", "Watt")]
        // Another app replaced its own executable while still running: no path, unrelated name.
        XCTAssertEqual(replacedExecutableIsWatched(pathError: ENOENT, name: "node_repl", watched: watched), false)
        // A replaced old helper or Watt? keeps its name (truncated by the kernel), so it still counts as running.
        XCTAssertEqual(replacedExecutableIsWatched(pathError: ENOENT, name: String(HelperIdentity.helperIdentifier.prefix(16)), watched: watched), true)
        XCTAssertEqual(replacedExecutableIsWatched(pathError: ENOENT, name: "Watt", watched: watched), true)
        XCTAssertEqual(replacedExecutableIsWatched(pathError: ENOENT, name: "powermetrics", watched: watched), true)
        // No name, or any other failure, is still unknown and stops the install.
        XCTAssertNil(replacedExecutableIsWatched(pathError: ENOENT, name: nil, watched: watched))
        XCTAssertNil(replacedExecutableIsWatched(pathError: ENOENT, name: "", watched: watched))
        XCTAssertNil(replacedExecutableIsWatched(pathError: EPERM, name: "node_repl", watched: watched))
    }

    func testProcessNameReadsARunningProcess() {
        XCTAssertEqual(processName(getpid())?.isEmpty, false)
    }

    func testAbsentServiceBootoutCountsAsAbsentOnEveryMacOS() {
        XCTAssertTrue(launchctlSucceeded(status: 0, allowAbsent: false))
        XCTAssertTrue(launchctlSucceeded(status: 3, allowAbsent: true))
        XCTAssertTrue(launchctlSucceeded(status: 113, allowAbsent: true), "current macOS reports a missing service as 113")
        XCTAssertFalse(launchctlSucceeded(status: 113, allowAbsent: false))
        XCTAssertFalse(launchctlSucceeded(status: 5, allowAbsent: true))
    }

    func testRetriedInstallFinishesAFirstInstallThatStoppedPartWay() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let source = try app(directory, build: 1)
        let approval = try approve(source, in: directory)
        installerEnvironment.launchd = { arguments in
            if arguments.first == "bootout" { throw Simulated.interruption }
        }
        XCTAssertThrowsError(try install(source: source, approval: approval, rotate: false))
        let journalURL = installerEnvironment.root.appendingPathComponent("installer-journal.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: journalURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.helperURL.path))

        installerEnvironment.launchd = FixtureCallbacks.ignore
        try install(source: source, approval: approval, rotate: false)
        let installed = try record()
        XCTAssertEqual(installed.generation, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: journalURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: installerEnvironment.helperURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: installerEnvironment.plistURL.path))
        let generations = try FileManager.default.contentsOfDirectory(atPath: installerEnvironment.root.appendingPathComponent("generations").path)
        XCTAssertEqual(generations, ["\(installed.installationID.uuidString)-1"], "the retry adds no second copy of the same build")
    }

    func testRetriedInstallOfANewerBuildFinishesTheStoppedInstallThenRotates() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let first = try app(directory, build: 1)
        installerEnvironment.journalCheckpoint = { if $0 == "stopped" { throw Simulated.interruption } }
        XCTAssertThrowsError(try install(source: first, approval: approve(first, in: directory), rotate: false))
        installerEnvironment.journalCheckpoint = nil
        let second = try app(directory, build: 2)
        try install(source: second, approval: approve(second, in: directory), rotate: false)
        let installed = try record()
        XCTAssertEqual(installed.generation, 2)
        XCTAssertEqual(installed.build, 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.root.appendingPathComponent("installer-journal.json").path))
    }

    func testInterruptedRemovalIsNotResumedByAnInstall() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let source = try app(directory, build: 1)
        let approval = try approve(source, in: directory)
        try install(source: source, approval: approval, rotate: false)
        let installed = try record()
        installerEnvironment.journalCheckpoint = { if $0 == "removed" { throw Simulated.interruption } }
        XCTAssertThrowsError(try removeHelper(installation: installed.installationID, generation: 1))
        installerEnvironment.journalCheckpoint = nil
        XCTAssertThrowsError(try install(source: source, approval: approval, rotate: true), "a removal needs explicit recovery")
    }

    func testChangedInstalledHelperIsPreservedAndRefused() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let source = try app(directory, build: 1)
        try install(source: source, approval: approve(source, in: directory), rotate: false)
        let installed = try record()
        try Data("foreign object".utf8).write(to: installerEnvironment.helperURL)
        XCTAssertThrowsError(try removeHelper(installation: installed.installationID, generation: 1, uninstall: true))
        XCTAssertEqual(try Data(contentsOf: installerEnvironment.helperURL), Data("foreign object".utf8))
        XCTAssertEqual(try record(), installed)
    }

    func testSignedReleaseRotationUsesSeparatelyProvisionedKeyAndStagedArchive() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let first = try app(directory, build: 1)
        try install(source: first, approval: approve(first, in: directory), rotate: false)
        let original = try record()
        let second = try app(directory, build: 2)
        let package = directory.appendingPathComponent("package")
        try FileManager.default.createDirectory(at: package, withIntermediateDirectories: false)
        try FileManager.default.copyItem(at: second, to: package.appendingPathComponent("Watt.app"))
        let archive = directory.appendingPathComponent("release.tar")
        try command(FixtureLocations.path("usr", "bin", "tar"), ["--format", "ustar", "--no-xattrs", "--no-acls", "--no-fflags", "-cf", archive.path, "-C", package.path, "Watt.app"])
        let bytes = try Data(contentsOf: archive)
        let key = Curve25519.Signing.PrivateKey()
        let manifestFile = directory.appendingPathComponent("manifest.json")
        func writeManifest(key signer: Curve25519.Signing.PrivateKey, digest: Data, minimum: String = "13.0") throws {
            let manifest = InstallerReleasePayload(identity: HelperIdentity.appIdentifier, build: 2, sha256: digest, minimumSystemVersion: minimum)
            let payload = try JSONEncoder().encode(manifest)
            try JSONEncoder().encode(InstallerSignedPayload(payload: payload, signature: signer.signature(for: payload))).write(to: manifestFile)
        }
        try writeManifest(key: key, digest: Data(SHA256.hash(data: bytes)))
        XCTAssertThrowsError(try rotateRelease(manifest: manifestFile, archive: archive, installation: original.installationID))
        XCTAssertEqual(try record(), original) // Local helper bootstrap did not require this key.
        try provisionReleaseKey(installation: original.installationID, identity: HelperIdentity.appIdentifier, publicKey: key.publicKey.rawRepresentation)
        XCTAssertThrowsError(try provisionReleaseKey(installation: original.installationID, identity: HelperIdentity.appIdentifier, publicKey: key.publicKey.rawRepresentation))
        try writeManifest(key: Curve25519.Signing.PrivateKey(), digest: Data(SHA256.hash(data: bytes)))
        XCTAssertThrowsError(try rotateRelease(manifest: manifestFile, archive: archive, installation: original.installationID))
        try writeManifest(key: key, digest: Data(repeating: 0, count: 32))
        XCTAssertThrowsError(try rotateRelease(manifest: manifestFile, archive: archive, installation: original.installationID))
        try writeManifest(key: key, digest: Data(SHA256.hash(data: bytes)), minimum: "14.0")
        XCTAssertThrowsError(try rotateRelease(manifest: manifestFile, archive: archive, installation: original.installationID))
        XCTAssertEqual(try record(), original)
        try writeManifest(key: key, digest: Data(SHA256.hash(data: bytes)))
        let signed = try JSONDecoder().decode(InstallerSignedPayload.self, from: Data(contentsOf: manifestFile))
        let binaries = second.appendingPathComponent("Contents/MacOS")
        let binding = try ProtectedMaintenanceBinding(
            receipt: .init(id: UUID(), createdAt: Date(timeIntervalSince1970: 123456789)),
            installationID: original.installationID,
            previousGeneration: 1,
            nextGeneration: 2,
            operation: .update,
            build: 2,
            evidence: .init(signedPayloadSHA256: Data(SHA256.hash(data: signed.payload)), archiveSHA256: Data(SHA256.hash(data: bytes)), replacementAppHashes: ExactCodeIdentity.allHashes(at: binaries.appendingPathComponent("Watt"), identifier: HelperIdentity.appIdentifier), replacementHelperHashes: ExactCodeIdentity.allHashes(at: binaries.appendingPathComponent("WattHelper"), identifier: HelperIdentity.helperIdentifier), replacementMaintenanceHashes: ExactCodeIdentity.allHashes(at: binaries.appendingPathComponent("WattMaintenance"), identifier: HelperIdentity.appIdentifier + ".maintenance"))
        )
        let request = directory.appendingPathComponent("request.json")
        let bindingData = try JSONEncoder().encode(binding)
        var corrupted = try XCTUnwrap(JSONSerialization.jsonObject(with: bindingData) as? [String: Any])
        corrupted["archiveSHA256"] = Data(repeating: 0, count: 32).base64EncodedString()
        try JSONSerialization.data(withJSONObject: corrupted).write(to: request)
        XCTAssertThrowsError(try rotateRelease(manifest: manifestFile, archive: archive, installation: original.installationID, request: request))
        corrupted = try XCTUnwrap(JSONSerialization.jsonObject(with: bindingData) as? [String: Any])
        corrupted["replacementAppHashes"] = [Data(repeating: 0, count: 20).base64EncodedString()]
        try JSONSerialization.data(withJSONObject: corrupted).write(to: request)
        XCTAssertThrowsError(try rotateRelease(manifest: manifestFile, archive: archive, installation: original.installationID, request: request))
        XCTAssertEqual(try record(), original)
        try bindingData.write(to: request)
        installerEnvironment.journalCheckpoint = { if $0 == "activated" { throw Simulated.interruption } }
        XCTAssertThrowsError(try rotateRelease(manifest: manifestFile, archive: archive, installation: original.installationID, request: request))
        XCTAssertEqual(try record().maintenanceBinding, binding)
        installerEnvironment.journalCheckpoint = nil
        try recover(installation: original.installationID, generation: 2)
        XCTAssertEqual(try record().maintenanceBinding, binding)
        XCTAssertEqual(try record().generation, 2)
        XCTAssertEqual(try record().build, 2)
        XCTAssertThrowsError(try rotateRelease(manifest: manifestFile, archive: archive, installation: original.installationID, request: request))
        let reused = try ProtectedMaintenanceBinding(
            receipt: binding.receipt,
            installationID: original.installationID,
            previousGeneration: 2,
            nextGeneration: 2,
            operation: .uninstall,
            build: 2,
            evidence: .init(removalPlanSHA256: Data(repeating: 8, count: 32))
        )
        try JSONEncoder().encode(reused).write(to: request)
        XCTAssertThrowsError(try removeHelper(installation: original.installationID, generation: 2, uninstall: true, request: request))
        let removal = try ProtectedMaintenanceBinding(
            receipt: .init(id: UUID(), createdAt: Date(timeIntervalSince1970: 223456789)),
            installationID: original.installationID,
            previousGeneration: 2,
            nextGeneration: 2,
            operation: .uninstall,
            build: 2,
            evidence: .init(removalPlanSHA256: Data(repeating: 8, count: 32))
        )
        try JSONEncoder().encode(removal).write(to: request)
        installerEnvironment.journalCheckpoint = { if $0 == "removed" { throw Simulated.interruption } }
        XCTAssertThrowsError(try removeHelper(installation: original.installationID, generation: 2, uninstall: true, request: request))
        installerEnvironment.journalCheckpoint = nil
        try recover(installation: original.installationID, generation: 2)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.root.path))
        let resultURL = directory.appendingPathComponent("Watt-maintenance-result.json")
        let result = try ProtectedMaintenanceBinding.decode(ProtectedHelperRecord.readProtectedFile(at: resultURL, requiredOwner: geteuid()))
        XCTAssertEqual(result, removal)
        let permissions = try FileManager.default.attributesOfItem(atPath: resultURL.path)[.posixPermissions] as? NSNumber
        XCTAssertEqual(permissions?.intValue, 0o644)
    }

    func testSwappedHistoricalGenerationRecordRefusesRotationBeforeHelperReplacement() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let first = try app(directory, build: 1)
        try install(source: first, approval: approve(first, in: directory), rotate: false)
        let original = try record()
        let originalHelper = try Data(contentsOf: installerEnvironment.helperURL)
        let path = installerEnvironment.root.appendingPathComponent("generations/\(original.installationID.uuidString)-1/record.json")
        let changed = try ProtectedHelperRecord(installationID: original.installationID, generation: 1, build: 1,
            appHashes: [Data(repeating: 9, count: 20)], helperHashes: original.helperHashes, maintenanceHashes: original.maintenanceHashes)
        try JSONEncoder().encode(changed).write(to: path)
        let second = try app(directory, build: 2)
        XCTAssertThrowsError(try install(source: second, approval: approve(second, in: directory), rotate: true))
        XCTAssertEqual(try record(), original)
        XCTAssertEqual(try Data(contentsOf: installerEnvironment.helperURL), originalHelper)
        XCTAssertEqual(try ProtectedHelperRecord.read(at: path, requiredOwner: geteuid()), changed)
    }

    func testBoundFullUninstallUsesHistoricalRecordAfterHelperOnlyRemoval() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let source = try app(directory, build: 1)
        try install(source: source, approval: approve(source, in: directory), rotate: false)
        let installed = try record()
        try removeHelper(installation: installed.installationID, generation: installed.generation)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.root.appendingPathComponent("helper-trust.json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.helperURL.path))
        let historicalURL = installerEnvironment.root.appendingPathComponent("generations/\(installed.installationID.uuidString)-1/record.json")
        XCTAssertEqual(try ProtectedHelperRecord.read(at: historicalURL, requiredOwner: geteuid()), installed)
        let binding = try ProtectedMaintenanceBinding(
            receipt: .init(id: UUID(), createdAt: Date(timeIntervalSince1970: 323456789)),
            installationID: installed.installationID,
            previousGeneration: installed.generation,
            nextGeneration: installed.generation,
            operation: .uninstall,
            build: installed.build,
            evidence: .init(removalPlanSHA256: Data(repeating: 4, count: 32))
        )
        let request = directory.appendingPathComponent("request.json")
        try JSONEncoder().encode(binding).write(to: request)
        try removeHelper(installation: installed.installationID, generation: installed.generation, uninstall: true, request: request)
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.root.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.plistURL.path))
        let result = try ProtectedMaintenanceBinding.decode(ProtectedHelperRecord.readProtectedFile(
            at: directory.appendingPathComponent("Watt-maintenance-result.json"), requiredOwner: geteuid()))
        XCTAssertEqual(result, binding)
    }

    func testInstallRefusesTheWrongUserAWritableAncestorAndAForeignHelper() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let source = try app(directory, build: 1)
        let approval = try approve(source, in: directory)
        installerEnvironment.owner = 1
        XCTAssertThrowsError(try install(source: source, approval: approval, rotate: false))
        installerEnvironment.owner = geteuid()
        try FileManager.default.setAttributes([.posixPermissions: 0o777], ofItemAtPath: directory.path)
        XCTAssertThrowsError(try install(source: source, approval: approval, rotate: false))
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        try Data("keep the existing helper".utf8).write(to: installerEnvironment.helperURL)
        XCTAssertThrowsError(try install(source: source, approval: approval, rotate: false))
        XCTAssertEqual(try Data(contentsOf: installerEnvironment.helperURL), Data("keep the existing helper".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: installerEnvironment.root.appendingPathComponent("helper-trust.json").path))
    }

    func testRotationRefusesTheSameBuildAndDiscardRemovesOnlyUncommittedStaging() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let source = try app(directory, build: 2)
        try install(source: source, approval: approve(source, in: directory), rotate: false)
        let installed = try record()
        XCTAssertThrowsError(try install(source: source, approval: approve(source, in: directory), rotate: true))
        XCTAssertEqual(try record(), installed)
        let staging = installerEnvironment.root.appendingPathComponent("release-staging")
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try Data("partial manifest".utf8).write(to: staging.appendingPathComponent("manifest.json"))
        try discardReleaseStage(installation: installed.installationID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staging.path))
        XCTAssertEqual(try record(), installed)
        installerEnvironment.journalCheckpoint = { if $0 == "staged" { throw Simulated.interruption } }
        let newer = try app(directory, build: 3)
        XCTAssertThrowsError(try install(source: newer, approval: approve(newer, in: directory), rotate: true))
        try FileManager.default.createDirectory(at: staging, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        try Data("still staged".utf8).write(to: staging.appendingPathComponent("manifest.json"))
        XCTAssertThrowsError(try discardReleaseStage(installation: installed.installationID))
        XCTAssertEqual(try Data(contentsOf: staging.appendingPathComponent("manifest.json")), Data("still staged".utf8))
        XCTAssertEqual(try record(), installed)
    }

    func testExplicitSameBuildReinstallReplacesAndRefusesDowngradeOrBadSignature() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        let first = try app(directory, build: 1_004_005, marker: 1)
        try install(source: first, approval: approve(first, in: directory), rotate: false)
        let installed = try record()
        let helperBefore = try Data(contentsOf: installerEnvironment.helperURL)
        let same = try app(directory, build: 1_004_005, marker: 2)
        XCTAssertThrowsError(try install(source: same, approval: approve(same, in: directory), rotate: true)) { error in
            XCTAssertEqual(error as? InstallerError, .refused)
        }
        XCTAssertEqual(try record(), installed)
        XCTAssertEqual(try Data(contentsOf: installerEnvironment.helperURL), helperBefore)

        try install(source: same, approval: approve(same, in: directory), rotate: true, allowSameBuild: true)
        let replaced = try record()
        XCTAssertEqual(replaced.installationID, installed.installationID)
        XCTAssertEqual(replaced.generation, 2)
        XCTAssertEqual(replaced.build, 1_004_005)
        XCTAssertNotEqual(replaced.helperHashes, installed.helperHashes)
        let replacedHelper = try Data(contentsOf: same.appendingPathComponent("Contents/MacOS/WattHelper"))
        XCTAssertEqual(try Data(contentsOf: installerEnvironment.helperURL), replacedHelper)

        let older = try app(directory, build: 1_004_004, marker: 1)
        XCTAssertThrowsError(try install(source: older, approval: approve(older, in: directory), rotate: true, allowSameBuild: true)) { error in
            XCTAssertEqual(error as? InstallerError, .olderBuild)
        }
        XCTAssertEqual(try record().generation, 2)
        XCTAssertEqual(try Data(contentsOf: installerEnvironment.helperURL), replacedHelper)

        for build in [UInt64(1_004_006), 1_004_005] {
            let broken = try app(directory, build: build, marker: Int(build))
            try command(FixtureLocations.codeSign, ["--remove-signature", broken.appendingPathComponent("Contents/MacOS/Watt").path])
            XCTAssertThrowsError(try install(source: broken, approval: String(repeating: "ab", count: 32), rotate: true, allowSameBuild: true)) { error in
                guard case ProtectedTrustError.invalidCode = error else {
                    return XCTFail("invalid signature must be refused for build \(build), got \(error)")
                }
            }
        }
        XCTAssertEqual(try record().generation, 2)
        XCTAssertEqual(try Data(contentsOf: installerEnvironment.helperURL), replacedHelper)

        let approval = try approve(same, in: directory)
        installerEnvironment.owner = 1
        XCTAssertThrowsError(try install(source: same, approval: approval, rotate: true, allowSameBuild: true)) { error in
            guard case ProtectedTrustError.administratorRequired = error else {
                return XCTFail("same-build replacement still needs the administrator, got \(error)")
            }
        }
        installerEnvironment.owner = geteuid()
        XCTAssertEqual(try record().generation, 2)
        XCTAssertEqual(try Data(contentsOf: installerEnvironment.helperURL), replacedHelper)
    }

    func testInstallReadsTheRealProcessListBeforePublishingTheRecord() throws {
        let directory = try fixture()
        defer { installerEnvironment = .production; try? FileManager.default.removeItem(at: directory) }
        installerEnvironment.launchd = FixtureCallbacks.ignore
        installerEnvironment.stopped = nil
        let source = try app(directory, build: 1)
        let journal = installerEnvironment.root.appendingPathComponent("installer-journal.json")
        let trust = installerEnvironment.root.appendingPathComponent("helper-trust.json")
        do {
            try install(source: source, approval: approve(source, in: directory), rotate: false)
            XCTAssertEqual(try record().generation, 1)
            XCTAssertFalse(FileManager.default.fileExists(atPath: journal.path))
        } catch {
            // An unreadable process path is not proof that the helper is stopped.
            XCTAssertFalse(FileManager.default.fileExists(atPath: trust.path))
            XCTAssertTrue(FileManager.default.fileExists(atPath: journal.path))
        }
    }

}
