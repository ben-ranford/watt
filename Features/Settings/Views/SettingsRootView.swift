import SwiftUI
import Combine

#if SWIFT_PACKAGE
import WattHelperShared
#endif

/// What is on this Mac when this copy of Watt? can't use the helper. "Not installed"
/// is only shown when nothing of the helper is there.
enum HelperInstallPresence: Equatable, Sendable {
    case notInstalled
    /// An install started but stopped before the helper was turned on.
    case unfinished
    /// The helper is set up, but for a different copy of Watt?.
    case otherCopy
    /// This copy is newer than the helper it is updating.
    case needsUpdate

    static func detect(pinsPresent: Bool, journalPresent: Bool, helperPresent: Bool) -> Self {
        if pinsPresent { return .otherCopy }
        if journalPresent || helperPresent { return .unfinished }
        return .notInstalled
    }

    /// Pins left by an older helper this copy is updating are not another copy.
    static func whileUpdateOutstanding(_ probed: Self) -> Self {
        switch probed {
        case .notInstalled: return .notInstalled
        case .unfinished, .otherCopy, .needsUpdate: return .needsUpdate
        }
    }

    /// Checks only whether the fixed protected paths exist. Nothing is opened.
    static func current() -> Self {
        func exists(_ url: URL) -> Bool { var info = stat(); return lstat(url.path, &info) == 0 }
        return detect(pinsPresent: exists(ProtectedHelperRecord.publicURL),
                      journalPresent: exists(ProtectedHelperRecord.directory.appendingPathComponent("installer-journal.json")),
                      helperPresent: exists(ProtectedHelperRecord.helperURL))
    }

    var statusTitle: String {
        switch self {
        case .notInstalled: return "Not installed"
        case .unfinished: return "Not finished"
        case .otherCopy: return "Other copy"
        case .needsUpdate: return "Needs update"
        }
    }
    var statusSubtitle: String {
        switch self {
        case .notInstalled: return HelperUnavailableReason.installationRequired.message
        case .unfinished: return "Helper setup didn’t finish. Install it again to finish setting it up."
        case .otherCopy: return "The helper is set up for a different copy of Watt?. Install it again to use it with this copy."
        case .needsUpdate: return "The helper is older than this copy of Watt?. Update it to use it with this copy."
        }
    }
    var componentsSubtitle: String {
        switch self {
        case .notInstalled: return "Helper not installed"
        case .unfinished: return "Helper setup didn’t finish"
        case .otherCopy: return "Helper set up for another copy"
        case .needsUpdate: return "Helper needs an update"
        }
    }
}

/// The build numbers Settings compares before it offers Install.
struct HelperInstallBuilds: Equatable, Sendable {
    var candidate: UInt64?
    var installed: UInt64?
    static let unknown = Self(candidate: nil, installed: nil)
}

/// Settings offers Install only when the installer will accept that install.
enum HelperInstallOffer {
    static func allowed(presence: HelperInstallPresence, candidate: UInt64?, installed: UInt64?) -> Bool {
        switch presence {
        case .notInstalled, .unfinished, .needsUpdate:
            return true
        case .otherCopy:
            guard let candidate, let installed else { return false }
            return HelperReplacementPolicy.explicitReinstallAccepted(candidate: candidate, installed: installed)
        }
    }

    static func statusSubtitle(presence: HelperInstallPresence, candidate: UInt64?, installed: UInt64?) -> String {
        switch presence {
        case .notInstalled, .unfinished, .needsUpdate:
            return presence.statusSubtitle
        case .otherCopy:
            if allowed(presence: presence, candidate: candidate, installed: installed) {
                return presence.statusSubtitle
            }
            if let candidate, let installed, candidate < installed {
                return "The helper is set up for a newer copy of Watt?. This copy is older, so it can’t replace that helper."
            }
            return "The helper is set up for a different copy of Watt?. This copy can’t replace the installed helper."
        }
    }
}

/// What the helper is for, in the words the install button sits beside.
enum HelperPurpose {
    static let explanation = "The helper lets Watt? show how much power your CPU, GPU and Neural Engine use and rank apps by relative energy impact. macOS only shares those readings with tools that have administrator access, so it asks for your password once. It also keeps Watt? in a protected folder, so only genuine Watt? updates can replace it."
    static let installing = "Installing the helper…"
}

enum HelperUnavailableReason: Equatable {
    case missingBundle, signingRequired, verificationFailed, configurationFailed, installationRequired

    static func configurationFailure(_ error: Error, packagedHelperPresent: Bool) -> Self {
        guard packagedHelperPresent else { return .missingBundle }
        if error is ProtectedTrustError { return .installationRequired }
        if let signing = error as? HelperSigningError {
            switch signing {
            case .missingTeam: return .signingRequired
            case .invalidRequirement, .invalidSignature: return .verificationFailed
            }
        }
        if let failure = error as? ServiceFailure, [.untrustedIdentity, .invalidData].contains(failure) {
            return .verificationFailed
        }
        return .configurationFailed
    }

    var message: String {
        switch self {
        case .missingBundle:
            return "This build does not include Watt? Helper. Install a complete build to enable CPU/GPU estimates."
        case .signingRequired:
            return "This build selected certificate-based helper trust but has no signing team configured. Release builds pin the helper by code hash."
        case .verificationFailed:
            return "Watt? Helper could not pass package or code-identity verification. Reinstall the verified GitHub build with the administrator installer."
        case .configurationFailed:
            return "Watt? Helper could not be configured. Relaunch Watt? or reinstall a complete build."
        case .installationRequired:
            return "Watt? Helper isn’t installed."
        }
    }
}

/// C05: system-owned grouped form and window chrome; shared preference bindings.
struct SettingsRootView: View {
    var helperExcerpt = false
    var componentsExcerpt = false
    var menuBarExcerpt = false
    /// J8.3's native launch fixture shows only the configured Menu Bar and General rows.
    /// Production Settings continues to use the complete shared preferences surface.
    var relaunchExcerpt = false
    var removalExcerpt = false
    var removedExcerpt = false
    var uninstallExcerpt = false
    var confirmUninstallExcerpt = false
    static let uninstallMessage = "Removes the helper, your settings and the login item, then moves Watt? to the Trash. Nothing is left behind."
    static let notificationsUnavailable = "Notifications unavailable. Allow Watt? in System Settings."

    static func chargerNotificationDetail(minutes: Int) -> String {
        "When your Mac draws more than the charger gives for \(PreferencesStore.chargerDurationLabel(minutes: minutes))."
    }
    static func fullyChargedNotificationDetail(percentage: Int) -> String {
        "When the battery reaches \(percentage)%."
    }
    static func lowBatteryNotificationDetail(percentage: Int) -> String {
        "When the battery falls to \(percentage)% or below."
    }

    /// Preference writes happen before the authorization prompt, so the toggle matches the stored intent.
    @MainActor
    static func updateNotification(_ keyPath: ReferenceWritableKeyPath<PreferencesStore, Bool>,
                                   enabled: Bool,
                                   preferences: PreferencesStore,
                                   router: AppRouter,
                                   store: PowerReadingStore) async {
        let turningOn = enabled && preferences[keyPath: keyPath] == false
        preferences[keyPath: keyPath] = enabled
        guard turningOn else { return }
        await router.authorizeNotifications(automatic: false)
        _ = await PowerNotificationDelivery.deliver(store: store, router: router)
    }
    static let removeHelperTitle = "Remove the helper?"
    static let removeHelperMessage = "Component readings and app energy impact stop. The menu bar switches to Delta. Turn the helper back on any time."
    static let helperRemovalNeedsAdministrator = "Removing the helper needs Touch ID or your administrator password. The helper is still on."
    static let componentsSubtitle = "Two fit."
    static let componentSelectionSubtitle = "Two fit. More crowd the menu bar."
    static let fullSettingsComponentSubtitle = "In Components mode. Two fit; more crowd the menu bar."
    static let title = "Watt? Settings"
    private enum FocusedControl: Hashable { case show }
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var powerStore: PowerReadingStore
    @State private var removal: AppRouter.SettingsRemoval?
    @State private var removalMessage: String?
    @State private var removing = false
    @State private var uninstallPresentation: UUID?
    @State private var surfaceVisible = false
    @State private var historyWindow = PowerHistoryWindow.hours
    @Environment(\.carbonSession) private var carbonSession
    @Environment(\.wattMotionSuppressed) private var motionSuppressed
    @FocusState private var focusedControl: FocusedControl?
    private var motionEnabled: Bool { surfaceVisible && !motionSuppressed }

