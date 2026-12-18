import AppKit
import Darwin
#if SWIFT_PACKAGE
import WattHelperShared
#endif
#if canImport(WattMaintenanceShared)
import WattMaintenanceShared
#endif

/// Published builds store the marketing version in `CFBundleVersion` as
/// `MAJOR * 1_000_000 + MINOR * 1_000 + PATCH`. The update offer shows that
/// version. A build that is not in that shape keeps its decimal form so
/// fixture tokens such as "2" stay stable.
enum UpdateVersionDisplay {
    static func marketing(build: UInt64) -> String {
        let major = build / 1_000_000
        let minor = (build / 1_000) % 1_000
        let patch = build % 1_000
        guard major >= 1 else { return String(build) }
        return "\(major).\(minor).\(patch)"
    }
}

/// Another copy of this app. The current process is never one of these.
struct AppInstance: Equatable, Sendable {
    let processIdentifier: Int32
    let bundleIdentifier: String
}

struct SingleInstanceOutcome: Equatable, Sendable {
    var stopped: [Int32] = []
    var activated: Int32?
    var terminatedSelf = false
    /// An App Intents launch left every running copy in place.
    var deferredForIntent = false
}

@MainActor
protocol AppInstanceRegistry {
    func runningInstances(bundleIdentifier: String) -> [AppInstance]
    /// CFBundleVersion of this process. Nil when it cannot be read.
    func currentBundleVersion() -> UInt64?
    /// CFBundleVersion from that instance's bundle. Nil when it cannot be read.
    func bundleVersion(of instance: AppInstance) -> UInt64?
    /// Asks the instance to quit. Returns true only when it is no longer running.
    func requestTermination(_ instance: AppInstance) -> Bool
    /// Ends an instance that ignored the quit request.
    func forceTermination(_ instance: AppInstance) -> Bool
    /// Brings an existing instance forward and asks it to show its panel.
    func activate(_ instance: AppInstance)
    /// Quits the process that is deciding. Used when another copy should stay.
    func terminateCurrentProcess()
    /// Bundle location of that instance. Nil when it cannot be read.
    func bundleURL(of instance: AppInstance) -> URL?
}

extension AppInstanceRegistry {
    func bundleURL(of instance: AppInstance) -> URL? { nil }
}

/// A new Watt replaces only an older copy of the same bundle id.
/// A same or newer copy is left running, brought forward, and this process quits.
/// A build that cannot be read counts as same-or-newer, so this process yields.
enum SingleInstanceClaim {
    /// Production entry. Runs after launch so the handshake parent has already
    /// left its pipe wait before this process asks it to quit.
    @MainActor
    @discardableResult
    static func becomeOnlyInstance(managedBundle: URL? = nil, intentLaunch: Bool = false) -> SingleInstanceOutcome {
        let successor = ProcessInfo.processInfo.arguments.contains(UpdateInstallRelaunch.argument)
        return becomeOnlyInstance(bundleIdentifier: Bundle.main.bundleIdentifier ?? "",
                           currentProcessIdentifier: getpid(),
                           registry: RunningApplicationRegistry(),
                           managedBundle: managedBundle,
                           intentLaunch: intentLaunch, updateSuccessor: successor)
    }

    @MainActor
    @discardableResult
    static func becomeOnlyInstance(bundleIdentifier: String,
                                   currentProcessIdentifier: Int32,
                                   registry: any AppInstanceRegistry,
                                   managedBundle: URL? = nil,
                                   intentLaunch: Bool = false,
                                   updateSuccessor: Bool = false) -> SingleInstanceOutcome {
        guard !bundleIdentifier.isEmpty, currentProcessIdentifier > 0 else { return SingleInstanceOutcome() }
        let others = registry.runningInstances(bundleIdentifier: bundleIdentifier).filter {
            $0.bundleIdentifier == bundleIdentifier && $0.processIdentifier > 0
                && $0.processIdentifier != currentProcessIdentifier
        }
        // linkd starts a second copy to run a shortcut. Quitting either copy
        // drops the process LinkDaemon registered, and activating the survivor
        // posts the reopen that opens Settings. Leave both processes alone.
        if intentLaunch, !others.isEmpty {
            return SingleInstanceOutcome(deferredForIntent: true)
        }
        let current = registry.currentBundleVersion()
        var outcome = SingleInstanceOutcome()
        var keepers: [AppInstance] = []
        for instance in others {
            let version = registry.bundleVersion(of: instance)
            // After an in-place swap the predecessor's on-disk build is the new one,
            // so it looks like a peer. The successor stays and asks that copy to leave.
            let sameBuildHandoff = updateSuccessor && version == current && version != nil
            if isOlder(version, than: current) || sameBuildHandoff
                || yieldsToManagedCopy(registry.bundleURL(of: instance), build: version,
                                       managedBundle: managedBundle, currentBuild: current) {
                if registry.requestTermination(instance) || registry.forceTermination(instance) {
                    outcome.stopped.append(instance.processIdentifier)
                }
            } else {
                keepers.append(instance)
            }
        }
        if let keeper = preferredKeeper(keepers, version: { registry.bundleVersion(of: $0) }) {
            registry.activate(keeper)
            outcome.activated = keeper.processIdentifier
            registry.terminateCurrentProcess()
            outcome.terminatedSelf = true
        }
        return outcome
    }

