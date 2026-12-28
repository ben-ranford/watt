import AppKit
import Combine
import CoreServices
import ServiceManagement
import SwiftUI
import UserNotifications
#if SWIFT_PACKAGE
import WattHelperShared
#endif
#if canImport(WattMaintenanceShared)
import WattMaintenanceShared
#endif

/// Launch, including the process opened after a helper upgrade, asks the helper
/// that is already installed. An answering helper stores Components on.
@MainActor
enum LaunchComponentsReconcile {
    static func reconcile(setup: SettingsHelperSetup, preferences: PreferencesStore) async {
        await setup.probeForMenuBar(preferences: preferences)
    }
}

/// Connects a helper that was installed after this process started.
@MainActor
enum InstalledHelperAdoption {
    static func adopt(into router: AppRouter, powerStore: PowerReadingStore?,
                      preferences: PreferencesStore? = nil) async -> ServiceFailure? {
        let helper: ProductionHelperComposition
        do { helper = try ProductionHelperComposition.adoptInstalled() }
        catch { return (error as? ServiceFailure) ?? .untrustedIdentity }
        router.retireHelperConnection()
        router.helperChangedAfterUpdate = helper.hasPendingUpdate
        router.settingsHelperSetup.service = helper.service
        router.lowPowerMode?.attachHelper(helper.lowPowerModeHelper)
        router.settingsHelperSetup.configureRepair(receipt: helper.updateReceipt, pending: helper.hasPendingUpdate)
        router.settingsHelperSetup.captureDiagnostic = {
            await HelperDiagnosticExport.present(transport: helper.transport)
        }
        var helperRemovalReceipt: OperationReceipt?
        router.removeInstalledHelper = {
            let receipt = helperRemovalReceipt ?? helper.removalReceipt()
            helperRemovalReceipt = receipt
            let result = await helper.service.remove(receipt: receipt)
            if case .verifiedAbsent = result { helperRemovalReceipt = nil }
            return result
        }
        configureRetirement(of: helper, router: router, powerStore: powerStore)
        powerStore?.attachComponentTelemetry(ProductionHelperTelemetry(transport: helper.transport))
        helper.transport.onInvalidated = { [weak powerStore, weak service = helper.service] in
            service?.connectionLost()
            powerStore?.invalidateComponents()
        }
        helper.transport.onResponsiveness = { [weak router] responding in
            router?.settingsHelperSetup.noteHelperResponding(responding)
        }
        if let preferences {
            router.settingsHelperSetup.armComponentsOptIn(preferences)
        }
        await router.settingsHelperSetup.refreshStatus(preferences: preferences)
        return nil
    }

    /// A verified protected removal ends the old trust generation. An enrolled
    /// certificate helper instead keeps its driver for ServiceManagement registration.
    static func configureRetirement(of helper: ProductionHelperComposition,
                                    router: AppRouter, powerStore: PowerReadingStore?) {
        guard helper.usesAdministratorInstaller else { return }
        router.retireInstalledHelper = { [weak router, weak powerStore] in
            helper.transport.onInvalidated = nil
            helper.transport.onResponsiveness = nil
            helper.transport.invalidate()
            powerStore?.detachComponentTelemetry()
            router?.lowPowerMode?.attachHelper(nil)
            router?.removeInstalledHelper = nil
            router?.helperChangedAfterUpdate = { false }
            router?.settingsHelperSetup.releaseAdministratorHelper()
        }
    }
}

/// SceneBuilder can omit a scene only for an availability check. A runtime
/// branch has to be a different App, chosen before SwiftUI builds the graph.
/// Production therefore never contains MenuBarExtra. Harness launches do.
@main
enum WattEntry {
    static func main() {
        let harness = LaunchMode.isHarness(ProcessInfo.processInfo.arguments)
        let menuBarExtra = MenuBarItemLaunch.plan(isHarnessLaunch: harness) == .menuBarExtra
        // SceneBuilder cannot branch. macOS 15 window modifiers live on their
        // own App, chosen before SwiftUI builds the scene graph.
        if #available(macOS 15, *) {
            if menuBarExtra { WattHarnessApp15.main() } else { WattApp15.main() }
        } else if menuBarExtra {
            WattHarnessApp.main()
        } else {
            WattApp.main()
        }
    }
}

struct WattLaunchModels {
    var router: AppRouter
    var powerStore: PowerReadingStore
    var preferences: PreferencesStore
    /// Runs after the app's stored properties exist. The delegate adaptor is
    /// part of that storage, so launch cannot touch it any earlier.
    var finish: @MainActor (WattApplicationDelegate) -> Void
}

struct WattApp: App {
    @NSApplicationDelegateAdaptor(WattApplicationDelegate.self) private var applicationDelegate
    @StateObject private var router: AppRouter
    @StateObject private var powerStore: PowerReadingStore
    @StateObject private var preferences: PreferencesStore

    fileprivate static var isHarnessLaunch: Bool {
        LaunchMode.isHarness(ProcessInfo.processInfo.arguments)
    }

    init() {
        let launch = Self.make()
        let appPowerStore = launch.powerStore
        _router = StateObject(wrappedValue: launch.router)
        _powerStore = StateObject(wrappedValue: appPowerStore)
        _preferences = StateObject(wrappedValue: launch.preferences)
        launch.finish(applicationDelegate)
    }