    private var historySection: some View {
        Section {
            Picker(PowerHistoryCopy.range, selection: $historyWindow) {
                ForEach(PowerHistoryWindow.allCases) { window in
                    Text(window.title).tag(window)
                }
            }
            .accessibilityIdentifier("settings.history.range")
            PowerHistoryChartView(
                samples: powerStore.history?.samples ?? [],
                window: historyWindow,
                failure: powerStore.history?.failure)
                .wattFade(.reveal, when: historyWindow, enabled: motionEnabled)
        } header: {
            Text(PowerHistoryCopy.sectionTitle)
        } footer: {
            Text(PowerHistoryCopy.footer)
                .accessibilityIdentifier("settings.history.privacy")
        }
    }

    var body: some View {
        Group {
            if preferences.theme == .platinum {
                SettingsPlatinumView(helperExcerpt: helperExcerpt, componentsExcerpt: componentsExcerpt,
                                     menuBarExcerpt: menuBarExcerpt, relaunchExcerpt: relaunchExcerpt,
                                     removalExcerpt: removalExcerpt, removedExcerpt: removedExcerpt,
                                     uninstallExcerpt: uninstallExcerpt, confirmUninstallExcerpt: confirmUninstallExcerpt)
                    .modifier(HelperNotApprovedPresentation(router: router, preferences: preferences, origin: .settings))
            } else {
                standardSettings
            }
        }
        .onAppear(perform: router.refreshLoginItemStatus)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { notification in
            guard let window = notification.object as? NSWindow, window.title == Self.title else { return }
            router.refreshLoginItemStatus()
        }
    }