    /// The helper's protected copy (`managedBundle`, set only when this process is that
    /// copy) replaces a copy of the same or an older build running from anywhere else.
    /// Unknown locations or builds never count.
    static func yieldsToManagedCopy(_ other: URL?, build: UInt64?, managedBundle: URL?,
                                    currentBuild: UInt64?) -> Bool {
        guard let managedBundle, let other, let build, let currentBuild else { return false }
        return other.standardizedFileURL.path != managedBundle.standardizedFileURL.path && build <= currentBuild
    }

    /// True only when both builds are known and the other one is strictly older.
    static func isOlder(_ other: UInt64?, than current: UInt64?) -> Bool {
        guard let other, let current else { return false }
        return other < current
    }

    /// Highest known build wins. An unreadable build loses to a known one.
    /// Equal builds keep the lower pid, the copy that was already running.
    static func preferredKeeper(_ instances: [AppInstance], version: (AppInstance) -> UInt64?) -> AppInstance? {
        instances.min { lhs, rhs in
            switch (version(lhs), version(rhs)) {
            case let (left?, right?) where left != right:
                return left > right
            case (.some, .none):
                return true
            case (.none, .some):
                return false
            default:
                return lhs.processIdentifier < rhs.processIdentifier
            }
        }
    }
}

/// CFBundleVersion from a bundle's Info.plist. Missing or non-numeric values are nil.
enum BundleBuildNumber {
    static func read(bundleURL: URL, home: String = NSHomeDirectory()) -> UInt64? {
        if LaunchPathPolicy.isPrivacyProtected(bundleURL, home: home) { return nil }
        let plistURL = bundleURL.appendingPathComponent("Contents/Info.plist")
        if LaunchPathPolicy.isPrivacyProtected(plistURL, home: home) { return nil }
        guard let data = try? Data(contentsOf: plistURL),
              let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: Any] else {
            return nil
        }
        return parse(plist["CFBundleVersion"])
    }

    static func parse(_ value: Any?) -> UInt64? {
        let text: String?
        switch value {
        case let string as String:
            text = string
        case let number as NSNumber:
            text = number.stringValue
        default:
            text = nil
        }
        guard let text, !text.isEmpty, text.utf8.allSatisfy({ (48...57).contains($0) }),
              text.first != "0", let build = UInt64(text), build > 0 else { return nil }
        return build
    }
}

@MainActor
struct RunningApplicationRegistry: AppInstanceRegistry {
    var settleTimeout: TimeInterval = 1.5

    func runningInstances(bundleIdentifier: String) -> [AppInstance] {
        NSRunningApplication.runningApplications(withBundleIdentifier: bundleIdentifier).map {
            AppInstance(processIdentifier: $0.processIdentifier, bundleIdentifier: bundleIdentifier)
        }
    }

    func currentBundleVersion() -> UInt64? {
        BundleBuildNumber.read(bundleURL: Bundle.main.bundleURL)
    }

    func bundleVersion(of instance: AppInstance) -> UInt64? {
        guard let bundleURL = runningApplication(instance)?.bundleURL else { return nil }
        return BundleBuildNumber.read(bundleURL: bundleURL)
    }