    fileprivate static func make() -> WattLaunchModels {
        if Array(ProcessInfo.processInfo.arguments.dropFirst()) == ["--watt-update-handshake"] {
            do { try UpdateLaunchAcknowledgementService.acknowledge() }
            catch { exit(EXIT_FAILURE) }
        }
        #if DEBUG
        if let rejection = WattFixtureLaunchGate.rejection(arguments: ProcessInfo.processInfo.arguments.filter { $0 != "--watt-update-handshake" }) {
            FileHandle.standardError.write(Data((rejection + "\n").utf8))
            // Exit before constructing stores or allowing SwiftUI to evaluate any scene.
            exit(EXIT_FAILURE)
        }
        #endif
        #if DEBUG && !SWIFT_PACKAGE
        // Controlled empty-state launch: exit before stores, scenes or status items exist.
        if J123FixtureLaunch.requested { exit(EXIT_SUCCESS) }
        #endif
        #if DEBUG && !SWIFT_PACKAGE
        if J125FixtureLaunch.requested || J124FixtureLaunch.requested || (J121FixtureLaunch.requested || J122FixtureLaunch.requested || J113FixtureLaunch.requested) || J108FixtureLaunch.requested || J107FixtureLaunch.requested || J106FixtureLaunch.requested || J105FixtureLaunch.requested || J104FixtureLaunch.requested || J103FixtureLaunch.requested || J102FixtureLaunch.requested || J93FixtureLaunch.requested || J92FixtureLaunch.requested || J91FixtureLaunch.requested || J83FixtureLaunch.requested || J112FixtureLaunch.requested || J82FixtureLaunch.requested || J81FixtureLaunch.requested || J74FixtureLaunch.requested || J73FixtureLaunch.requested || J72FixtureLaunch.requested || J71FixtureLaunch.requested || J65FixtureLaunch.requested || J64FixtureLaunch.requested || J63FixtureLaunch.requested || J62FixtureLaunch.requested || J61FixtureLaunch.requested || J111FixtureLaunch.requested || J53FixtureLaunch.requested || J52FixtureLaunch.requested || J51FixtureLaunch.requested || J43FixtureLaunch.requested || J42FixtureLaunch.requested || J41FixtureLaunch.requested || J33FixtureLaunch.requested || J32FixtureLaunch.requested || J31FixtureLaunch.requested || J25FixtureLaunch.requested || J24FixtureLaunch.requested || J23FixtureLaunch.requested || J22FixtureLaunch.requested || J21FixtureLaunch.requested || J18FixtureLaunch.requested || J17FixtureLaunch.requested || J16FixtureLaunch.requested || J15FixtureLaunch.requested || J14FixtureLaunch.requested || J13FixtureLaunch.requested || J12FixtureLaunch.requested || J11FixtureLaunch.requested || C05FixtureLaunch.requested || C01FixtureLaunch.requested || C02FixtureLaunch.requested || C03FixtureLaunch.requested || C041FixtureLaunch.requested || C042FixtureLaunch.requested || C043FixtureLaunch.requested || C044FixtureLaunch.requested || C045FixtureLaunch.requested || C046FixtureLaunch.requested || C047FixtureLaunch.requested || C048FixtureLaunch.requested || C049FixtureLaunch.requested || C0410FixtureLaunch.requested || C0411FixtureLaunch.requested || C0412FixtureLaunch.requested {
            let appRouter = AppRouter()
            appRouter.onUninstalled = { NSApplication.shared.terminate(nil) }
            AboutPanel.presentWhatsNew = { [weak appRouter] in
                appRouter?.showInstalledReleaseNotes()
            }
            let fixturePowerStore = if (J121FixtureLaunch.requested || J122FixtureLaunch.requested || J113FixtureLaunch.requested) {
                J121FixtureLaunch.makeStore()
            } else if J108FixtureLaunch.requested {
                J61FixtureLaunch.makeStore()
            } else if J93FixtureLaunch.requested {
                J93FixtureLaunch.makeStore()
            } else if J125FixtureLaunch.requested {
                J125FixtureLaunch.makeStore()
            } else if J92FixtureLaunch.requested {
                J92FixtureLaunch.makeStore()
            } else if J91FixtureLaunch.requested {
                J91FixtureLaunch.makeStore()
            } else if J83FixtureLaunch.requested {
                J83FixtureLaunch.makeStore()
            } else if J82FixtureLaunch.requested {
                J82FixtureLaunch.makeStore()
            } else if J81FixtureLaunch.requested {
                J81FixtureLaunch.makeStore()
            } else if J74FixtureLaunch.requested {
                J74FixtureLaunch.makeStore()
            } else if J73FixtureLaunch.requested {
                J73FixtureLaunch.makeStore()
            } else if J72FixtureLaunch.requested {
                J72FixtureLaunch.makeStore()
            } else if J71FixtureLaunch.requested {
                J71FixtureLaunch.makeStore()
            } else if J65FixtureLaunch.requested {
                J65FixtureLaunch.makeStore()
            } else if J64FixtureLaunch.requested {
                J64FixtureLaunch.makeStore()
            } else if J63FixtureLaunch.requested {
                J63FixtureLaunch.makeStore()
            } else if J62FixtureLaunch.requested {
                J62FixtureLaunch.makeStore()
            } else if J61FixtureLaunch.requested {
                J61FixtureLaunch.makeStore()
            } else if J112FixtureLaunch.requested {
                J112FixtureLaunch.makeStore()
            } else if J111FixtureLaunch.requested {
                J111FixtureLaunch.makeStore()
            } else if J43FixtureLaunch.requested {
                J43FixtureLaunch.makeStore()
            } else if C049FixtureLaunch.requested {
                C049FixtureLaunch.makeStore()
            } else if C048FixtureLaunch.requested {
                C048FixtureLaunch.makeStore()
            } else if C047FixtureLaunch.requested {
                C047FixtureLaunch.makeStore()
            } else if C046FixtureLaunch.requested {
                C046FixtureLaunch.makeStore()
            } else if C045FixtureLaunch.requested {
                C045FixtureLaunch.makeStore()
            } else if C044FixtureLaunch.requested {
                C044FixtureLaunch.makeStore()
            } else if C043FixtureLaunch.requested {
                C043FixtureLaunch.makeStore()
            } else if (C042FixtureLaunch.requested || C0412FixtureLaunch.requested) {
                C042FixtureLaunch.makeStore()
            } else if C02FixtureLaunch.requested {
                PowerReadingStore(currentReading: .sampleOnBattery, clock: FakeWattClock(now: PowerReading.sampleOnBattery.timestamp))
            } else {
                PowerReadingStore.preview
            }
            let fixturePreferences = if (J121FixtureLaunch.requested || J122FixtureLaunch.requested || J113FixtureLaunch.requested) {
                J121FixtureLaunch.makePreferences()
            } else if J108FixtureLaunch.requested {
                J61FixtureLaunch.makePreferences()
            } else if J93FixtureLaunch.requested {
                J93FixtureLaunch.makePreferences()
            } else if J125FixtureLaunch.requested {
                J125FixtureLaunch.makePreferences()
            } else if J92FixtureLaunch.requested {
                J92FixtureLaunch.makePreferences()
            } else if J91FixtureLaunch.requested {
                J91FixtureLaunch.makePreferences()
            } else if J83FixtureLaunch.requested {
                J83FixtureLaunch.makePreferences()
            } else if J82FixtureLaunch.requested {
                J82FixtureLaunch.makePreferences()
            } else if J81FixtureLaunch.requested {
                J81FixtureLaunch.makePreferences()
            } else if J74FixtureLaunch.requested {
                J74FixtureLaunch.makePreferences()
            } else if J73FixtureLaunch.requested {
                J73FixtureLaunch.makePreferences()
            } else if J72FixtureLaunch.requested {
                J72FixtureLaunch.makePreferences()
            } else if J71FixtureLaunch.requested {
                J71FixtureLaunch.makePreferences()
            } else if J65FixtureLaunch.requested {
                J65FixtureLaunch.makePreferences()
            } else if J64FixtureLaunch.requested {
                J64FixtureLaunch.makePreferences(variant: J64FixtureLaunch.variant)
            } else if J63FixtureLaunch.requested {
                J63FixtureLaunch.makePreferences()
            } else if J62FixtureLaunch.requested {
                J62FixtureLaunch.makePreferences()
            } else if J61FixtureLaunch.requested {
                J61FixtureLaunch.makePreferences()
            } else if J112FixtureLaunch.requested {
                J112FixtureLaunch.makePreferences()
            } else if J111FixtureLaunch.requested {
                J111FixtureLaunch.makePreferences()
            } else {
                PreferencesStore(storage: InMemoryStorage())
            }
            if J65FixtureLaunch.requested || J64FixtureLaunch.requested || J63FixtureLaunch.requested || J62FixtureLaunch.requested || J111FixtureLaunch.requested || J61FixtureLaunch.requested {
                NSApplication.shared.appearance = NSAppearance(named: J61FixtureLaunch.appearanceName)
            }
            if J112FixtureLaunch.requested || J113FixtureLaunch.requested {
                NSApplication.shared.appearance = NSAppearance(named: J112FixtureLaunch.appearanceName)
            }
            if J82FixtureLaunch.requested {
                NSApplication.shared.appearance = NSAppearance(named: J82FixtureLaunch.appearanceName)
            }
            if J92FixtureLaunch.requested || J91FixtureLaunch.requested || J83FixtureLaunch.requested {
                NSApplication.shared.appearance = NSAppearance(named: J83FixtureLaunch.appearanceName)
            }
            if J81FixtureLaunch.requested {
                NSApplication.shared.appearance = NSAppearance(named: J81FixtureLaunch.appearanceName)
            }
            if J74FixtureLaunch.requested {
                NSApplication.shared.appearance = NSAppearance(named: J74FixtureLaunch.appearanceName)
            }
            if J73FixtureLaunch.requested {
                NSApplication.shared.appearance = NSAppearance(named: J73FixtureLaunch.appearanceName)
            }
            if J72FixtureLaunch.requested {
                NSApplication.shared.appearance = NSAppearance(named: J72FixtureLaunch.appearanceName)
            }
            if J71FixtureLaunch.requested {
                NSApplication.shared.appearance = NSAppearance(named: J71FixtureLaunch.appearanceName)
            }
            if J51FixtureLaunch.requested { J51FixtureLaunch.prepare(preferences: fixturePreferences) }
            if J52FixtureLaunch.requested { J52FixtureLaunch.prepare(preferences: fixturePreferences) }
            if J53FixtureLaunch.requested { J53FixtureLaunch.prepare(preferences: fixturePreferences) }
            if J32FixtureLaunch.requested || J21FixtureLaunch.requested || J22FixtureLaunch.requested {
                fixturePreferences.componentReadings = false
                fixturePreferences.onboarding = .init(checkpoint: .livePanel, completed: true)
            }
            if J43FixtureLaunch.requested {
                J43FixtureLaunch.prepare(preferences: fixturePreferences)
            }
            if J18FixtureLaunch.requested {
                fixturePreferences.onboarding = .init(checkpoint: .livePanel, completed: true)
            }
            if J17FixtureLaunch.requested {
                fixturePreferences.onboarding = .init(checkpoint: .coachMark, completed: true)
            }
            if C05FixtureLaunch.requested { fixturePreferences.onboarding.completed = true }
            if C03FixtureLaunch.requested || C041FixtureLaunch.requested || C042FixtureLaunch.requested || C043FixtureLaunch.requested || C044FixtureLaunch.requested || C045FixtureLaunch.requested || C046FixtureLaunch.requested || C047FixtureLaunch.requested || C048FixtureLaunch.requested || C049FixtureLaunch.requested || C0410FixtureLaunch.requested || C0411FixtureLaunch.requested || C0412FixtureLaunch.requested {
                fixturePreferences.onboarding.completed = true
                fixturePreferences.displayMode = if C048FixtureLaunch.requested {
                    .iconOnly
                } else if C047FixtureLaunch.requested {
                    .components
                } else if C046FixtureLaunch.requested {
                    .draw
                } else if (C044FixtureLaunch.requested || C045FixtureLaunch.requested) {
                    .charger
                } else {
                    .delta
                }
                fixturePreferences.showSymbol = !C047FixtureLaunch.requested
                C03FixtureLaunch.preferences = fixturePreferences
            }
            if J18FixtureLaunch.requested {
                // MenuBarExtra is intentionally not relied on as the launch
                // trigger for this status-item fixture. Some macOS hosts do
                // not materialise its embedded bridge until the item is
                // clicked, which makes a first-open capture impossible. The
                // fixture still uses the same native NSStatusItem and
                // NSPopover implementation as production; this only starts it
                // from the app lifecycle for deterministic verification.
                DispatchQueue.main.async {
                    J18FixtureLaunch.launch(preferences: fixturePreferences,
                                            store: fixturePowerStore,
                                            router: appRouter)
                }
            }
            if J22FixtureLaunch.requested {
                // Start the same native status-item/popover harness directly.
                // This fixture must not depend on SwiftUI MenuBarExtra creating
                // its bridge before the panel can be opened on a host that has
                // no visible status-bar compositor slot.
                DispatchQueue.main.async {
                    J22FixtureLaunch.launch(preferences: fixturePreferences,
                                            store: fixturePowerStore,
                                            router: appRouter)
                }
            }
            if J21FixtureLaunch.requested {
                // J2.1 is a native menu interaction. Use an app-owned anchor
                // for deterministic capture rather than waiting for
                // MenuBarExtra's system compositor slot, which is unavailable
                // on some verification hosts. The menu itself remains the
                // production NSMenu/submenu implementation.
                DispatchQueue.main.async {
                    J21FixtureLaunch.launch(router: appRouter, preferences: fixturePreferences)
                }
            }
            if J112FixtureLaunch.requested {
                // The MenuBarExtra label is not guaranteed to materialise its
                // embedded bridge before Settings is opened. Prepare the
                // isolated helper fixture at composition time instead.
                Task { await J112FixtureLaunch.prepare(router: appRouter) }
            }
            return WattLaunchModels(router: appRouter, powerStore: fixturePowerStore, preferences: fixturePreferences, finish: { _ in /* Fixture launch does not run production model setup. */ })
        }
        #endif
        let bundleURL = Bundle.main.bundleURL
        // Desktop, Documents, Downloads, and iCloud Drive stall openat on the main
        // thread until a TCC dialog this accessory app cannot show. Do not open the
        // bundle, the update journal, or staging from here. Updates stay fail-closed
        // and no staged payload is touched.
        let protectedFolder = !Self.isHarnessLaunch && LaunchPathPolicy.isPrivacyProtected(bundleURL)
        // The helper's protected copy updates and removes itself. Another copy of the
        // same pinned build hands launch over to it. A newer copy updates the helper
        // before that handover. An older copy never downgrades the helper.
        let launchFacts: LaunchHelperFacts = Self.isHarnessLaunch || protectedFolder
            ? .inactive : LaunchHelperFacts.current()
        let managedPlacement: ManagedCopyPolicy.Placement = Self.isHarnessLaunch || protectedFolder
            ? .noProtectedInstallation : LaunchHelperPolicy.placement(for: launchFacts, running: bundleURL)
        // A missing feed is "not configured". A feed that cannot install from this
        // folder is a different message, and Check for Updates stays off.
        let updatesConfigured = !Self.isHarnessLaunch && !protectedFolder
            && (try? UpdateConfiguration.configured()) != nil
        let locationSupported = !Self.isHarnessLaunch && !protectedFolder
            && UpdateInstallLocation.isSupported(bundleURL.standardizedFileURL)
        let productionUpdate: ProductionUpdateComposition?
        let updateFailure: ServiceFailure?
        if Self.isHarnessLaunch || protectedFolder || !locationSupported {
            productionUpdate = nil
            updateFailure = if Self.isHarnessLaunch {
                nil
            } else if protectedFolder || updatesConfigured {
                .untrustedIdentity
            } else {
                .invalidData
            }
        } else {
            do { productionUpdate = try ProductionUpdateComposition.configured(); updateFailure = nil }
            catch { productionUpdate = nil; updateFailure = error as? ServiceFailure ?? .untrustedIdentity }
        }
        let updateStorage = UserDefaultsStorage(defaults: .standard)
        #if DEBUG
        // The menu fixture shows an enabled Check for Updates… row. Keep
        // that deterministic fixture state without composing an updater into
        // the real app, which remains fail-closed until a trusted P04 service
        // is configured.
        let appRouter = C03FixtureLaunch.requested
            ? AppRouter(updateService: FakeUpdateService(), whatsNewStorage: updateStorage)
            : AppRouter(updateService: productionUpdate?.adapter,
                updates: UpdateStore(storage: updateStorage), updateConfigurationFailure: updateFailure,
                whatsNewStorage: updateStorage)
        #else
        let appRouter = AppRouter(updateService: productionUpdate?.adapter,
            updates: UpdateStore(storage: updateStorage), updateConfigurationFailure: updateFailure,
            whatsNewStorage: updateStorage)
        #endif
        let updateRelaunch = ProcessInfo.processInfo.arguments.contains(UpdateInstallRelaunch.argument)
        if let snapshot = UpdateInterfaceStore.take(relaunch: updateRelaunch, from: updateStorage) {
            appRouter.pendingUpdateInterface = snapshot
        }
        if !Self.isHarnessLaunch && !protectedFolder {
            appRouter.settingsHelperSetup.installBuildsProbe = {
                let facts = LaunchHelperFacts.current()
                return HelperInstallBuilds(candidate: facts.launchingBuild, installed: facts.installedBuild)
            }
            appRouter.settingsHelperSetup.installBuilds = HelperInstallBuilds(
                candidate: launchFacts.launchingBuild, installed: launchFacts.installedBuild)
        }
        appRouter.updateUnavailableCause = UpdateUnavailableCause.resolving(
            updatesConfigured: updatesConfigured, locationSupported: locationSupported,
            privacyProtected: protectedFolder, placement: managedPlacement,
            launchFacts: launchFacts) ?? .notConfigured
        AboutPanel.presentWhatsNew = { [weak appRouter] in
            appRouter?.showInstalledReleaseNotes()
        }
        if let update = productionUpdate {
            appRouter.configureUpdateInstallation(adapter: update.adapter)
            // Before the first frame, so a stale staged receipt cannot grey out
            // Check for Updates. The async recovery pass still runs afterwards.
            appRouter.reconcilePersistedUpdate(adapter: update.adapter)
            Task {
                await appRouter.recoverUpdateStartup(adapter: update.adapter)
                UpdateLaunchAcknowledgementService.retireHandshakeEvidence()
            }
        } else {
            UpdateLaunchAcknowledgementService.retireHandshakeEvidence()
        }
        if !Self.isHarnessLaunch {
            let mode = LowPowerModeModel()
            mode.onWriteFailed = { [weak appRouter] in
                guard let appRouter, !appRouter.statusPanelPresented else { return }
                appRouter.showStatusPanel()
            }
            appRouter.lowPowerMode = mode
        }
        let productionHelper: ProductionHelperComposition?
        if Self.isHarnessLaunch || protectedFolder {
            productionHelper = nil
            if protectedFolder {
                appRouter.settingsHelperSetup.unavailableReason = .configurationFailed
            }
        } else {
            do { productionHelper = try ProductionHelperComposition.configured() }
            catch {
                productionHelper = nil
                let bundle = Bundle.main.bundleURL
                let helper = bundle.appendingPathComponent("Contents/MacOS/" + HelperIdentity.executableName)
                let plist = bundle.appendingPathComponent("Contents/Library/LaunchDaemons/" + HelperIdentity.daemonPlist)
                appRouter.settingsHelperSetup.unavailableReason = .configurationFailure(error,
                    packagedHelperPresent: FileManager.default.fileExists(atPath: helper.path)
                        && FileManager.default.fileExists(atPath: plist.path))
                appRouter.settingsHelperSetup.presenceProbe = { HelperInstallPresence.current() }
                appRouter.settingsHelperSetup.installPresence = HelperInstallPresence.current()
            }
        }
        if let helper = productionHelper {
            appRouter.helperChangedAfterUpdate = helper.hasPendingUpdate
            appRouter.settingsHelperSetup.service = helper.service
            appRouter.lowPowerMode?.attachHelper(helper.lowPowerModeHelper)
            appRouter.settingsHelperSetup.configureRepair(receipt: helper.updateReceipt, pending: helper.hasPendingUpdate)
            appRouter.settingsHelperSetup.captureDiagnostic = {
                await HelperDiagnosticExport.present(transport: helper.transport)
            }
            var helperRemovalReceipt: OperationReceipt?
            appRouter.removeInstalledHelper = {
                let receipt = helperRemovalReceipt ?? helper.removalReceipt()
                helperRemovalReceipt = receipt
                let result = await helper.service.remove(receipt: receipt)
                if case .verifiedAbsent = result { helperRemovalReceipt = nil }
                return result
            }
        }
        if !Self.isHarnessLaunch && !protectedFolder {
            appRouter.configureUninstall(factory: { [weak appRouter] in
                guard let appRouter else { throw ServiceFailure.unknownStatus }
                return try ProductionRemovalComposition.configured(helper: appRouter.settingsHelperSetup.service)
            })
        }
        appRouter.onUninstalled = { NSApplication.shared.terminate(nil) }
        appRouter.captureUpdateInterface = { [weak appRouter] in
            guard let appRouter else { return }
            let settingsOpen = NSApplication.shared.windows.contains {
                $0.isVisible && $0.title == SettingsRootView.title
            }
            let snapshot = UpdateInterfaceSnapshot(panelOpen: appRouter.statusPanelPresented, settingsOpen: settingsOpen)
            try? UpdateInterfaceStore.write(snapshot, to: updateStorage)
        }
        appRouter.backgroundInstallObstruction = {
            NSApplication.shared.windows.contains { window in
                window.isVisible && BackgroundInstallWindow.blocks(title: window.title,
                                                                    identifier: window.identifier?.rawValue)
            }
        }
        appRouter.armUpdateRelaunch = {
            guard let command = UpdateInstallRelaunch.command(bundle: Bundle.main.bundleURL, predecessorPID: getpid()) else {
                return false
            }
            do {
                try UpdateInstallRelaunch.spawn(command)
                productionUpdate?.releaseLaunchedProcess()
                return true
            } catch {
                return false
            }
        }
        appRouter.onMaintenanceHandoff = { WattApplicationDelegate.quitAfterUpdateHandoff() }
        let appPowerStore = PowerReadingStore(currentReading: .unavailable,
            telemetry: SystemPowerSourceTelemetryService(),
            componentTelemetry: productionHelper.map { ProductionHelperTelemetry(transport: $0.transport) })
        if let historyURL = try? PowerHistoryFileStore.productionURL() {
            appPowerStore.attachHistory(PowerHistoryRecorder(
                storage: PowerHistoryFileStore(fileURL: historyURL),
                clock: SystemWattClock(),
                observesTermination: true))
        }
        if let healthURL = try? BatteryHealthHistory.productionURL() {
            appPowerStore.attachBatteryHealthHistory(BatteryHealthHistory(fileURL: healthURL, now: Date()))
        }
        productionHelper?.transport.onInvalidated = { [weak appPowerStore, weak service = productionHelper?.service] in
            service?.connectionLost()
            appPowerStore?.invalidateComponents()
        }
        productionHelper?.transport.onResponsiveness = { [weak appRouter] responding in
            appRouter?.settingsHelperSetup.noteHelperResponding(responding)
        }
        if let helper = productionHelper {
            InstalledHelperAdoption.configureRetirement(of: helper, router: appRouter, powerStore: appPowerStore)
        }
        if !Self.isHarnessLaunch, !protectedFolder,
           productionHelper?.usesAdministratorInstaller == true
               || (productionHelper == nil && appRouter.settingsHelperSetup.unavailableReason == .installationRequired) {
            appRouter.settingsHelperSetup.presenceProbe = { HelperInstallPresence.current() }
            let installer = Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/WattHelperInstaller")
            if FileManager.default.isExecutableFile(atPath: installer.path) {
                appRouter.settingsHelperSetup.installHelper = { [weak appRouter, weak appPowerStore] in
                    guard let appRouter else { return .unknownStatus }
                    let source = Bundle.main.bundleURL
                    let rotate = FileManager.default.fileExists(atPath: ProtectedHelperRecord.publicURL.path)
                    // Settings is an explicit reinstall. The same build number may
                    // replace the installed helper. Launch updates do not pass this flag.
                    if let failure = await HelperBundleInstall.install(
                        installer: installer, source: source, rotate: rotate, allowSameBuild: rotate) {
                        return failure
                    }
                    return await InstalledHelperAdoption.adopt(into: appRouter, powerStore: appPowerStore)
                }
            }
        }
        let appPreferences = PreferencesStore(storage: UserDefaultsStorage(defaults: .standard))
        if !Self.isHarnessLaunch, !protectedFolder, let widgetURL = WidgetPowerSnapshot.productionURL() {
            appPowerStore.attachWidget(WidgetPowerPublisher(url: widgetURL, preferences: appPreferences))
        }
        appPowerStore.setSmoothReadings { appPreferences.smoothReadings }
        WattIntentSession.install(router: appRouter, readings: appPowerStore, preferences: appPreferences)
        // The delegate adaptor is applied after this function returns, once the
        // app's stored properties exist. Reopen routing stays on the AppKit
        // item and on the SwiftUI scene bridge used by harnesses.
        let loginLaunch = AsyncStream<Bool>.makeStream()
        let finish: @MainActor (WattApplicationDelegate) -> Void = { applicationDelegate in
            applicationDelegate.onLaunch = { openedAtLogin in
                loginLaunch.continuation.yield(openedAtLogin)
                loginLaunch.continuation.finish()
            }
            applicationDelegate.watchBackgroundInstallSurfaces(router: appRouter)
            applicationDelegate.onReopen = { [weak appRouter] in
                appRouter?.reopen(preferences: appPreferences)
            }
            // This is the only production status item. A harness launch does
            // not install it, because that launch builds MenuBarExtra instead.
            if !Self.isHarnessLaunch,
               MenuBarItemLaunch.plan(isHarnessLaunch: Self.isHarnessLaunch) == .appKit {
                // Only the keeper configures login registration and starts the menu bar.
                WattIntentSession.onBecameKeeper = { [weak applicationDelegate] in
                    guard let applicationDelegate else { return }
                    if appPowerStore.carbonSession == nil {
                        appPowerStore.attachCarbonSession(CarbonSession(preferences: appPreferences))
                        appRouter.configureCarbonOffers(preferences: appPreferences)
                    }
                    applicationDelegate.scheduleFallbackStatusItem(router: appRouter,
                                                                   powerStore: appPowerStore,
                                                                   preferences: appPreferences) {
                        guard !protectedFolder, bundleURL.pathExtension == "app",
                              ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] == nil else { return }
                        let driver = NativeLoginRegistrationDriver(service: .mainApp)
                        appRouter.configureLoginItem(service: SystemLoginItemService(driver: driver),
                                                     preferences: appPreferences)
                    }
                }
            }
        }
        if !Self.isHarnessLaunch {
            // A menu-bar process stays up after a shortcut ends. Automatic
            // termination would quit it once the system decides it is idle.
            ProcessInfo.processInfo.disableAutomaticTermination("Watt menu bar")
            ProcessInfo.processInfo.disableSuddenTermination()
            // Announce this process before the single-instance claim. LinkDaemon
            // delivers perform() only after the running app has registered.
            WattIntentSession.connectToShortcuts()
            let notificationBridge = SystemNotificationBridge(driver: NativeNotificationDriver(center: .current()))
            appRouter.notificationBridge = notificationBridge
            appRouter.powerNotificationEffects = PowerNotificationEffects(bridge: notificationBridge, preferences: appPreferences)
            Task { @MainActor in
                appRouter.notificationAuthorization = await notificationBridge.authorization()
            }
            // App.init can run before NSApplication has finished registering its
            // status-bar scene. The delegate installs the public NSStatusItem
            // from applicationDidFinishLaunching, after any predecessor from an
            // update relaunch has exited.
            if protectedFolder { ApplicationsFolderGuidance.presentIfNeeded(bundleURL: bundleURL) }
            // After the handshake has returned, drop any older Watt that did
            // not exit. The next turn is late enough that this process is no
            // longer inside the parent's launch wait. A newer helper is installed
            // before that, so launch does not open an older protected copy.
            let launchPlan = LaunchHelperPolicy.plan(for: launchFacts)
            if case .updateInstalledHelper = launchPlan {
                appRouter.settingsHelperSetup.noteOlderHelperNeedsUpdate()
            }
            Task { @MainActor in
                await LaunchComponentsReconcile.reconcile(setup: appRouter.settingsHelperSetup, preferences: appPreferences)
                appRouter.lowPowerMode?.systemDidChange()
                @MainActor func adoptUpdatedHelper() async {
                    guard let failure = await InstalledHelperAdoption.adopt(into: appRouter, powerStore: appPowerStore,
                                                                            preferences: appPreferences) else { return }
                    appRouter.settingsHelperSetup.recordLaunchHelperUpdateFailure(
                        failure, presence: HelperInstallPresence.current(), connectedAfterUpdate: true)
                }
                if !protectedFolder, !WattIntentSession.intentLaunchForClaim() {
                    let continuation = await LaunchHelperStartup.continuation(
                        plan: launchPlan,
                        update: {
                            appRouter.settingsHelperSetup.noteLaunchHelperUpdateStarted()
                            let failure = await LaunchHelperUpdate.install(
                                bundle: bundleURL,
                                administration: LaunchHelperAdministration(
                                    facts: { await HelperAdministrationCoordinator.launchFacts() },
                                    update: { await HelperAdministrationCoordinator.attemptUpdate() }))
                            appRouter.settingsHelperSetup.noteLaunchHelperUpdateFinished()
                            return failure
                        },
                        protectedCopyAfterUpdate: {
                            LaunchHelperPolicy.sameBuildHandoverURL(ManagedCopyPolicy.current())
                        })
                    switch continuation {
                    case .handOver(let managed, let helperUpdated):
                        var launch = loginLaunch.stream.makeAsyncIterator()
                        let openedAtLogin = await launch.next() ?? false
                        if await ManagedCopyPolicy.openManagedCopy(managed, openedAtLogin: openedAtLogin) {
                            NSApplication.shared.terminate(nil)
                            return
                        }
                        if helperUpdated {
                            appRouter.settingsHelperSetup.noteOlderHelperUpdateSucceeded()
                            await adoptUpdatedHelper()
                        }
                    case .stay(let helperUpdated, let failure):
                        if let failure {
                            appRouter.settingsHelperSetup.recordLaunchHelperUpdateFailure(
                                failure, presence: HelperInstallPresence.current())
                        } else if helperUpdated {
                            appRouter.settingsHelperSetup.noteOlderHelperUpdateSucceeded()
                            await adoptUpdatedHelper()
                        }
                    }
                }
                WattIntentSession.managedBundle = managedPlacement == .managed ? bundleURL : nil
                await WattIntentSession.finishLaunchClaim()
            }
        }
        return WattLaunchModels(router: appRouter, powerStore: appPowerStore, preferences: appPreferences, finish: finish)
    }

    var body: some Scene {
        WattWindowScenes(router: router, powerStore: powerStore, preferences: preferences)
    }
}