    @ViewBuilder
    private var standardSettings: some View {
        let intent = router.uninstallIntent
        let showsRemovedExcerpt = (removalExcerpt || removedExcerpt) && router.settingsHelperSetup.wasRemoved
        Form {
            if uninstallExcerpt {
                generalSection
            } else if showsRemovedExcerpt {
                Section("Menu Bar") {
                    Picker("Show", selection: $preferences.displayMode) {
                        ForEach(WattDisplayMode.allCases, id: \.self) { mode in
                            Text(mode.title).accessibilityLabel(mode.title).tag(mode)
                        }
                    }
                    .accessibilityIdentifier("settings.show")
                }
                SettingsHelperRows(setup: router.settingsHelperSetup, removing: removing,
                                   remove: { removal = .helper })
            } else if removalExcerpt {
                SettingsHelperRows(setup: router.settingsHelperSetup, removing: removing,
                                   remove: { removal = .helper })
            } else if relaunchExcerpt {
                Section("Menu Bar") {
                    Picker("Show", selection: $preferences.displayMode) {
                        ForEach(WattDisplayMode.allCases, id: \.self) { mode in
                            Text(mode.title).accessibilityLabel(mode.title).tag(mode)
                        }
                    }
                    .accessibilityIdentifier("settings.show")
                    Toggle("Show symbol", isOn: $preferences.showSymbol)
                        .accessibilityIdentifier("settings.showSymbol")
                }
                Section("General") {
                    Toggle("Open at login", isOn: $preferences.openAtLogin)
                        .accessibilityIdentifier("settings.openAtLogin")
                    SettingsLoginItemFeedback()
                    LabeledContent("Version", value: version)
                        .accessibilityIdentifier("settings.version")
                }
            } else {
                Section {
                    Picker("Show", selection: $preferences.displayMode) {
                        ForEach(WattDisplayMode.allCases, id: \.self) { mode in
                            Text(mode.title).accessibilityLabel(mode.title).tag(mode)
                        }
                    }
                    .accessibilityIdentifier("settings.show")
                    .focused($focusedControl, equals: .show)
                    if menuBarExcerpt {
                        LabeledContent {
                            ComponentSelectionMenu(preferences: preferences, powerStore: powerStore,
                                                   helper: router.settingsHelperSetup)
                        } label: {
                            Text("Components")
                            Text(componentsExcerpt || menuBarExcerpt
                                 ? Self.componentSelectionSubtitle
                                 : Self.fullSettingsComponentSubtitle)
                        }
                    }
                    if !helperExcerpt {
                        if !menuBarExcerpt {
                            Toggle("Show symbol", isOn: $preferences.showSymbol)
                                .accessibilityIdentifier("settings.showSymbol")
                        }
                        Picker("Precision", selection: $preferences.precision) {
                            ForEach(WattPrecision.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                        }
                        .accessibilityIdentifier("settings.precision")
                        if !menuBarExcerpt && MenuBarBatteryAvailability.isPresent(powerStore.currentReading) {
                            Picker("Show battery percentage", selection: $preferences.batteryPercentageStyle) {
                                ForEach(MenuBarBatteryPercentageStyle.allCases, id: \.self) { style in
                                    Text(style.title).tag(style)
                                }
                            }
                            .accessibilityIdentifier("settings.batteryPercentage")
                            .accessibilityHint("Adds the charge next to the reading, or shows only the charge.")
                            Picker("Menu bar icon", selection: $preferences.menuBarIcon) {
                                ForEach(MenuBarIconChoice.allCases, id: \.self) { choice in
                                    Text(choice.title).tag(choice)
                                }
                            }
                            .accessibilityIdentifier("settings.menuBarIcon")
                            .accessibilityHint("Battery follows the charge. It turns red when the battery is low and unplugged, and yellow in Low Power Mode.")
                        }
                    }
                    if !menuBarExcerpt && (!helperExcerpt || componentsExcerpt) {
                        LabeledContent {
                            ComponentSelectionMenu(preferences: preferences, powerStore: powerStore,
                                                   helper: router.settingsHelperSetup)
                        } label: {
                            Text("Components")
                            Text(componentsExcerpt
                                 ? Self.componentsSubtitle
                                 : Self.fullSettingsComponentSubtitle)
                        }
                    }
                } header: {
                    Text("Menu Bar")
                } footer: {
                    if !helperExcerpt && !menuBarExcerpt { Text("Menu bar full? Choose Icon and Watt? stays put.") }
                }
                if !helperExcerpt && !menuBarExcerpt {
                    Section("Readings") {
                        LabeledContent {
                            Picker("Update", selection: $preferences.updateInterval) {
                                ForEach(updateChoices, id: \.self) { Text($0).tag($0) }
                            }
                            .labelsHidden()
                            .accessibilityIdentifier("settings.update")
                            .accessibilityValue(preferences.updateInterval)
                            .accessibilityHint("Faster uses a little more energy.")
                        } label: {
                            Text("Update")
                            Text("Faster uses a little more energy.")
                        }
                        Toggle(isOn: $preferences.smoothReadings) {
                            Text("Smooth readings")
                            Text(preferences.smoothReadings
                                 ? "On: averages the last 5 seconds, so the number doesn’t jump."
                                 : "Off: shows each reading without averaging.")
                                .wattTextMotion(displayed: preferences.smoothReadings
                                                ? "On: averages the last 5 seconds, so the number doesn’t jump."
                                                : "Off: shows each reading without averaging.",
                                                number: nil, enabled: motionEnabled)
                        }
                        .accessibilityIdentifier("settings.smoothReadings")
                        Toggle(isOn: $preferences.appEnergyImpactEnabled) {
                            Text("App energy impact")
                                .foregroundStyle(router.settingsHelperSetup.canEnableAppEnergyImpact ? WattColors.primaryLabel : WattColors.disabledLabel)
                            Text(router.settingsHelperSetup.appEnergyImpactSubtitle)
                        }
                        .accessibilityIdentifier("settings.appEnergyImpact")
                        .disabled(!router.settingsHelperSetup.canEnableAppEnergyImpact)

                    }
                }
                if !helperExcerpt && !menuBarExcerpt {
                    if let session = carbonSession {
                        CarbonSettingsView(session: session)
                        Section("History") {
                            CarbonHistorySwitcher(session: session, powerStore: powerStore)
                        }
                    } else {
                        historySection
                    }
                    if powerStore.currentReading.batteryState != .noBattery,
                       powerStore.currentBatteryHealth != nil || !(powerStore.batteryHealthHistory?.samples.isEmpty ?? true) {
                        Section("Battery Health") {
                            BatteryHealthView(current: powerStore.currentBatteryHealth,
                                              samples: powerStore.batteryHealthHistory?.samples ?? [],
                                              failed: powerStore.batteryHealthHistory?.failed ?? false)
                        }
                    }
                }
                if !menuBarExcerpt {
                    SettingsHelperRows(setup: router.settingsHelperSetup,
                                       removing: removing,
                                       remove: { removal = .helper })
                }
                if helperExcerpt, let removalMessage {
                    Text(removalMessage).accessibilityIdentifier("settings.removalResult")
                        .wattFade(when: removalMessage, enabled: motionEnabled)
                }
                if !helperExcerpt && !menuBarExcerpt {
                    Section("Notifications") {
                        Toggle(isOn: notificationEnabled(\.chargerNotification)) {
                            Text("Charger can’t keep up")
                            Text(Self.chargerNotificationDetail(minutes: preferences.insufficientChargerMinutes))
                                .wattTextMotion(displayed: Self.chargerNotificationDetail(minutes: preferences.insufficientChargerMinutes),
                                                number: Double(preferences.insufficientChargerMinutes), enabled: motionEnabled)
                        }
                        .accessibilityIdentifier("settings.chargerNotification")
                        Picker("Duration", selection: notificationChoice(get: { preferences.insufficientChargerMinutes }, set: { preferences.insufficientChargerMinutes = $0 })) {
                            ForEach(thresholdChoices(PreferencesStore.insufficientChargerMinuteChoices, current: preferences.insufficientChargerMinutes), id: \.self) { minutes in
                                Text(PreferencesStore.chargerDurationLabel(minutes: minutes)).tag(minutes)
                            }
                        }
                        .accessibilityIdentifier("settings.chargerDuration")
                        Toggle(isOn: notificationEnabled(\.fullyChargedNotification)) {
                            Text("Fully charged")
                            Text(Self.fullyChargedNotificationDetail(percentage: preferences.fullyChargedPercentage))
                                .wattTextMotion(displayed: Self.fullyChargedNotificationDetail(percentage: preferences.fullyChargedPercentage),
                                                number: Double(preferences.fullyChargedPercentage), enabled: motionEnabled)
                        }
                        .accessibilityIdentifier("settings.fullyChargedNotification")
                        Picker("Fully charged at", selection: notificationChoice(get: { preferences.fullyChargedPercentage }, set: { preferences.fullyChargedPercentage = $0 })) {
                            ForEach(thresholdChoices(PreferencesStore.fullyChargedPercentageChoices, current: preferences.fullyChargedPercentage), id: \.self) { percentage in
                                Text("\(percentage)%").tag(percentage)
                            }
                        }
                        .accessibilityIdentifier("settings.fullyChargedPercentage")
                        Toggle(isOn: notificationEnabled(\.lowBatteryNotification)) {
                            Text("Low battery")
                            Text(Self.lowBatteryNotificationDetail(percentage: preferences.lowBatteryPercentage))
                                .wattTextMotion(displayed: Self.lowBatteryNotificationDetail(percentage: preferences.lowBatteryPercentage),
                                                number: Double(preferences.lowBatteryPercentage), enabled: motionEnabled)
                        }
                        .accessibilityIdentifier("settings.lowBatteryNotification")
                        Picker("Low battery at", selection: notificationChoice(get: { preferences.lowBatteryPercentage }, set: { preferences.lowBatteryPercentage = $0 })) {
                            ForEach(thresholdChoices(PreferencesStore.lowBatteryPercentageChoices, current: preferences.lowBatteryPercentage), id: \.self) { percentage in
                                Text("\(percentage)%").tag(percentage)
                            }
                        }
                        .accessibilityIdentifier("settings.lowBatteryPercentage")
                        if router.notificationAuthorization == .denied {
                            Text(Self.notificationsUnavailable)
                                .foregroundStyle(.secondary)
                                .accessibilityIdentifier("settings.notificationsUnavailable")
                                .wattFade(when: true, enabled: motionEnabled)
                        }
                    }
                    .wattAnimate(.reveal, value: router.notificationAuthorization == .denied, enabled: motionEnabled)
                    generalSection
                }
            }
        }
        .modifier(HelperNotApprovedPresentation(router: router, preferences: preferences, origin: .settings))
        .formStyle(.grouped)
        .wattObserveSurface($surfaceVisible)
        .pickerStyle(.menu)
        .toggleStyle(.switch)
        .buttonStyle(.bordered)
        .navigationTitle(Self.title)
        .defaultFocus($focusedControl, .show)
        .modifier(SettingsWindowFrame(
            width: settingsFrameWidth(showsRemovedExcerpt: showsRemovedExcerpt),
            intrinsicExcerpt: uninstallExcerpt || menuBarExcerpt || relaunchExcerpt || removalExcerpt || showsRemovedExcerpt,
            helperExcerpt: helperExcerpt,
            componentsExcerpt: componentsExcerpt))
        .alert(removal == .helper ? Self.removeHelperTitle : "Uninstall Watt?", isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), presenting: removal) { target in
            Button("Cancel", role: .cancel) {
                if let intent { router.cancelUninstall(intent) }
            }
            .keyboardShortcut(.cancelAction)
            Button(target == .helper ? "Remove" : "Uninstall", role: .destructive) {
                let presentation = uninstallPresentation
                removing = true
                Task {
                    let outcome: RemovalOutcome
                    if target == .helper {
                        outcome = await router.removeVerifiedHelper(preferences: preferences)
                    } else {
                        guard let intent, let confirmed = await router.confirmUninstall(intent) else {
                            removing = false
                            return
                        }
                        outcome = confirmed
                    }
                    guard router.isCurrentUninstallPresentation(presentation) else { return }
                    if target == .uninstall {
                        // The adapter owns cleanup; never rewrite preferences after uninstall.
                        switch outcome {
                        case .verifiedAbsent: removalMessage = "Watt? removed."
                        case .cancelled: removalMessage = nil
                        case .adminRequired: removalMessage = "Administrator access is required. Use the Watt? installer to remove this installation."
                        case .handoffAccepted: removalMessage = "Watt? will close while removal finishes."
                        default: removalMessage = "Removal could not be verified. No successful removal has been reported."
                        }
                    } else if case .verifiedAbsent = outcome {
                        preferences.componentReadings = false
                        router.settingsHelperSetup.resetAfterVerifiedRemoval()
                        removalMessage = target == .helper ? "Helper removed." : "Watt? removed."
                    } else if case .adminRequired = outcome {
                        removalMessage = "Administrator access is required. Use the Watt? installer to remove the helper."
                    } else if case .failed(.adminRequired) = outcome {
                        removalMessage = Self.helperRemovalNeedsAdministrator
                    } else if case .cancelled = outcome {
                        removalMessage = nil
                    } else {
                        removalMessage = "Removal could not be verified. No successful removal has been reported."
                    }
                    removing = false
                }
            }
        } message: { target in
            Text(target == .helper ? Self.removeHelperMessage : Self.uninstallMessage)
        }
        .onAppear {
            removing = false
            uninstallPresentation = router.beginUninstallPresentation()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.willCloseNotification)) { notification in
            guard let window = notification.object as? NSWindow,
                  window.title == Self.title else { return }
            router.closeUninstallPresentation(uninstallPresentation)
            uninstallPresentation = nil
            removal = nil
        }
        .onDisappear {
            router.closeUninstallPresentation(uninstallPresentation)
            uninstallPresentation = nil
            removal = nil
        }
        .task {
            guard let bridge = router.notificationBridge else { return }
            router.notificationAuthorization = await bridge.authorization()
        }
        .task {
            #if DEBUG
            if J122FixtureLaunch.requested || J113FixtureLaunch.requested,
               router.requestUninstall(presentation: uninstallPresentation, removing: removing) {
                removal = .uninstall
            }
            if J91FixtureLaunch.requested {
                // Fixture preparation verifies its injected helper before opening Settings.
                // Presenting confirmation itself must never perform removal or registration.
                removal = .helper
            }
            #endif
        }
    }

    private func settingsFrameWidth(showsRemovedExcerpt: Bool) -> CGFloat {
        if uninstallExcerpt || (removalExcerpt && router.settingsHelperSetup.reconnectedFromLastInstall) {
            return 540
        }
        if helperExcerpt || menuBarExcerpt || relaunchExcerpt || removalExcerpt || showsRemovedExcerpt {
            return WattSpacing.settingsExcerptWidth
        }
        return WattSpacing.settingsWidth
    }

    private var generalSection: some View {
        Section("General") {
            SettingsThemeControls()
            Toggle("Open at login", isOn: $preferences.openAtLogin)
                .accessibilityIdentifier("settings.openAtLogin")
            SettingsLoginItemFeedback()
            if !confirmUninstallExcerpt {
                Toggle("Check for updates automatically", isOn: $preferences.checkForUpdatesAutomatically)
                    .accessibilityIdentifier("settings.automaticUpdates")
                LabeledContent {
                    if router.offersReadyInstall {
                        Button("Install Update") { router.present(.softwareUpdate) }
                            .wattControlLabel("Install Update")
                            .accessibilityIdentifier("settings.checkForUpdatesNow")
                    } else {
                        Button("Check for Updates Now") { router.checkForUpdatesNow() }
                            .disabled(!router.canCheckForUpdates)
                            .wattControlLabel("Check for Updates Now")
                            .accessibilityIdentifier("settings.checkForUpdatesNow")
                    }
                } label: {
                    Text("Check for Updates")
                    if let reason = router.updateUnavailableReason {
                        Text(reason)
                            .accessibilityIdentifier("settings.updateUnavailable")
                            .wattFade(when: reason, enabled: motionEnabled)
                    }
                }
            }
            LabeledContent {
                Button("Uninstall…", role: .destructive) {
                    if router.requestUninstall(presentation: uninstallPresentation, removing: removing) {
                        removalMessage = nil
                        removal = .uninstall
                    }
                }
                    .disabled(!router.canRequestUninstall(presentation: uninstallPresentation, removing: removing))
                    .accessibilityIdentifier("settings.uninstall")
            } label: {
                Text("Uninstall Watt?")
                Text(confirmUninstallExcerpt ? Self.uninstallMessage : "Removes the helper and your settings, then moves Watt? to the Trash.")
            }
            if !confirmUninstallExcerpt {
                LabeledContent("Version", value: version)
                    .accessibilityIdentifier("settings.version")
            }
            if let removalMessage {
                Text(removalMessage).accessibilityIdentifier("settings.removalResult")
                    .wattFade(when: removalMessage, enabled: motionEnabled)
            }
            if preferences.persistenceFailure != nil {
                Text("Your settings could not be saved.").foregroundStyle(.secondary)
                    .wattFade(when: preferences.persistenceFailure != nil, enabled: motionEnabled)
            }
        }
        .wattAnimate(.reveal, value: removalMessage, enabled: motionEnabled)
    }

    private func notificationEnabled(_ keyPath: ReferenceWritableKeyPath<PreferencesStore, Bool>) -> Binding<Bool> {
        Binding {
            preferences[keyPath: keyPath]
        } set: { enabled in
            Task {
                await Self.updateNotification(keyPath, enabled: enabled, preferences: preferences, router: router, store: powerStore)
            }
        }
    }

    private func notificationChoice(get: @escaping () -> Int, set: @escaping (Int) -> Void) -> Binding<Int> {
        Binding(get: get) { value in
            set(value)
            Task { await PowerNotificationDelivery.deliver(store: powerStore, router: router) }
        }
    }

    private func thresholdChoices(_ presets: [Int], current: Int) -> [Int] {
        presets.contains(current) ? presets : [current] + presets
    }

    private var updateChoices: [String] {
        let choices = ["Every second", "Every 2 seconds", "Every 5 seconds"]
        return choices.contains(preferences.updateInterval) ? choices : [preferences.updateInterval] + choices
    }
    private var version: String {
        "\(Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0") (\(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"))"
    }
}