    func requestTermination(_ instance: AppInstance) -> Bool {
        guard let application = runningApplication(instance) else { return true }
        application.terminate()
        let deadline = Date().addingTimeInterval(settleTimeout)
        while Date() < deadline {
            if application.isTerminated { return true }
            RunLoop.current.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
        return application.isTerminated
    }

    func bundleURL(of instance: AppInstance) -> URL? {
        runningApplication(instance)?.bundleURL
    }

    func forceTermination(_ instance: AppInstance) -> Bool {
        guard let application = runningApplication(instance) else { return true }
        return application.forceTerminate()
    }

    func activate(_ instance: AppInstance) {
        guard let application = runningApplication(instance) else { return }
        application.activate(options: [.activateAllWindows])
        postReopen(processIdentifier: instance.processIdentifier)
    }

    func terminateCurrentProcess() {
        NSApp.terminate(nil)
    }

    /// `applicationShouldHandleReopen` is what shows the running app's panel.
    /// Core event 'aevt' / 'rapp' is kAEReopenApplication.
    private func postReopen(processIdentifier: Int32) {
        let target = NSAppleEventDescriptor(processIdentifier: processIdentifier)
        let event = NSAppleEventDescriptor(
            eventClass: AEEventClass(0x61657674),
            eventID: AEEventID(0x72617070),
            targetDescriptor: target,
            returnID: -1,
            transactionID: 0
        )
        try? event.sendEvent(options: .noReply, timeout: 1)
    }

    private func runningApplication(_ instance: AppInstance) -> NSRunningApplication? {
        NSRunningApplication.runningApplications(withBundleIdentifier: instance.bundleIdentifier)
            .first { $0.processIdentifier == instance.processIdentifier }
    }
}

/// The process that opened this one. The new copy reads the pid from its launch
/// arguments and does not create a menu bar item while that process is still running.
enum RelaunchPredecessor {
    static let argument = UpdateInstallRelaunch.predecessorArgument

    static func launchArguments(pid: Int32) -> [String] {
        guard pid > 1 else { return [] }
        return [argument, String(pid)]
    }

    /// Nil for an ordinary launch, a missing value, or this process's own pid.
    static func pid(in arguments: [String], currentPID: Int32) -> Int32? {
        guard let index = arguments.firstIndex(of: argument) else { return nil }
        let valueIndex = arguments.index(after: index)
        guard valueIndex < arguments.endIndex else { return nil }
        let raw = arguments[valueIndex]
        guard let pid = Int32(raw), pid > 1, pid != currentPID, String(pid) == raw else { return nil }
        return pid
    }
}

/// Fixture and capture launches. An update relaunch carries predecessor and
/// restore arguments and must stay on the production path so it still installs
/// the menu bar item.
enum LaunchMode {
    static let loginLaunchArgument = "--watt-login-launch"

    static func isHarness(_ arguments: [String]) -> Bool {
        let ignored: Set<String> = [
            RelaunchPredecessor.argument,
            UpdateInstallRelaunch.argument,
            loginLaunchArgument,
            "--watt-update-handshake"
        ]
        return arguments.dropFirst().contains { token in
            token.hasPrefix("--watt-") && !ignored.contains(token)
        }
    }
}

enum StatusItemLaunchAction: Equatable {
    case wait
    case create
}

/// The menu bar item is created once launch has finished and the process that
/// relaunched us has exited. Creating it earlier leaves a button that keeps
/// updating on an item the menu bar never shows.
enum StatusItemLaunchGate {
    static func action(launchFinished: Bool, predecessorPID: Int32?, predecessorIsRunning: Bool) -> StatusItemLaunchAction {
        guard launchFinished else { return .wait }
        if let predecessorPID, predecessorPID > 1, predecessorIsRunning {
            return .wait
        }
        return .create
    }
}

enum StatusItemLaunchTiming {
    static let predecessorPollInterval: Duration = .milliseconds(250)
    static let predecessorPollTolerance: Duration = .milliseconds(25)
    static let predecessorWaitLimit: Duration = .seconds(30)
    static let predecessorPollAttempts = 120
    /// Hosts whose status bar window is still zero-height at launch.
    static let menuBarSettleNanoseconds: UInt64 = 500_000_000
}

/// `kill(pid, 0)` with `ESRCH` is how the relaunched copy sees the old process exit.
enum ProcessLifetime {
    static func isRunning(_ pid: Int32) -> Bool {
        guard pid > 1 else { return false }
        if kill(pid, 0) == 0 { return true }
        return errno != ESRCH
    }
}

@MainActor
enum StatusItemLaunchSequence {
    /// Polls until the predecessor has exited, then calls `install` once.
    /// If that process still looks alive when the pause budget runs out, `install`
    /// still runs. A reused pid must not leave Watt without a menu bar item.
    /// Waiting on the main thread here would deadlock: the predecessor is
    /// blocked in `openApplication` until this process finishes launching.
    static func run(
        launchFinished: Bool,
        predecessorPID: Int32?,
        maxPauses: Int,
        isRunning: @escaping @MainActor (Int32) -> Bool,
        now: @escaping @MainActor () -> ContinuousClock.Instant = { .now },
        pause: @escaping @MainActor (ContinuousClock.Instant, Duration) async -> Void,
        install: @escaping @MainActor () -> Void
    ) async {
        guard launchFinished, !Task.isCancelled else { return }
        let deadline = now().advanced(by: StatusItemLaunchTiming.predecessorWaitLimit)
        var pauses = 0
        while let predecessorPID, predecessorPID > 1, pauses < maxPauses, !Task.isCancelled,
              now() < deadline, isRunning(predecessorPID) {
            let wake = min(now().advanced(by: StatusItemLaunchTiming.predecessorPollInterval), deadline)
            let tolerance = min(StatusItemLaunchTiming.predecessorPollTolerance, wake.duration(to: deadline))
            pauses += 1
            await pause(wake, tolerance)
        }
        guard !Task.isCancelled else { return }
        install()
    }
}

/// Which single menu bar item a launch creates.
///
/// A production launch installs one AppKit status item and does not build
/// `MenuBarExtra`. Leaving that scene in place with `isInserted` false still
/// creates a status item. SwiftUI then hides it, and macOS stores the hide as
/// `NSStatusItem VisibleCC Item-0` (older systems use `NSStatusItem Visible Item-0`).
/// The AppKit item is created later, AppKit assigns the same automatic name,
/// and the item comes back hidden on every launch. Setting the autosave name
/// to nil does not opt out: the property is null-resettable, so `Item-0` returns.
///
/// Harness launches keep `MenuBarExtra` and do not install the AppKit item.
enum MenuBarItemLaunch: Equatable {
    case appKit
    case menuBarExtra