@available(macOS 15, *)
private struct WattApp15: App {
    @NSApplicationDelegateAdaptor(WattApplicationDelegate.self) private var applicationDelegate
    @StateObject private var router: AppRouter
    @StateObject private var powerStore: PowerReadingStore
    @StateObject private var preferences: PreferencesStore

    init() {
        let launch = WattApp.make()
        let appPowerStore = launch.powerStore
        _router = StateObject(wrappedValue: launch.router)
        _powerStore = StateObject(wrappedValue: appPowerStore)
        _preferences = StateObject(wrappedValue: launch.preferences)
        launch.finish(applicationDelegate)
    }

    var body: some Scene {
        WattWindowScenes15(router: router, powerStore: powerStore, preferences: preferences)
    }
}

struct WattHarnessApp: App {
    @NSApplicationDelegateAdaptor(WattApplicationDelegate.self) private var applicationDelegate
    @StateObject private var router: AppRouter
    @StateObject private var powerStore: PowerReadingStore
    @StateObject private var preferences: PreferencesStore

    init() {
        let launch = WattApp.make()
        let appPowerStore = launch.powerStore
        _router = StateObject(wrappedValue: launch.router)
        _powerStore = StateObject(wrappedValue: appPowerStore)
        _preferences = StateObject(wrappedValue: launch.preferences)
        launch.finish(applicationDelegate)
    }