/// Full Settings scrolls. Fixture excerpts keep the height they already had.
/// Section footers, including the helper explanation, stay with their sections.
private struct SettingsWindowFrame: ViewModifier {
    var width: CGFloat
    var intrinsicExcerpt: Bool
    var helperExcerpt: Bool
    var componentsExcerpt: Bool

    @ViewBuilder
    func body(content: Content) -> some View {
        if intrinsicExcerpt || helperExcerpt {
            content
                .frame(width: width)
                .fixedSize(horizontal: false, vertical: intrinsicExcerpt)
                .frame(minHeight: pinnedHeight, idealHeight: pinnedHeight, maxHeight: pinnedHeight)
        } else {
            ScrollView(.vertical) {
                content
                    .frame(width: width)
                    .fixedSize(horizontal: false, vertical: true)
                    .scrollDisabled(true)
            }
            .accessibilityIdentifier("settings.scroll")
            .frame(minWidth: width, idealWidth: width, maxWidth: width,
                   minHeight: WattSpacing.settingsContentHeight,
                   idealHeight: WattSpacing.settingsContentHeight,
                   maxHeight: WattSpacing.settingsContentHeight)
        }
    }

    private var pinnedHeight: CGFloat? {
        guard !intrinsicExcerpt, helperExcerpt else { return nil }
        return componentsExcerpt ? 330 : WattSpacing.settingsExcerptHeight
    }
}

struct SettingsLoginItemFeedback: View {
    var platinum = false
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var router: AppRouter
    private let approvalActionTitle = "Open Login Items"

    var body: some View {
        if preferences.persistenceFailure == nil, let loginItem = router.loginItem,
           let message = Self.message(for: loginItem) {
            if platinum {
                PlatinumSettingRow(title: message) {
                    if loginItem.needsSystemSettings {
                        PlatinumPushButton(title: approvalActionTitle, action: router.openApprovalSettings)
                    }
                }
            } else if loginItem.needsSystemSettings {
                LabeledContent {
                    Button(approvalActionTitle, action: router.openApprovalSettings)
                } label: {
                    Text(message)
                }
            } else {
                Text(message).foregroundStyle(.secondary)
            }
        }
    }

    static func message(for loginItem: LoginReconciliation) -> String? {
        if loginItem.needsSystemSettings { return "Watt? needs macOS approval to open at login." }
        if loginItem.desiredEnabled && !loginItem.effectiveEnabled {
            return "Watt? could not register to open at login."
        }
        if !loginItem.desiredEnabled && (loginItem.effectiveEnabled || loginItem.status == .requiresApproval) {
            return "Watt? could not remove its login item."
        }
        return nil
    }
}