    static func plan(isHarnessLaunch: Bool) -> Self {
        isHarnessLaunch ? .menuBarExtra : .appKit
    }
}

/// Stable autosave name for the production status item.
///
/// `Item-0` and `Item-1` are the automatic names a removed or hidden
/// MenuBarExtra left behind. Those visibility keys are removed before the
/// item is created. A later 0 stored for `name` is the system
/// "Allow in the Menu Bar" choice. It is not cleared, and the item is not
/// forced back on.
enum StatusItemAutosave {
    static let name = "WattStatusItem"
    /// A launch that built both items used Item-0 and Item-1. Two further
    /// names cover an overlapped relaunch that allocated more before exit.
    static let automaticNames: [String] = (0..<4).map { "Item-\($0)" }

    static func visibleKey(_ autosaveName: String) -> String {
        "NSStatusItem Visible \(autosaveName)"
    }

    static func controlCenterKey(_ autosaveName: String) -> String {
        "NSStatusItem VisibleCC \(autosaveName)"
    }

    static func visibilityKeys(_ autosaveName: String) -> [String] {
        [visibleKey(autosaveName), controlCenterKey(autosaveName)]
    }

    static var automaticVisibilityKeys: [String] {
        automaticNames.flatMap(visibilityKeys)
    }
}

/// Reads and removes status-item visibility keys. Callers pass the app's
/// defaults in production and an in-memory stand-in in tests.
@MainActor
final class StatusItemPreferences {
    private let read: @MainActor (String) -> Any?
    private let remove: @MainActor (String) -> Void

    init(read: @escaping @MainActor (String) -> Any?, remove: @escaping @MainActor (String) -> Void) {
        self.read = read
        self.remove = remove
    }

    func value(forKey key: String) -> Any? { read(key) }

    func removeValue(forKey key: String) { remove(key) }

    static func standard() -> StatusItemPreferences {
        StatusItemPreferences(
            read: { UserDefaults.standard.object(forKey: $0) },
            remove: { UserDefaults.standard.removeObject(forKey: $0) }
        )
    }
}

enum StatusItemVisibilityMigration {
    /// Missing means shown. Only an explicit 0 or false is a hide. `bool(forKey:)`
    /// cannot be used here: it returns false when the key is absent.
    static func isExplicitlyHidden(_ value: Any?) -> Bool {
        guard let value else { return false }
        if let flag = value as? Bool {
            return flag == false
        }
        if let number = value as? NSNumber {
            return number.intValue == 0
        }
        if let number = value as? Int {
            return number == 0
        }
        return false
    }

    @MainActor
    static func removeAutomaticKeys(from preferences: StatusItemPreferences) {
        for key in StatusItemAutosave.automaticVisibilityKeys {
            preferences.removeValue(forKey: key)
        }
    }

    @MainActor
    static func isNameHidden(_ name: String, in preferences: StatusItemPreferences) -> Bool {
        StatusItemAutosave.visibilityKeys(name).contains { key in
            isExplicitlyHidden(preferences.value(forKey: key))
        }
    }
}

struct StatusItemVisibilityDecision: Equatable {
    var autosaveName: String
    var makeVisible: Bool

