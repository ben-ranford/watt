import Foundation
import XCTest
@testable import Watt
#if SWIFT_PACKAGE
@testable import WattHelperInstaller
#endif

@MainActor
final class HelperInstallerCommandTests: XCTestCase {
    func testActualCoordinatorExportArgumentsParseWithoutPrivilegeOrEffects() throws {
        let package = URL(fileURLWithPath: FixtureLocations.path("Users", "example", "Update package's files"))
        let arguments = ProtectedUpdateCoordinator.administratorArguments(package: package)
        XCTAssertEqual(try InstallerCommand.parse(arguments), .release(installation: nil,
            manifest: package.appendingPathComponent("manifest.json"),
            archive: package.appendingPathComponent("release.tar"),
            request: package.appendingPathComponent("request.json")))
        let options = stride(from: 1, to: arguments.count, by: 2).map { Array(arguments[$0...($0 + 1)]) }
        let reordered = [arguments[0]] + options.reversed().flatMap { $0 }
        XCTAssertEqual(try InstallerCommand.parse(reordered), try InstallerCommand.parse(arguments))
    }

    func testDuplicateUnknownMissingAndMixedOperationFlagsAreRejected() throws {
        let valid = ["--rotate-release", "--manifest", FixtureLocations.manifest, "--archive", FixtureLocations.archive, "--request", FixtureLocations.request]
        for invalid in [
            valid + ["--request", FixtureLocations.path("other.json")],
            valid + ["--destination", FixtureLocations.path("Library", "foreign")],
            Array(valid.dropLast()),
            ["--rotate-release", "--manifest", "--archive", FixtureLocations.archive, "--request", FixtureLocations.request],
            ["--rotate-release", "--manifest", FixtureLocations.manifest, "--archive", FixtureLocations.archive],
            ["--rotate-release", "--manifest", "relative.json", "--archive", FixtureLocations.archive, "--request", FixtureLocations.request],
            ["--uninstall", "--request", FixtureLocations.request, "--generation", "1"],
            ["--recover", "--request", FixtureLocations.request],
            ["--remove-helper", "--request", FixtureLocations.request]
        ] {
            XCTAssertThrowsError(try InstallerCommand.parse(invalid), invalid.joined(separator: " "))
        }
    }

    func testExplicitInstallationAndRemovalFlagsAreOrderIndependent() throws {
        let id = UUID()
        XCTAssertEqual(try InstallerCommand.parse(["--rotate-release", "--request", FixtureLocations.request, "--archive", FixtureLocations.archive,
                                                  "--installation", id.uuidString, "--manifest", FixtureLocations.manifest]),
            .release(installation: id, manifest: URL(fileURLWithPath: FixtureLocations.manifest), archive: URL(fileURLWithPath: FixtureLocations.archive), request: URL(fileURLWithPath: FixtureLocations.request)))
        XCTAssertEqual(try InstallerCommand.parse(["--uninstall", "--request", FixtureLocations.request, "--generation", "2", "--installation", id.uuidString]),
            .remove(installation: id, generation: 2, uninstall: true, request: URL(fileURLWithPath: FixtureLocations.request)))
        XCTAssertEqual(try InstallerCommand.parse(["--recover", "--generation", "2", "--installation", id.uuidString]),
                       .recover(installation: id, generation: 2))
    }
    func testDocumentedCommandsRejectMalformedValues() throws {
        let id = UUID().uuidString
        let key = Data(repeating: 7, count: 32).base64EncodedString()
        XCTAssertEqual(try InstallerCommand.parse(["--preflight", "--source", FixtureLocations.installedApp]),
                       .preflight(URL(fileURLWithPath: FixtureLocations.installedApp)))
        XCTAssertThrowsError(try InstallerCommand.parse(["--preflight", "--source", "Watt.app"]))
        let approval = String(repeating: "ab", count: 32)
        XCTAssertEqual(
            try InstallerCommand.parse(["--bootstrap-reviewed", "--source", FixtureLocations.installedApp, "--approval", approval]),
            .reviewed(source: URL(fileURLWithPath: FixtureLocations.installedApp), approval: approval, rotate: false, allowSameBuild: false)
        )
        XCTAssertEqual(
            try InstallerCommand.parse(["--rotate-reviewed", "--approval", approval, "--source", FixtureLocations.installedApp]),
            .reviewed(source: URL(fileURLWithPath: FixtureLocations.installedApp), approval: approval, rotate: true, allowSameBuild: false)
        )
        XCTAssertEqual(
            try InstallerCommand.parse(["--replace-reviewed", "--approval", approval, "--source", FixtureLocations.installedApp]),
            .reviewed(source: URL(fileURLWithPath: FixtureLocations.installedApp), approval: approval, rotate: true, allowSameBuild: true)
        )
        XCTAssertThrowsError(try InstallerCommand.parse(["--rotate-reviewed", "--source", FixtureLocations.installedApp, "--approval", approval.uppercased()]))
        XCTAssertThrowsError(try InstallerCommand.parse(["--bootstrap-reviewed", "--source", FixtureLocations.installedApp, "--approval", String(repeating: "a", count: 63)]))
        XCTAssertEqual(
            try InstallerCommand.parse(["--provision-release-key", "--public-key", key, "--identity", "io.github.ben-ranford.watt", "--installation", id]),
            .provision(installation: try XCTUnwrap(UUID(uuidString: id)), identity: "io.github.ben-ranford.watt", key: Data(repeating: 7, count: 32))
        )
        XCTAssertThrowsError(try InstallerCommand.parse(["--provision-release-key", "--installation", id, "--identity", "io.github.ben-ranford.watt", "--public-key", Data(repeating: 7, count: 31).base64EncodedString()]))
        XCTAssertEqual(
            try InstallerCommand.parse(["--discard-release-stage", "--installation", id]),
            .discard(installation: try XCTUnwrap(UUID(uuidString: id)))
        )
        XCTAssertThrowsError(try InstallerCommand.parse(["--recover", "--installation", id, "--generation", "0"]))
        XCTAssertThrowsError(try InstallerCommand.parse(["--remove-helper", "--installation", id, "--generation", "1", "--request", FixtureLocations.request]))
        XCTAssertThrowsError(try InstallerCommand.parse(["--rotate-release", "--manifest", FixtureLocations.manifest, "--archive", FixtureLocations.archive]))
        XCTAssertThrowsError(try InstallerCommand.parse(["--preflight", "--source", FixtureLocations.installedApp, "--extra", String(repeating: "x", count: 40_000)]))
    }

    func testActualUninstallExportKeepsHistoricalInstallationCoordinates() throws {
        let installation = UUID()
        let request = URL(fileURLWithPath: FixtureLocations.path("Users", "example", "Removal package", "request.json"))
        let arguments = ProductionRemovalComposition.administratorArguments(installationID: installation, generation: 4, request: request)
        XCTAssertEqual(try InstallerCommand.parse(arguments),
                       .remove(installation: installation, generation: 4, uninstall: true, request: request))
    }

}