    var body: some Scene {
        HarnessMenuBarScene(router: router, powerStore: powerStore, preferences: preferences,
                            applicationDelegate: applicationDelegate)
        WattWindowScenes(router: router, powerStore: powerStore, preferences: preferences)
    }
}

@available(macOS 15, *)
private struct WattHarnessApp15: App {
    @NSApplicationDelegateAdaptor(WattApplicationDelegate.self) private var applicationDelegate
    @StateObject private var router: AppRouter
    @StateObject private var powerStore: PowerReadingStore
    @StateObject private var preferences: PreferencesStore

    init() {
        let launch = WattApp.make()
        let appPowerStore = launch.powerStore
        _router = StateObject(wrappedValue: launch.router)
        _powerStore = StateObject(wrappedValue: appPowerStore)
        _preferences = StateObject(wrappedValue: launch.preferences)
        launch.finish(applicationDelegate)
    }

    var body: some Scene {
        HarnessMenuBarScene(router: router, powerStore: powerStore, preferences: preferences,
                            applicationDelegate: applicationDelegate)
        WattWindowScenes15(router: router, powerStore: powerStore, preferences: preferences)
    }
}

private struct HarnessMenuBarScene: Scene {
    let router: AppRouter
    let powerStore: PowerReadingStore
    let preferences: PreferencesStore
    let applicationDelegate: WattApplicationDelegate