/// Shared native rows for Settings and the J2.3/J2.4 excerpt fixtures.
struct SettingsHelperRows: View {
    static let reconnectNote = "Reconnected from your last install."
    static let helperTitle = "Helper"
    static let statusTitle = "Status"
    static let pendingSubtitle = "Turn on “Watt? Helper” in Login Items & Extensions."
    static let pendingStatus = "Waiting for approval…"
    static let openSettings = "Open System Settings"
    static let statusSubtitle = "Reading CPU and GPU power."
    static let offSubtitle = "The helper isn’t running."
    static let privacy = "Reads power sensors only. No network, nothing leaves this Mac."
    static let turnOn = "Turn On…"
    static let approvalNote = "Administrator approval is required in Login Items & Extensions."
    @ObservedObject var setup: SettingsHelperSetup
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.wattMotionSuppressed) private var motionSuppressed
    @State private var surfaceVisible = false
    let removing: Bool
    let remove: () -> Void
    private var motionEnabled: Bool { surfaceVisible && !motionSuppressed }
    private var motionToken: HelperMotionToken {
        HelperMotionToken(state: setup.state, installing: setup.isInstalling, loading: setup.isLoading,
                          message: setup.message, helperOn: setup.helperOn, wasRemoved: setup.wasRemoved,
                          canInstall: setup.canInstallHelper, canRemove: setup.canRemoveHelper,
                          canRepair: setup.canRepairHelper)
    }

    private struct HelperMotionToken: Equatable {
        var state: SettingsHelperSetup.State
        var installing: Bool
        var loading: Bool
        var message: String?
        var helperOn: Bool
        var wasRemoved: Bool
        var canInstall: Bool
        var canRemove: Bool
        var canRepair: Bool
    }

    var body: some View {
        Section {
            LabeledContent {
                Text(setup.statusTitle)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.helper.status")
                    .wattTextMotion(displayed: setup.statusTitle, number: nil, enabled: motionEnabled)
            } label: {
                Text(Self.statusTitle)
                if !setup.isRemoving {
                    Text(setup.statusSubtitle)
                        .wattTextMotion(displayed: setup.statusSubtitle, number: nil, enabled: motionEnabled)
                }
            }
            LabeledContent {
                if setup.state == .requiresApproval && !setup.isRemoving {
                    Button(Self.openSettings) { router.openApprovalSettings() }
                        .buttonStyle(.borderedProminent)
                        .disabled(removing)
                        .accessibilityIdentifier("settings.helper.openSettings")
                        .wattFade(.state, when: setup.state, enabled: motionEnabled)
                }
                if setup.canRepairHelper && !setup.isRemoving {
                    Button("Repair Helper…") { Task { await setup.repairHelper() } }
                        .disabled(removing || setup.isLoading)
                        .accessibilityIdentifier("settings.helper.repair")
                        .wattFade(.state, when: setup.canRepairHelper, enabled: motionEnabled)
                }
                if setup.canInstallHelper && !setup.isRemoving {
                    Button(setup.helperInstallButtonTitle) { Task { await setup.installFromInterface(preferences: preferences) } }
                        .disabled(removing || setup.isInstalling)
                        .wattControlLabel(setup.helperInstallButtonTitle)
                        .accessibilityIdentifier("settings.helper.install")
                        .wattFade(.state, when: setup.helperInstallButtonTitle, enabled: motionEnabled)
                } else if setup.canRemoveHelper || setup.isRemoving {
                    Button("Remove…", action: remove)
                        .buttonStyle(.bordered)
                        .disabled(removing || setup.isLoading || setup.isRemoving)
                        .accessibilityIdentifier("settings.helper.remove")
                        .wattFade(.state, when: setup.canRemoveHelper || setup.isRemoving, enabled: motionEnabled)
                } else if !setup.helperServiceAvailable {
                    Text(setup.actionTitle)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.helper.turnOn")
                        .wattFade(.state, when: setup.actionTitle, enabled: motionEnabled)
                } else {
                    if setup.wasRemoved {
                        Button(setup.actionTitle) { Task { await setup.turnOn(preferences: preferences) } }
                            .buttonStyle(.bordered)
                            .disabled(removing || !setup.canTurnOn)
                            .accessibilityIdentifier("settings.helper.turnOn")
                            .wattFade(.state, when: setup.wasRemoved, enabled: motionEnabled)
                    } else {
                        Button(setup.actionTitle) { Task { await setup.turnOn(preferences: preferences) } }
                        .buttonStyle(.borderedProminent)
                        .disabled(removing || !setup.canTurnOn)
                        .accessibilityIdentifier("settings.helper.turnOn")
                        .wattFade(.state, when: setup.actionTitle, enabled: motionEnabled)
                    }
                }
            } label: {
                Text(Self.helperTitle)
                if setup.helperServiceAvailable && !setup.wasRemoved && setup.state != .requiresApproval {
                    Text(Self.privacy)
                }
            }
            if setup.helperOn, let captureDiagnostic = setup.captureDiagnostic {
                Button("Export Helper Diagnostic…") { Task { await captureDiagnostic() } }
                    .accessibilityIdentifier("settings.helper.diagnostic")
                    .wattFade(.reveal, when: setup.helperOn, enabled: motionEnabled)
            }
            if setup.isLoading || setup.isInstalling {
                ProgressView().accessibilityLabel("Checking helper")
                    .wattFade(.state, when: setup.isLoading || setup.isInstalling, enabled: motionEnabled)
            }
            if let message = setup.message {
                Text(message).accessibilityIdentifier("settings.helper.result")
                    .wattFade(.state, when: message, enabled: motionEnabled)
            }
            if setup.state == .denied {
                Button("Open System Settings") { router.openApprovalSettings() }
                    .wattFade(.state, when: setup.state, enabled: motionEnabled)
            }
            if setup.isLoading {
                Button("Cancel", role: .cancel) { setup.cancel() }
                    .wattFade(.state, when: setup.isLoading, enabled: motionEnabled)
            }
        } header: {
            Text(Self.helperTitle)
        } footer: {
            if setup.helperOn && setup.reconnectedFromLastInstall {
                Text(Self.reconnectNote).font(.footnote).foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.helper.reconnected")
                    .wattFade(.reveal, when: setup.reconnectedFromLastInstall, enabled: motionEnabled)
            } else if setup.canInstallHelper && !setup.isRemoving {
                Text(HelperPurpose.explanation)
                    .accessibilityIdentifier("settings.helper.purpose")
            } else if setup.helperServiceAvailable && !setup.wasRemoved && !setup.helperOn
                        && setup.state != .requiresApproval && !setup.isRemoving {
                Text(Self.approvalNote)
                    .wattFade(.reveal, when: setup.state, enabled: motionEnabled)
            }
        }
        .wattAnimate(.state, value: motionToken, enabled: motionEnabled)
        .wattObserveSurface($surfaceVisible)
        .onExitCommand {
            if setup.isLoading || setup.state == .requiresApproval { setup.cancel() }
        }
        .task { await setup.refreshStatus(preferences: preferences) }
        .onDisappear { setup.close() }
        .onChange(of: scenePhase) { phase in
            if phase == .active { Task { await setup.refreshStatus(preferences: preferences) } }
        }
    }
}

/// Settings presentation over the shared approval coordinator. No OS approval is synthesized.
@MainActor
final class SettingsHelperSetup: ObservableObject {
    enum State: Equatable { case notDetermined, loading, requiresApproval, denied, connected, cancelled, failed(ServiceFailure) }
    @Published private(set) var state: State = .notDetermined {
        didSet {
            guard state != oldValue else { return }
            if state != .requiresApproval && state != .loading {
                approvalDeadline?.cancel()
                approvalDeadline = nil
            }
            if state == .connected {
                wasRemoved = false
                hasVerifiedConnection = true
                authenticatedAt = Date()
            }
            // Only verified loss after an authenticated connection is J3.2, not first setup.
            if hasVerifiedConnection && (state == .denied || state == .requiresApproval
                || state == .failed(.disconnected)) {
                helperSwitchedOff = true
                failureReported = true // Runtime revocation is a panel state, not J3.1.
            }
            let reason: ServiceFailure
            switch state {
            case .denied: reason = .denied
            case .cancelled: reason = .cancelled
            case .failed(.timedOut): reason = .timedOut
            default: return
            }
            if !helperSwitchedOff { activePreferences?.componentReadings = false }
            if !failureReported {
                failureReported = true
                onNotApproved(reason)
            }
        }
    }
    /// Set only after the removal adapter has verified absence, never by a registration reply.
    @Published private(set) var wasRemoved = false
    @Published private(set) var isRemoving = false

