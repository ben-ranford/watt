import AppKit
import Foundation
import Darwin
#if SWIFT_PACKAGE
import WattHelperShared
#endif

/// There is no move-to-Applications window in the app. This is the launch signal
/// for Downloads, Desktop, Documents, iCloud Drive, and App Translocation.
/// It does not open the folder.
@MainActor
enum ApplicationsFolderGuidance {
    static var presenter: ((URL) -> Void)?
    static func presentIfNeeded(bundleURL: URL, home: String = NSHomeDirectory()) {
        guard LaunchPathPolicy.shouldSuggestApplicationsFolder(bundleURL, home: home) else { return }
        presenter?(bundleURL)
    }
}

@MainActor
struct ProductionUpdateComposition {
    let adapter: UpdateAdapter
    let coordinator: ProtectedUpdateCoordinator?

    static func configured(bundle: Bundle = .main, home: String = NSHomeDirectory()) throws -> Self {
        // A bundle in Desktop, Documents, Downloads, or iCloud Drive must not be opened.
        // standardizedFileURL and the staging lock both walk that path with openat.
        if LaunchPathPolicy.isPrivacyProtected(bundle.bundleURL, home: home) { throw ServiceFailure.untrustedIdentity }
        let configuration = try UpdateConfiguration.configured(bundle: bundle)
        let application = bundle.bundleURL.standardizedFileURL
        if LaunchPathPolicy.isPrivacyProtected(application, home: home) { throw ServiceFailure.untrustedIdentity }
        // A configured feed still cannot replace Watt from /tmp or another unsupported folder.
        guard UpdateInstallLocation.isSupported(application, home: home) else { throw ServiceFailure.untrustedIdentity }
        let record = FileManager.default.fileExists(atPath: ProtectedHelperRecord.publicURL.path)
            ? try ProtectedHelperRecord.read() : nil
        if let record {
            guard application == record.applicationURL, let executable = bundle.executableURL else { throw ServiceFailure.untrustedIdentity }
            _ = try HelperTrustPolicy.protectedInstallation(record).verifyExecutable(at: executable, helper: false)
        }
        let support = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                                  appropriateFor: nil, create: true)
        let directory = support.appendingPathComponent("Watt", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        let journal = try AtomicMaintenanceStorage(directory: directory.appendingPathComponent("update-journal", isDirectory: true))
        let driver = try ProductionUpdateInstallationDriver(application: application,
            stagingDirectory: directory.appendingPathComponent("update-staging", isDirectory: true),
            applicationOwnerUID: record == nil ? geteuid() : 0, witness: AuthenticatedUpdateProcessWitness(),
            requiresAdministrator: { _, _ in
                // A protected installation is rotated by the administrator installer.
                // That path re-verifies the Ed25519 manifest and archive sha256, then
                // restarts the helper with the new cdhash. An app with no helper
                // record replaces its own bundle in place.
                record != nil
            })
        let source = try ProductionUpdateSource(manifestURL: configuration.manifestURL,
            artifactURL: configuration.artifactURL, trust: configuration.trust)
        let coordinator = record.map { ProtectedUpdateCoordinator(installation: $0, driver: driver, journal: journal) }
        return Self(adapter: UpdateAdapter(source: source, driver: driver, storage: journal,
            trust: configuration.trust, protectedUpdates: coordinator), coordinator: coordinator)
    }
}

/// With the helper on, the protected copy under /Library/Application Support/Watt
/// is the one that can update and remove itself. A copy anywhere else, such as the
/// Homebrew copy in /Applications, is a separate bundle at a separate path.
enum ManagedCopyPolicy {
    enum Placement: Equatable {
        case noProtectedInstallation
        /// This process runs from the helper's protected copy.
        case managed
        /// Another copy of the exact pinned build. Launch hands over to the protected copy.
        case sameBuildElsewhere(managed: URL)
        /// A copy that does not match the helper's pins, so it cannot hand over.
        case differentBuildElsewhere(managed: URL)
    }

    static func placement(running: URL, managed: URL?, runningMatchesPins: Bool,
                          managedMatchesPins: Bool) -> Placement {
        guard let managed else { return .noProtectedInstallation }
        if samePath(running, managed) { return .managed }
        return runningMatchesPins && managedMatchesPins
            ? .sameBuildElsewhere(managed: managed) : .differentBuildElsewhere(managed: managed)
    }

    static func samePath(_ lhs: URL, _ rhs: URL) -> Bool {
        lhs.standardizedFileURL.path == rhs.standardizedFileURL.path
    }

    static func updateCause(for placement: Placement) -> UpdateUnavailableCause {
        switch placement {
        case .noProtectedInstallation, .managed: return .notConfigured
        case .sameBuildElsewhere: return .helperCopyElsewhere
        case .differentBuildElsewhere: return .helperCopyDiffers
        }
    }

    /// Reads only root-owned protected paths and this bundle. Callers skip this for
    /// a bundle in a privacy-protected folder.
    static func current(bundle: Bundle = .main) -> Placement {
        let running = bundle.bundleURL
        if LaunchPathPolicy.isPrivacyProtected(running) { return .noProtectedInstallation }
        guard FileManager.default.fileExists(atPath: ProtectedHelperRecord.publicURL.path),
              let record = try? ProtectedHelperRecord.read() else { return .noProtectedInstallation }
        let managed = record.applicationURL
        if samePath(running, managed) { return .managed }
        let policy = HelperTrustPolicy.protectedInstallation(record)
        func matches(_ executable: URL?) -> Bool {
            guard let executable else { return false }
            do { _ = try policy.verifyExecutable(at: executable, helper: false); return true } catch { return false }
        }
        return placement(running: running, managed: managed,
                         runningMatchesPins: matches(bundle.executableURL),
                         managedMatchesPins: matches(managed.appendingPathComponent("Contents/MacOS/Watt")))
    }