    private var menuBarExtraInserted: Binding<Bool> {
        // Evaluated only when the harness scene below is built. A normal launch
        // does not build MenuBarExtra. Fixture launches that opt out still use
        // this binding.
        #if DEBUG
        if J124FixtureLaunch.requested { return .constant(false) }
        if J42FixtureLaunch.requested || J41FixtureLaunch.requested || J33FixtureLaunch.requested || J31FixtureLaunch.requested || J25FixtureLaunch.requested || J24FixtureLaunch.requested || J23FixtureLaunch.requested || J17FixtureLaunch.requested || J16FixtureLaunch.requested || J15FixtureLaunch.requested || J14FixtureLaunch.requested || J13FixtureLaunch.requested || J12FixtureLaunch.requested || J11FixtureLaunch.requested || C05FixtureLaunch.requested { return .constant(false) }
        if C041FixtureLaunch.captureRequested || C042FixtureLaunch.captureRequested || C043FixtureLaunch.captureRequested || C044FixtureLaunch.captureRequested || C045FixtureLaunch.captureRequested || C046FixtureLaunch.captureRequested || C047FixtureLaunch.captureRequested || C048FixtureLaunch.captureRequested || C049FixtureLaunch.captureRequested || C0410FixtureLaunch.captureRequested || C0411FixtureLaunch.captureRequested || C0412FixtureLaunch.captureRequested { return .constant(false) }
        #endif
        return .constant(WattApp.isHarnessLaunch)
    }