    func beginRemoval() -> Bool {
        guard !isRemoving else { return false }
        isRemoving = true
        return true
    }

    func endRemoval() {
        isRemoving = false
    }
    @Published private(set) var helperSwitchedOff = false
    @Published private(set) var reconnectedFromLastInstall = false
    func acceptVerifiedReconnect() {
        attempt = UUID()
        activeToken = nil
        approvals.reconcileEffective(.connected)
        state = .connected
        reconnectedFromLastInstall = true
    }
    private var hasVerifiedConnection = false
    private var authenticatedAt: Date?
    /// Called only with a validated telemetry-store update, not registration acknowledgement.
    func confirmRecoveredComponents(_ reading: PowerReading) {
        guard helperSwitchedOff, helperOn, let authenticatedAt,
              reading.source == .helper, reading.freshness == .fresh,
              reading.timestamp >= authenticatedAt, reading.timestamp <= Date(),
              reading.capabilities.components == .available, !reading.components.isEmpty,
              (try? reading.validate()) != nil else { return }
        helperSwitchedOff = false
    }
    private var failureReported = false
    var onNotApproved: (ServiceFailure) -> Void = { _ in }
    private weak var activePreferences: PreferencesStore?
    let approvals: HelperApprovalStore
    @Published var service: (any HelperService)? {
        didSet {
            installResult = nil
            attempt = UUID()
            activeToken = nil
            approvals.close(.settings)
            ipcResponding = false
            componentsOptInArmed = false
            componentsOptInBlocked = false
            componentsOptInProbe?.cancel()
            componentsOptInProbe = nil
            state = .notDetermined
            observeLifecycle()
        }
    }
    private var lifecycleObservation: AnyCancellable?
    private var activeToken: ApprovalToken?
    private var attempt = UUID()
    private var approvalDeadline: Task<Void, Never>?
    var approvalTimeoutNanoseconds: UInt64 = 120_000_000_000

    private func awaitApprovalDeadline() {
        guard activeToken != nil, approvalDeadline == nil else { return }
        approvalDeadline = Task { [weak self, delay = approvalTimeoutNanoseconds] in
            do { try await Task.sleep(nanoseconds: delay) } catch { return }
            guard let self, self.activeToken != nil else { return }
            self.attempt = UUID() // Invalidate any foreground query that is still in flight.
            self.applyStatus(.failed(.timedOut))
        }
    }
    deinit { componentsOptInProbe?.cancel() }

    init(service: (any HelperService)? = nil, approvals: HelperApprovalStore? = nil) {
        self.service = service
        self.approvals = approvals ?? HelperApprovalStore()
        observeLifecycle()
    }
    var installHelper: (() async -> ServiceFailure?)?
    @Published private(set) var isInstalling = false
    @Published var installResult: String?
    var canInstallHelper: Bool {
        installHelper != nil && service == nil && !helperOn && unavailableReason == .installationRequired
            && HelperInstallOffer.allowed(presence: installPresence,
                                          candidate: installBuilds.candidate,
                                          installed: installBuilds.installed)
    }
    /// "Update Helper…" retries a launch update that did not finish. A first install stays "Install Helper…".
    var helperInstallButtonTitle: String {
        installPresence == .needsUpdate ? "Update Helper…" : "Install Helper…"
    }
    /// True after a launch update stopped, once Settings can show the password dialog again.
    var canRetryHelperUpdate: Bool { launchUpdate.canRetry && canInstallHelper && !isInstalling }
    private(set) var launchUpdate = LaunchHelperUpdateSession()
    /// Injected so the wait, cancel, and retry steps can move time without sleeping.
    var helperUpdateNow: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
    private var helperUpdateOutstanding = false

    func installFromInterface(preferences: PreferencesStore? = nil) async -> ServiceFailure? {
        if let preferences { activePreferences = preferences }
        guard canInstallHelper, !isInstalling, let installHelper else { return .unknownStatus }
        if launchUpdate.canRetry {
            launchUpdate.retry(now: helperUpdateNow())
        }
        isInstalling = true
        installResult = nil
        let failure = await installHelper()
        isInstalling = false
        if let failure {
            if helperUpdateOutstanding {
                launchUpdate.record(failure)
                installResult = Self.launchUpdateFailureMessage(failure)
            } else {
                installResult = Self.installFailureMessage(failure)
            }
            installPresence = displayedPresence(presenceProbe())
            installBuilds = installBuildsProbe()
        } else {
            helperUpdateOutstanding = false
            launchUpdate.finish(nil)
            installPresence = presenceProbe()
            installBuilds = installBuildsProbe()
            if let activePreferences { armComponentsOptIn(activePreferences) }
        }
        return failure
    }

    private var componentsOptInArmed = false
    /// Remove Helper sets this so a late answer from the helper that just left cannot opt in again.
    private var componentsOptInBlocked = false
    private(set) var componentsOptInProbe: Task<Void, Never>?

    /// An install can return before the helper is answering. Remember that Components
    /// should turn on at the first answer, including one that arrives later.
    func armComponentsOptIn(_ preferences: PreferencesStore, retry: Bool = true,
                            pause: @escaping @MainActor () async throws -> Void = {
                                try await Task.sleep(for: .seconds(2))
                            }) {
        activePreferences = preferences
        componentsOptInBlocked = false
        componentsOptInArmed = true
        if helperResponding {
            persistComponentsOptIn()
            return
        }
        componentsOptInProbe?.cancel()
        guard retry else { return }
        componentsOptInProbe = Task { [weak self] in
            for _ in 0..<10 {
                if Task.isCancelled { return }
                do { try await pause() } catch { return }
                guard !Task.isCancelled, let self, self.componentsOptInArmed else { return }
                if self.helperResponding {
                    self.persistComponentsOptIn()
                    return
                }
                await self.refreshStatus()
                if self.helperResponding {
                    self.persistComponentsOptIn()
                    return
                }
            }
        }
    }

    private func persistComponentsOptIn() {
        guard componentsOptInArmed else { return }
        storeComponentsPreferenceIfAnswering()
        componentsOptInArmed = false
        componentsOptInProbe?.cancel()
        componentsOptInProbe = nil
    }

    /// Installed, approved, and answering stores Components on. Removal in this process does not.
    private func storeComponentsPreferenceIfAnswering() {
        guard !componentsOptInBlocked, helperResponding, let activePreferences else { return }
        guard !activePreferences.componentReadings else { return }
        activePreferences.componentReadings = true
        ComponentDiagnostics.preference(on: true, reason: "helper answering")
    }

    /// Asks the helper whether it is answering. The menu bar uses this at launch
    /// and when the dropdown opens, without opening Settings.
    func probeForMenuBar(preferences: PreferencesStore) async {
        await refreshStatus(preferences: preferences)
    }

    /// The privileged helper answered, or its session ended, while this process kept running.
    func noteHelperResponding(_ responding: Bool) {
        if componentsOptInBlocked {
            ipcResponding = false
            return
        }
        ipcResponding = responding
        // Removal deliberately drops IPC before asking macOS for authorization.
        if isRemoving && !responding { return }
        // A working helper does not consult the "can't use it" disk check.
        // That check is for the off state, and it has to move while Watt is open.
        if !responding || !helperServiceAvailable {
            installPresence = displayedPresence(presenceProbe())
            installBuilds = installBuildsProbe()
        }
        if responding {
            persistComponentsOptIn()
            storeComponentsPreferenceIfAnswering()
            return
        }
        if hasVerifiedConnection {
            helperSwitchedOff = true
            guard state == .connected else { return }
            attempt = UUID()
            failureReported = true
            applyStatus(.failed(.disconnected))
        }
    }
    /// Every failed install ends with a message, so the button never just resets.
    static func installFailureMessage(_ failure: ServiceFailure) -> String {
        switch failure {
        case .cancelled: return "Helper installation was cancelled."
        case .timedOut: return "Installing the helper took too long, so Watt? stopped waiting. Try again."
        case .incompatibleVersion: return "This copy of Watt? is older than the installed helper, so it was not replaced."
        case .untrustedIdentity: return "This copy of Watt? didn’t pass its code signature check, so the helper was not installed."
        case .invalidData: return "Watt? didn’t install the helper. This copy was not accepted."
        default: return "Watt? couldn’t install the helper. Try again."
        }
    }