    static var shown: Self {
        Self(autosaveName: StatusItemAutosave.name, makeVisible: true)
    }

    /// Clears automatic-name visibility, then honours a hide already stored
    /// for the stable name. The cleared keys are not copied onto that name.
    @MainActor
    static func make(from preferences: StatusItemPreferences) -> Self {
        StatusItemVisibilityMigration.removeAutomaticKeys(from: preferences)
        let hidden = StatusItemVisibilityMigration.isNameHidden(StatusItemAutosave.name, in: preferences)
        return Self(autosaveName: StatusItemAutosave.name, makeVisible: !hidden)
    }
}

@MainActor
protocol StatusItemPresenting: AnyObject {
    var isVisible: Bool { get set }
    /// The AppKit property is null-resettable, so the protocol cannot witness
    /// `String?`. Callers set an explicit name and read it back through this pair.
    func setAutosaveName(_ name: String)
    func currentAutosaveName() -> String
}

@MainActor
extension NSStatusItem: StatusItemPresenting {
    func setAutosaveName(_ name: String) {
        autosaveName = name
    }

    func currentAutosaveName() -> String {
        // Null-resettable: some SDKs import the getter as String and some as
        // String?. An empty result means AppKit has not kept the name we set.
        let name: String? = autosaveName
        return name ?? ""
    }
}

/// Applies a visibility decision. The autosave name is set first so the
/// visibility write is stored for that name, not for a leftover `Item-0`.
@MainActor
enum StatusItemPresentation {
    static func apply(_ decision: StatusItemVisibilityDecision, to item: some StatusItemPresenting) {
        item.setAutosaveName(decision.autosaveName)
        if item.isVisible != decision.makeVisible {
            item.isVisible = decision.makeVisible
        }
    }
}

/// Holds the one menu bar item for as long as this object lives.
/// A second `claim` is ignored.
@MainActor
final class StatusItemOwner<Item: StatusItemPresenting> {
    private(set) var item: Item?

    var retainsItem: Bool { item != nil }

    func claim(_ created: Item, decision: StatusItemVisibilityDecision = .shown) {
        guard item == nil else { return }
        StatusItemPresentation.apply(decision, to: created)
        item = created
    }

    func release() {
        item = nil
    }
}

/// Windows a background install must not quit through. The panel and Settings
/// are written into the relaunch snapshot, so they are not in this list.
enum BackgroundInstallWindow {
    static func blocks(title: String, identifier: String?) -> Bool {
        switch title {
        case "Software Update", "Watt? Update", "Watt? Setup", "What’s New", "What's New",
             "Export Helper Diagnostic":
            return true
        default:
            break
        }
        guard let identifier else { return false }
        switch identifier {
        case "onboarding", "watt.onboarding", "software-update", "watt.software-update", "update", "whats-new":
            return true
        default:
            return identifier.hasSuffix(".onboarding")
        }
    }
}

/// Panel and Settings as they were when an update install began.
struct UpdateInterfaceSnapshot: Codable, Equatable, Sendable {
    var panelOpen: Bool
    var settingsOpen: Bool
}

/// Separate from `preferences.v1`. A normal launch clears it without opening anything.
@MainActor
enum UpdateInterfaceStore {
    static let key = "update.interface.v1"

    static func write(_ snapshot: UpdateInterfaceSnapshot, to storage: any PreferenceStorage) throws {
        try storage.write(JSONEncoder().encode(snapshot), key: key)
    }

    /// Returns the snapshot only when this launch is the one that follows an update.
    /// Either way the stored snapshot is cleared, so a later ordinary launch does not replay it.
    static func take(relaunch: Bool, from storage: any PreferenceStorage) -> UpdateInterfaceSnapshot? {
        let data = try? storage.read(key: key)
        if data != nil { try? storage.write(Data(), key: key) }
        guard relaunch, let data, !data.isEmpty,
              let snapshot = try? JSONDecoder().decode(UpdateInterfaceSnapshot.self, from: data) else { return nil }
        return snapshot
    }
}

/// A finished update handoff quits this process. A confirm-quit prompt must not cancel it.
enum UpdateHandoffQuit {
    static func reply(handoffRequiresQuit: Bool, confirmationAllowsQuit: Bool) -> NSApplication.TerminateReply {
        if handoffRequiresQuit { return .terminateNow }
        return confirmationAllowsQuit ? .terminateNow : .terminateCancel
    }
}