    private var statusLabel: MenuBarStatusLabel {
        MenuBarStatusLabel(reading: powerStore.statusReading, preferences: preferences,
                           helperSwitchedOff: router.settingsHelperSetup.componentsHeldOff,
                           helperResponding: router.settingsHelperSetup.helperResponding,
                           lowerCarbonWindow: powerStore.carbonSession?.isLowerCarbonWindow == true)
    }

    var body: some Scene {
        MenuBarExtra(isInserted: menuBarExtraInserted) {
            MenuBarRootView()
                .environmentObject(router)
                .environmentObject(powerStore)
                .environmentObject(preferences)
                .environment(\.carbonSession, powerStore.carbonSession)
        } label: {
            statusLabel
                // The task identity is the preference value so changing the
                // native Settings picker cancels the old sleep immediately and
                // starts the sampler with the new cadence.
                .task(id: preferences.updateInterval) {
                    await powerStore.runSampling(interval: { preferences.updateIntervalSeconds })
                }
                .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didWakeNotification)) { _ in
                    guard powerStore.observesSystemWake else { return }
                    powerStore.handleWake()
                    Task { await powerStore.refresh() }
                }
                .onReceive(powerStore.$componentEstimate) { pair in
                    if let pair { router.settingsHelperSetup.confirmRecoveredComponents(PowerReading.unavailable.presenting(pair)) }
                }
                .onReceive(powerStore.$currentReading) { reading in
                    router.settingsHelperSetup.confirmRecoveredComponents(reading)
                    Task { await PowerNotificationDelivery.deliver(store: powerStore, router: router) }
                }
                .background {
                    ScenePresentationBridge(router: router, preferences: preferences, powerStore: powerStore,
                                            applicationDelegate: applicationDelegate)
                }
        }
        .menuBarExtraStyle(.window)
    }
}

private struct WattWindowScenes: Scene {
    let router: AppRouter
    let powerStore: PowerReadingStore
    let preferences: PreferencesStore

    private var settingsMenuBarExcerpt: Bool {
        #if DEBUG
        J73FixtureLaunch.requested
        #else
        false
        #endif
    }

    private var settingsRelaunchExcerpt: Bool {
        #if DEBUG
        J83FixtureLaunch.requested
        #else
        false
        #endif
    }

    private var settingsConfirmUninstallExcerpt: Bool {
        #if DEBUG
        J122FixtureLaunch.requested || J113FixtureLaunch.requested
        #else
        false
        #endif
    }

    private var settingsUninstallExcerpt: Bool {
        #if DEBUG
        (J121FixtureLaunch.requested || J122FixtureLaunch.requested || J113FixtureLaunch.requested)
        #else
        false
        #endif
    }

    private var settingsRemovedExcerpt: Bool {
        #if DEBUG
        J92FixtureLaunch.requested
        #else
        false
        #endif
    }