    /// Shown once when launch tried to update an older helper and did not finish.
    static func launchUpdateFailureMessage(_ failure: ServiceFailure) -> String {
        switch failure {
        case .cancelled: return "The helper update was cancelled. You can update it again in Settings. Watt? will keep running."
        case .timedOut: return "Updating the helper took too long, so Watt? stopped waiting. You can update it again in Settings. Watt? will keep running."
        case .incompatibleVersion: return "This copy of Watt? is older than the installed helper, so it was not updated. Watt? will keep running."
        case .untrustedIdentity: return "This copy of Watt? didn’t pass its code signature check, so the helper was not updated. Watt? will keep running."
        case .invalidData: return "Watt? didn’t update the helper. This copy was not accepted. Watt? will keep running."
        default: return "Watt? couldn’t update the helper. You can update it again in Settings. It will keep running."
        }
    }

    static let launchUpdateConnectionMessage = "Watt? updated the helper, but this copy couldn’t connect to it. Quit and open Watt? again."

    /// This copy is newer than the installed helper, so launch will ask to update it.
    func noteOlderHelperNeedsUpdate() {
        beginHelperUpdateWait(.untilThePersonAnswers)
    }

    func noteLaunchHelperUpdateStarted() {
        beginHelperUpdateWait(.untilThePersonAnswers)
    }

    func noteLaunchHelperUpdateFinished() {
        isInstalling = false
    }

    /// The helper update wrote this build. Later connection trouble is not "needs update".
    func noteOlderHelperUpdateSucceeded() {
        helperUpdateOutstanding = false
        isInstalling = false
        launchUpdate.finish(nil)
        installPresence = presenceProbe()
        installBuilds = installBuildsProbe()
    }

    /// Starts a wait. The same wait keeps its clock, so a second note does not move the deadline.
    func beginHelperUpdateWait(_ wait: HelperInstallWait) {
        helperUpdateOutstanding = true
        isInstalling = true
        installResult = nil
        if launchUpdate.phase != .waiting(wait) {
            launchUpdate.begin(wait, now: helperUpdateNow())
        }
        installPresence = HelperInstallPresence.whileUpdateOutstanding(presenceProbe())
        installBuilds = installBuildsProbe()
    }

    /// Applies the injected clock. Waiting on the password dialog stays waiting.
    func advanceHelperUpdateWait() {
        let before = launchUpdate.phase
        launchUpdate.advance(to: helperUpdateNow())
        guard launchUpdate.phase != before, case .needsRetry(let failure) = launchUpdate.phase else { return }
        isInstalling = false
        helperUpdateOutstanding = true
        installResult = Self.launchUpdateFailureMessage(failure)
        installPresence = HelperInstallPresence.whileUpdateOutstanding(presenceProbe())
        installBuilds = installBuildsProbe()
    }

    /// Records the one launch attempt. It does not start another install.
    func recordLaunchHelperUpdateFailure(_ failure: ServiceFailure?, presence: HelperInstallPresence, connectedAfterUpdate: Bool = false) {
        isInstalling = false
        if connectedAfterUpdate {
            helperUpdateOutstanding = false
            launchUpdate.stop()
            installResult = Self.launchUpdateConnectionMessage
            installPresence = presence
            return
        }
        helperUpdateOutstanding = true
        launchUpdate.record(failure ?? .unknownStatus)
        installResult = Self.launchUpdateFailureMessage(failure ?? .unknownStatus)
        installPresence = HelperInstallPresence.whileUpdateOutstanding(presence)
    }

    private func displayedPresence(_ probed: HelperInstallPresence) -> HelperInstallPresence {
        helperUpdateOutstanding ? HelperInstallPresence.whileUpdateOutstanding(probed) : probed
    }
    var captureDiagnostic: (() async -> Void)?
    private var repairReceipt: (() -> OperationReceipt)?
    private var pendingRepair: () -> Bool = { false }

    func configureRepair(receipt: @escaping () -> OperationReceipt, pending: @escaping () -> Bool = { false }) {
        repairReceipt = receipt
        pendingRepair = pending
    }

    var canRepairHelper: Bool {
        repairReceipt != nil && (canRemoveHelper || pendingRepair()) && !helperOn
            && state != .requiresApproval && !isLoading
    }

    var canUpdateConnectedHelper: Bool {
        repairReceipt != nil && helperOn && !isLoading
            && (service as? HelperLifecycleAdapter)?.canReplaceConnectedHelper == true
    }

    func repairHelper(connectedIncompatible: Bool = false) async {
        guard connectedIncompatible ? canUpdateConnectedHelper : canRepairHelper,
              let lifecycle = service as? HelperLifecycleAdapter, let repairReceipt else { return }
        if connectedIncompatible { installResult = nil }
        let current = UUID(); attempt = current
        state = .loading
        let result = await lifecycle.update(receipt: repairReceipt())
        guard current == attempt else { return }
        switch result {
        case .success(.connected): applyStatus(.connected)
        case .success(.awaitingApproval): applyStatus(.pending)
        case .failure(let error):
            if connectedIncompatible { installResult = Self.installFailureMessage(error) }
            applyStatus(.failed(error))
        default: applyStatus(.unknown)
        }
    }

    var canRemoveHelper: Bool {
        helperOn || (service as? HelperLifecycleAdapter)?.registrationPresent == true
    }
    @Published var unavailableReason: HelperUnavailableReason = .missingBundle
    var helperServiceAvailable: Bool { service != nil || helperOn }
    /// Refines "not installed" with what is actually on disk. Re-read it when the
    /// helper is installed, starts or stops answering, or an install fails.
    /// A launch check alone goes stale while Watt stays open.
    @Published var installPresence: HelperInstallPresence = .notInstalled
    var presenceProbe: @MainActor () -> HelperInstallPresence = { .notInstalled }
    /// This copy's build and the installed helper's build. Unknown means Settings
    /// will not offer a replacement it cannot prove the installer will accept.
    @Published var installBuilds = HelperInstallBuilds.unknown
    var installBuildsProbe: @MainActor () -> HelperInstallBuilds = { .unknown }
    /// Set when `ProductionHelperIPC` gets a ping reply, and cleared when that session ends.
    @Published private(set) var ipcResponding = false
    var componentsInstallSubtitle: String { installPresence.componentsSubtitle }
    /// The helper is installed or enabled and answering. This is what Components shows as on.
    var helperResponding: Bool { helperOn || ipcResponding }
    var canEnableAppEnergyImpact: Bool { helperResponding && !isRemoving }
    var appEnergyImpactSubtitle: String {
        canEnableAppEnergyImpact
            ? "Ranks apps while the panel is open. Component readings pause during sampling. App activity stays on this Mac."
            : "Install and enable the helper to rank apps by relative energy impact."
    }
    var hasHelperForComponents: Bool {
        // Verified removal can leave a service adapter alive in this process.
        helperResponding || installPresence != .notInstalled || (helperServiceAvailable && !wasRemoved)
    }
    /// Sticky loss from an earlier session. A helper that is answering again is not off.
    var componentsHeldOff: Bool { helperSwitchedOff && !helperResponding }
    var statusTitle: String {
        if isRemoving { return "Removing…" }
        guard helperServiceAvailable else {
            return unavailableReason == .installationRequired ? installPresence.statusTitle : "Unavailable"
        }
        return state == .requiresApproval ? SettingsHelperRows.pendingStatus : helperResponding ? "On" : "Off"
    }
    var statusSubtitle: String {
        guard helperServiceAvailable else {
            guard unavailableReason == .installationRequired else { return unavailableReason.message }
            return HelperInstallOffer.statusSubtitle(presence: installPresence,
                                                     candidate: installBuilds.candidate,
                                                     installed: installBuilds.installed)
        }
        if state == .requiresApproval { return SettingsHelperRows.pendingSubtitle }
        return helperResponding ? SettingsHelperRows.statusSubtitle : SettingsHelperRows.offSubtitle
    }
    var isLoading: Bool { state == .loading }
    // Preferences and telemetry samples are not evidence that a helper is installed/alive.
    var helperOn: Bool {
        guard state == .connected, hasVerifiedConnection else { return false }
        if let lifecycle = service as? HelperLifecycleAdapter { return lifecycle.state == .connected }
        return true // Verified P05 reconnect is also evidence, even without a Settings-owned service.
    }
    // Unsigned builds have no registration-capable service.
    var canTurnOn: Bool { service != nil && !isLoading && !helperResponding }