    /// Opens the protected copy as a new instance and waits until it has launched.
    /// The caller quits only after this returns true. Quitting before the launch
    /// finished dropped the request, so neither copy was left running. If the
    /// protected copy can't be opened, this copy keeps running.
    @MainActor
    static func openManagedCopy(_ managed: URL,
                                open: @MainActor (URL) async throws -> Void = launchNewInstance) async -> Bool {
        guard FileManager.default.fileExists(atPath: managed.path) else { return false }
        do { try await open(managed); return true } catch { return false }
    }

    @MainActor
    static func launchNewInstance(_ url: URL) async throws {
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        configuration.activates = false
        _ = try await NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }
}

/// Folders the updater will replace in place.
/// `/Applications`, `~/Applications`, and the helper's protected copy can update.
/// `/tmp` and every other folder cannot, including a supported folder that is
/// world-writable. A privacy-protected path is classified without opening it.
enum UpdateInstallLocation {
    static func isSupported(_ url: URL, home: String = NSHomeDirectory(),
                            modeAtPath: (String) -> UInt32? = liveMode) -> Bool {
        guard url.isFileURL, url.path.hasPrefix("/") else { return false }
        let path = normalized(url.path)
        let parts = components(path)
        guard let leaf = parts.last?.lowercased(), leaf.hasSuffix(".app"), parts.count >= 2,
              !parts.contains(where: { $0 == "." || $0 == ".." }) else { return false }
        if LaunchPathPolicy.isTranslocated(path: path) || LaunchPathPolicy.isPrivacyProtected(path: path, home: home) {
            return false
        }
        guard allowlisted(parts, home: home) else { return false }
        var built = ""
        for part in parts {
            built += "/" + part
            guard let mode = modeAtPath(built), !isUnsafe(mode) else { return false }
        }
        return true
    }

    private static func liveMode(_ path: String) -> UInt32? {
        var info = stat()
        guard lstat(path, &info) == 0 else { return nil }
        return UInt32(info.st_mode)
    }

    /// Other-write, including the sticky `/tmp` mode, or a symlink the updater will not follow.
    private static func isUnsafe(_ mode: UInt32) -> Bool {
        mode & UInt32(S_IFMT) == UInt32(S_IFLNK) || mode & 0o002 != 0
    }

    private static func allowlisted(_ parts: [String], home: String) -> Bool {
        if parts[0].caseInsensitiveCompare("Applications") == .orderedSame { return true }
        let homeParts = components(normalized(home))
        if parts.count >= homeParts.count + 2,
           zip(parts, homeParts).allSatisfy({ $0.0.caseInsensitiveCompare($0.1) == .orderedSame }),
           parts[homeParts.count].caseInsensitiveCompare("Applications") == .orderedSame {
            return true
        }
        let protected = ["Library", "Application Support", "Watt", "generations"]
        return parts.count >= protected.count + 2
            && zip(parts, protected).allSatisfy({ $0.0.caseInsensitiveCompare($0.1) == .orderedSame })
    }

    /// `/tmp` is a symlink to `/private/tmp`. Treat both as the real directory.
    private static func normalized(_ path: String) -> String {
        var path = path
        if path.count > 1, path.hasSuffix("/") { path.removeLast() }
        if path == "/tmp" || path.hasPrefix("/tmp/") { path = "/private" + path }
        return path
    }

    private static func components(_ path: String) -> [String] {
        path.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
    }
}

/// Why Check for Updates is unavailable. Each cause has its own next step.
enum UpdateUnavailableCause: Equatable, Sendable, CaseIterable {
    case notConfigured
    case unsupportedLocation
    case privacyProtectedFolder
    case helperCopyElsewhere
    case helperCopyDiffers

    var message: String {
        switch self {
        case .notConfigured: return "Updates aren’t configured in this build."
        case .unsupportedLocation: return "Watt? can’t install updates from this folder. Move it to the Applications folder and open it from there."
        case .privacyProtectedFolder: return "Move Watt? to Applications to get updates."
        case .helperCopyElsewhere: return "Updates run from the copy the helper uses. Quit Watt? and open it again to switch to that copy."
        case .helperCopyDiffers: return "This copy of Watt? doesn’t match the copy the helper uses. Turn on the helper in Settings to switch to this copy."
        }
    }

    /// `nil` means this copy can check. A missing feed stays "not configured" even
    /// when the folder is also one the updater will not replace.
    static func resolving(updatesConfigured: Bool, locationSupported: Bool, privacyProtected: Bool,
                          placement: ManagedCopyPolicy.Placement) -> UpdateUnavailableCause? {
        if privacyProtected { return .privacyProtectedFolder }
        switch placement {
        case .sameBuildElsewhere: return .helperCopyElsewhere
        case .differentBuildElsewhere: return .helperCopyDiffers
        case .noProtectedInstallation, .managed:
            if !updatesConfigured { return .notConfigured }
            if !locationSupported { return .unsupportedLocation }
            return nil
        }
    }
}