    private var settingsRemovalExcerpt: Bool {
        #if DEBUG
        J91FixtureLaunch.requested || J125FixtureLaunch.requested
        #else
        false
        #endif
    }

    var body: some Scene {
        onboardingWindow
        softwareUpdateWindow
        updateWindow
        whatsNewWindow

        Settings {
            SettingsRootView(menuBarExcerpt: settingsMenuBarExcerpt,
                             relaunchExcerpt: settingsRelaunchExcerpt, removalExcerpt: settingsRemovalExcerpt,
                             removedExcerpt: settingsRemovedExcerpt,
                             uninstallExcerpt: settingsUninstallExcerpt,
                             confirmUninstallExcerpt: settingsConfirmUninstallExcerpt)
                .environmentObject(router)
                .environmentObject(powerStore)
                .environmentObject(preferences)
                .environment(\.carbonSession, powerStore.carbonSession)
                .wattThemeEnvironment(preferences, documentTitle: SettingsRootView.title)
        }
        .windowResizability(.contentSize)
    }

    private var onboardingWindow: some Scene {
        Window("", id: "onboarding") {
            OnboardingFlowView()
                .environmentObject(router)
                .environmentObject(powerStore)
                .environmentObject(preferences)
                .environment(\.carbonSession, powerStore.carbonSession)
                .wattThemeEnvironment(preferences, documentTitle: "")
                .frame(minWidth: WattSpacing.onboardingWidth, idealWidth: WattSpacing.onboardingWidth)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
    }

    private var softwareUpdateWindow: some Scene {
        Window("Software Update", id: "software-update") {
            UpdateRootView(softwareUpdate: true)
                .environmentObject(router)
                .environmentObject(preferences)
                .wattThemeEnvironment(preferences, documentTitle: "Software Update")
        }
        .defaultSize(width: SoftwareUpdateWindowMetrics.offerWidth, height: 480)
        .windowResizability(.contentSize)
    }

    private var updateWindow: some Scene {
        Window("Watt? Update", id: "update") {
            UpdateRootView()
                .environmentObject(router)
                .environmentObject(powerStore)
                .environmentObject(preferences)
                .wattThemeEnvironment(preferences, documentTitle: "Watt? Update")
                .frame(minWidth: 360, idealWidth: 420, minHeight: 180)
        }
    }

    private var whatsNewWindow: some Scene {
        Window("What’s New", id: "whats-new") {
            WhatsNewScene()
                .environmentObject(router)
                .environmentObject(preferences)
                .environment(\.carbonSession, powerStore.carbonSession)
                .wattThemeEnvironment(preferences, documentTitle: "What’s New")
        }
        .windowResizability(.contentSize)
    }
}

/// Same windows as `WattWindowScenes`, with launch and restoration turned off.
/// SceneBuilder cannot apply these macOS 15 modifiers behind an availability
/// check, so this scene is its own type and `WattEntry` selects it.
@available(macOS 15, *)
private struct WattWindowScenes15: Scene {
    let router: AppRouter
    let powerStore: PowerReadingStore
    let preferences: PreferencesStore

    private var settingsMenuBarExcerpt: Bool {
        #if DEBUG
        J73FixtureLaunch.requested
        #else
        false
        #endif
    }

    private var settingsRelaunchExcerpt: Bool {
        #if DEBUG
        J83FixtureLaunch.requested
        #else
        false
        #endif
    }

    private var settingsConfirmUninstallExcerpt: Bool {
        #if DEBUG
        J122FixtureLaunch.requested || J113FixtureLaunch.requested
        #else
        false
        #endif
    }

    private var settingsUninstallExcerpt: Bool {
        #if DEBUG
        (J121FixtureLaunch.requested || J122FixtureLaunch.requested || J113FixtureLaunch.requested)
        #else
        false
        #endif
    }

    private var settingsRemovedExcerpt: Bool {
        #if DEBUG
        J92FixtureLaunch.requested
        #else
        false
        #endif
    }

    private var settingsRemovalExcerpt: Bool {
        #if DEBUG
        J91FixtureLaunch.requested || J125FixtureLaunch.requested
        #else
        false
        #endif
    }

    var body: some Scene {
        Window("", id: "onboarding") {
            OnboardingFlowView()
                .environmentObject(router)
                .environmentObject(powerStore)
                .environmentObject(preferences)
                .environment(\.carbonSession, powerStore.carbonSession)
                .wattThemeEnvironment(preferences, documentTitle: "")
                .frame(minWidth: WattSpacing.onboardingWidth, idealWidth: WattSpacing.onboardingWidth)
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Window("Software Update", id: "software-update") {
            UpdateRootView(softwareUpdate: true)
                .environmentObject(router)
                .environmentObject(preferences)
                .wattThemeEnvironment(preferences, documentTitle: "Software Update")
        }
        .defaultSize(width: SoftwareUpdateWindowMetrics.offerWidth, height: 480)
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Window("Watt? Update", id: "update") {
            UpdateRootView()
                .environmentObject(router)
                .environmentObject(powerStore)
                .environmentObject(preferences)
                .wattThemeEnvironment(preferences, documentTitle: "Watt? Update")
                .frame(minWidth: 360, idealWidth: 420, minHeight: 180)
        }
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Window("What’s New", id: "whats-new") {
            WhatsNewScene()
                .environmentObject(router)
                .environmentObject(preferences)
                .environment(\.carbonSession, powerStore.carbonSession)
                .wattThemeEnvironment(preferences, documentTitle: "What’s New")
        }
        .windowResizability(.contentSize)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)

        Settings {
            SettingsRootView(menuBarExcerpt: settingsMenuBarExcerpt,
                             relaunchExcerpt: settingsRelaunchExcerpt, removalExcerpt: settingsRemovalExcerpt,
                             removedExcerpt: settingsRemovedExcerpt,
                             uninstallExcerpt: settingsUninstallExcerpt,
                             confirmUninstallExcerpt: settingsConfirmUninstallExcerpt)
                .environmentObject(router)
                .environmentObject(powerStore)
                .environmentObject(preferences)
                .environment(\.carbonSession, powerStore.carbonSession)
                .wattThemeEnvironment(preferences, documentTitle: SettingsRootView.title)
        }
        .windowResizability(.contentSize)
    }
}

@MainActor
final class WattApplicationDelegate: NSObject, NSApplicationDelegate {
    var onLaunch: ((Bool) -> Void)?
    var onReopen: (() -> Void)?
    var onTerminate: (() -> Void)?
    private(set) var isTerminating = false
    /// Set before an update handoff quit so a confirm-quit or a window cannot cancel it.
    static var handoffRequiresQuit = false

    /// Quits on the main actor. Windows cannot keep a modal session or a
    /// delegate from swallowing the update handoff.
    static func quitAfterUpdateHandoff() {
        handoffRequiresQuit = true
        let app = NSApplication.shared
        for window in app.windows {
            window.preventsApplicationTerminationWhenModal = false
            window.delegate = nil
        }
        app.reply(toApplicationShouldTerminate: true)
        app.terminate(nil)
    }

    func applicationShouldTerminate(_ _: NSApplication) -> NSApplication.TerminateReply {
        if Self.handoffRequiresQuit { return .terminateNow }
        return WattIntentSession.quitReply()
    }
    private var fallbackStatusItem: WattFallbackStatusItem?
    private var pendingFallbackInstall: (() -> Void)?
    private var backgroundInstallSurfaceWatch: NSObjectProtocol?