    private func observeLifecycle() {
        lifecycleObservation = nil
        guard let lifecycle = service as? HelperLifecycleAdapter else { return }
        lifecycleObservation = lifecycle.$state.sink { [weak self] updated in
            guard let self, !self.isRemoving, self.state == .connected, updated != .connected else { return }
            // Adapter publishes on its MainActor, including disconnect/IPC failure/revocation.
            self.attempt = UUID()
            self.helperSwitchedOff = true // Loss stays visible even if withdrawing intent cannot persist.
            self.failureReported = true
            self.applyStatus(updated == .awaitingApproval ? .pending :
                updated == .disabled ? .failed(.denied) : .failed(.disconnected))
        }
    }

    // Refresh never registers or grants approval. Only a still-active Settings token may opt in.
    // HelperService has no event contract; query-only injected services refresh on appearance/activation.
    func refreshStatus(preferences: PreferencesStore? = nil) async {
        guard !isLoading, !isRemoving else { return }
        if let preferences { activePreferences = preferences }
        let current = UUID(); attempt = current
        guard let service else {
            installPresence = displayedPresence(presenceProbe())
            installBuilds = installBuildsProbe()
            state = .notDetermined
            return
        }
        if state != .connected { state = .loading }
        let status = await service.reconcile(receipt: approvals.checkpoint.receipt)
        guard attempt == current else { return }
        if let lifecycle = service as? HelperLifecycleAdapter,
           case .connected = status, lifecycle.state != .connected {
            applyStatus(.failed(.disconnected))
        } else {
            if case .connected = status, let token = activeToken, let preferences {
                do {
                    let eligible = try approvals.receive(status, operationID: token.operationID,
                                                         generation: token.generation, origin: .settings)
                    if eligible.contains(token) { preferences.componentReadings = true }
                    activeToken = nil
                } catch {
                    state = .failed(.persistence)
                    return
                }
            }
            applyStatus(status)
        }
    }

    /// Closing detaches only presentation; durable shared interest survives.
    func close() {
        failureReported = true
        approvalDeadline?.cancel()
        approvalDeadline = nil
        attempt = UUID()
        activeToken = nil
        approvals.close(.settings)
        if isLoading { state = .notDetermined }
    }

    private func applyStatus(_ status: HelperReconciliation) {
        if hasVerifiedConnection {
            switch status {
            case .absent, .pending, .failed(.denied), .failed(.disconnected):
                helperSwitchedOff = true
                failureReported = true
            default: break
            }
        }
        switch status {
        case .connected:
            state = .connected
            persistComponentsOptIn()
            storeComponentsPreferenceIfAnswering()
        case .pending:
            state = .requiresApproval
            awaitApprovalDeadline()
        case .absent: state = .notDetermined
        case .unknown: state = .failed(.unknownStatus)
        case .failed(let reason):
            activeToken = nil
            do { try approvals.withdraw(.settings, reason: reason) }
            catch { state = .failed(.persistence); return }
            state = reason == .denied ? .denied : reason == .cancelled ? .cancelled : .failed(reason)
        }
    }
    var actionTitle: String {
        guard service != nil || helperOn else { return "Unavailable" }
        switch state {
        case .failed, .denied, .cancelled: return "Retry"
        case .requiresApproval: return "Check Approval"
        default: return SettingsHelperRows.turnOn
        }
    }
    var message: String? {
        if isRemoving { return nil }
        if let installResult { return installResult }
        switch state {
        case .notDetermined: return nil
        case .loading: return "Checking helper…"
        case .requiresApproval: return nil // The status row owns pending copy; no duplicate footer.
        case .denied: return "Helper access is denied. Allow Watt? Helper in System Settings, then retry."
        case .connected: return nil
        case .cancelled: return "Setup cancelled. macOS approval has not been changed."
        case .failed(.adminRequired): return "Administrator installation is required. Use the Watt? installer, then retry."
        case .failed: return "Helper setup could not be verified. Try again."
        }
    }
    /// A protected installation's trust pins were removed. Its driver cannot register
    /// again; the next install must run the reviewed administrator installer.
    func releaseAdministratorHelper() {
        service = nil
        unavailableReason = .installationRequired
        repairReceipt = nil
        pendingRepair = { false }
        captureDiagnostic = nil
    }

    func resetAfterVerifiedRemoval() {
        wasRemoved = true
        reconnectedFromLastInstall = false
        hasVerifiedConnection = false
        helperSwitchedOff = false
        ipcResponding = false
        componentsOptInArmed = false
        componentsOptInBlocked = true
        componentsOptInProbe?.cancel()
        componentsOptInProbe = nil
        ComponentDiagnostics.preference(on: false, reason: "helper removed")
        helperUpdateOutstanding = false
        launchUpdate.stop()
        installResult = nil
        installPresence = presenceProbe()
        installBuilds = installBuildsProbe()
        close()
        state = .notDetermined
    }
    func cancel() {
        attempt = UUID() // Late replies may not enable preferences or update this presentation.
        activeToken = nil
        do { try approvals.withdraw(.settings); state = .cancelled }
        catch { state = .failed(.persistence) }
    }
    func turnOn(preferences: PreferencesStore) async {
        guard canTurnOn else { return }
        activePreferences = preferences
        failureReported = false
        approvalDeadline?.cancel()
        approvalDeadline = nil
        let current = UUID(); attempt = current; state = .loading
        guard let service else { state = .failed(.unknownStatus); return }
        do {
            let status = await service.reconcile(receipt: approvals.checkpoint.receipt)
            guard attempt == current else { return }
            let request = try approvals.join(.settings, reconciled: status)
            activeToken = request.token
            if request.registrationRequired {
                if case .failure(let reason) = await service.register(receipt: request.receipt) {
                    throw reason
                }
            }
            guard attempt == current else { return }
            // Registration acknowledgement alone never establishes an authenticated connection.
            let confirmed = await service.reconcile(receipt: request.receipt)
            guard attempt == current else { return }
            if case .failed(let reason) = confirmed { throw reason }
            let eligible = try approvals.receive(confirmed, operationID: request.token.operationID,
                                               generation: request.token.generation, origin: .settings)
            switch confirmed {
            case .connected:
                guard eligible.contains(request.token) else { throw ServiceFailure.unknownStatus }
                if let lifecycle = service as? HelperLifecycleAdapter, lifecycle.state != .connected {
                    throw ServiceFailure.disconnected
                }
                preferences.componentReadings = true
                activeToken = nil
                state = .connected
            case .pending:
                state = .requiresApproval
                awaitApprovalDeadline()
            case .failed(let reason): throw reason
            case .absent, .unknown: throw ServiceFailure.unknownStatus
            }
        } catch {
            guard attempt == current else { return }
            let reason = (error as? ServiceFailure) ?? .unknownStatus
            activeToken = nil
            do { try approvals.withdraw(.settings, reason: reason) }
            catch { state = .failed(.persistence); return }
            state = reason == .denied ? .denied : reason == .cancelled ? .cancelled : .failed(reason)
        }
    }
}