    /// A closed setup or update window is the moment a staged background install may relaunch.
    /// The close notification runs before the window is gone, so the check waits until this turn ends.
    @MainActor
    func watchBackgroundInstallSurfaces(router: AppRouter) {
        guard backgroundInstallSurfaceWatch == nil else { return }
        backgroundInstallSurfaceWatch = NotificationCenter.default.addObserver(
            forName: NSWindow.willCloseNotification, object: nil, queue: .main
        ) { [weak router] _ in
            Task { @MainActor in
                router?.noteBackgroundInstallSurfaceChanged()
            }
        }
    }

    @MainActor
    func scheduleFallbackStatusItem(router: AppRouter, powerStore: PowerReadingStore,
                                    preferences: PreferencesStore,
                                    configureLoginItem: @escaping @MainActor () -> Void) {
        pendingFallbackInstall = { [weak self] in
            guard let self else { return }
            configureLoginItem()
            self.installFallbackStatusItem(router: router, powerStore: powerStore,
                                           preferences: preferences)
        }
        armFallbackInstall()
    }

    @MainActor
    func installFallbackStatusItem(router: AppRouter, powerStore: PowerReadingStore,
                                   preferences: PreferencesStore) {
        guard !isTerminating, fallbackStatusItem == nil else { return }
        fallbackStatusItem = WattFallbackStatusItem(router: router, powerStore: powerStore,
                                                    preferences: preferences, openedAtLogin: openedAtLogin)
        fallbackStatusItem?.install()
    }

    /// Creates the menu bar item after launch has finished and, on a relaunch,
    /// after the process that opened this copy has exited. The wait is async so
    /// this process can finish launching: the predecessor is blocked in
    /// `openApplication` until `applicationDidFinishLaunching` returns.
    @MainActor
    func installStatusItemAfterLaunch(
        predecessorPID: Int32?,
        maxPauses: Int,
        isRunning: @escaping @MainActor (Int32) -> Bool,
        pause: @escaping @MainActor (ContinuousClock.Instant, Duration) async -> Void,
        install: @escaping @MainActor () -> Void
    ) async {
        await StatusItemLaunchSequence.run(
            launchFinished: true,
            predecessorPID: predecessorPID,
            maxPauses: maxPauses,
            isRunning: isRunning,
            pause: pause,
            install: install)
    }

    func applicationWillTerminate(_ _: Notification) {
        guard !isTerminating else { return }
        isTerminating = true
        onReopen = nil
        let cleanup = onTerminate
        onTerminate = nil
        cleanup?()
        fallbackStatusItem?.uninstall(preservingStatusItem: Self.handoffRequiresQuit)
        if !Self.handoffRequiresQuit { fallbackStatusItem = nil }
        WattIntentBridge.stop()
        if let backgroundInstallSurfaceWatch {
            NotificationCenter.default.removeObserver(backgroundInstallSurfaceWatch)
            self.backgroundInstallSurfaceWatch = nil
        }
        // SwiftUI owns the MenuBarExtra/NSStatusItem. Process termination removes it;
        // do not remove a borrowed status item behind SwiftUI's back.
        NSApplication.shared.windows.forEach { $0.orderOut(nil) }
    }
    #if DEBUG
    private let capture = NativeCaptureDelegate()
    #endif

    private var didFinishLaunching = false
    private var openedAtLogin = false

    static func isLoginLaunch(_ event: NSAppleEventDescriptor?) -> Bool {
        guard let event, event.eventClass == AEEventClass(kCoreEventClass),
              event.eventID == AEEventID(kAEOpenApplication) else { return false }
        return event.paramDescriptor(forKeyword: AEKeyword(keyAEPropData))?.enumCodeValue
            == OSType(keyAELaunchedAsLogInItem)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // AppKit is still handling the open-application event here. The menu
        // bar installs later, when currentAppleEvent no longer describes launch.
        openedAtLogin = Self.isLoginLaunch(NSAppleEventManager.shared().currentAppleEvent)
            || CommandLine.arguments.contains(LaunchMode.loginLaunchArgument)
        onLaunch?(openedAtLogin)
        onLaunch = nil
        didFinishLaunching = true
        armFallbackInstall()
        #if DEBUG
        capture.applicationDidFinishLaunching(notification)
        #endif
    }

    /// The status item waits until this process is the one that keeps the menu
    /// bar. An intent satellite never schedules it, so it never starts a sampler.
    private func armFallbackInstall() {
        guard didFinishLaunching, pendingFallbackInstall != nil else { return }
        let install = pendingFallbackInstall
        pendingFallbackInstall = nil
        if let install {
            let predecessor = RelaunchPredecessor.pid(
                in: Array(CommandLine.arguments),
                currentPID: ProcessInfo.processInfo.processIdentifier)
            Task { @MainActor [weak self] in
                guard let self else { return }
                await self.installStatusItemAfterLaunch(
                    predecessorPID: predecessor,
                    maxPauses: StatusItemLaunchTiming.predecessorPollAttempts,
                    isRunning: ProcessLifetime.isRunning,
                    pause: { wake, tolerance in
                        try? await ContinuousClock().sleep(until: wake, tolerance: tolerance)
                    },
                    install: { [weak self] in
                        guard let self, !self.isTerminating else { return }
                        // Accessory policy before the settle delay, then again
                        // inside install, so the item is not created in the
                        // same turn the policy changes or while launch is still
                        // finishing. Some hosts keep a zero-height status bar
                        // through applicationDidFinishLaunching.
                        NSApp.setActivationPolicy(.accessory)
                        Task { @MainActor [weak self] in
                            try? await Task.sleep(nanoseconds: StatusItemLaunchTiming.menuBarSettleNanoseconds)
                            guard let self, !self.isTerminating else { return }
                            install()
                        }
                    })
            }
        }
    }

    func applicationShouldHandleReopen(_ _: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        guard !isTerminating else { return false }
        // Finder and the Dock still open Settings. A Shortcuts action also
        // delivers this reopen to an accessory app; that one must not.
        WattIntentSession.handleReopen { [weak self] in
            guard let self, !self.isTerminating else { return }
            self.onReopen?()
        }
        return false
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ _: NSApplication) -> Bool { false }
}

private struct ScenePresentationBridge: View {
    let router: AppRouter
    let preferences: PreferencesStore
    let powerStore: PowerReadingStore
    let applicationDelegate: WattApplicationDelegate
    @Environment(\.openWindow) private var openWindow

    var body: some View {
        if #available(macOS 14, *) {
            ModernScenePresentationBridge(router: router, preferences: preferences, powerStore: powerStore,
                                          applicationDelegate: applicationDelegate)
        } else {
            StatusItemAdapter(router: router, preferences: preferences, powerStore: powerStore,
                              applicationDelegate: applicationDelegate, openWindow: openWindow) {
                NSApplication.shared.sendAction(Selector(("showSettingsWindow:")), to: nil, from: nil)
            }
        }
    }
}

@available(macOS 14, *)
private struct ModernScenePresentationBridge: View {
    let router: AppRouter
    let preferences: PreferencesStore
    let powerStore: PowerReadingStore
    let applicationDelegate: WattApplicationDelegate
    @Environment(\.openWindow) private var openWindow
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        StatusItemAdapter(router: router, preferences: preferences, powerStore: powerStore,
                          applicationDelegate: applicationDelegate, openWindow: openWindow) {
            openSettings()
        }
    }
}
