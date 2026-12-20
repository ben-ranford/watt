import SwiftUI

enum SettingsPlatinumTab: String, CaseIterable, Hashable {
    case menuBar, readings, helper, notifications, general

    var title: String {
        switch self {
        case .menuBar: return "Menu Bar"
        case .readings: return "Readings"
        case .helper: return "Helper"
        case .notifications: return "Notifications"
        case .general: return "General"
        }
    }
}

/// Tabbed Settings used only while Platinum is on. Default Settings keeps its grouped form.
struct SettingsPlatinumView: View {
    var helperExcerpt = false
    var componentsExcerpt = false
    var menuBarExcerpt = false
    var relaunchExcerpt = false
    var removalExcerpt = false
    var removedExcerpt = false
    var uninstallExcerpt = false
    var confirmUninstallExcerpt = false

    @EnvironmentObject private var preferences: PreferencesStore
    @Environment(\.carbonSession) private var carbonSession
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var powerStore: PowerReadingStore
    @Environment(\.platinumTokens) private var tokens
    @State private var tab: SettingsPlatinumTab = .menuBar
    @State private var removal: AppRouter.SettingsRemoval?
    @State private var removalMessage: String?
    @State private var removing = false
    @State private var uninstallPresentation: UUID?

    static func platinumStyle(tokens: PlatinumTokens) -> PlatinumSurfaceStyle {
        PlatinumSurface.settings.style(tokens: tokens)
    }

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        VStack(spacing: 0) {
            if showsTabs {
                PlatinumTabBar(tabs: SettingsPlatinumTab.allCases, selection: $tab, title: { $0.title })
                    .padding(.top, 8)
            }
            PlatinumPane {
                ScrollView {
                    page
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(12)
        }
        .frame(width: width, height: showsTabs ? WattSpacing.settingsContentHeight : nil)
        .background(tokens.color(tokens.windowBg))
        .onAppear {
            removing = false
            uninstallPresentation = router.beginUninstallPresentation()
            tab = initialTab
            #if DEBUG
            if J122FixtureLaunch.requested || J113FixtureLaunch.requested,
               router.requestUninstall(presentation: uninstallPresentation, removing: removing) {
                removal = .uninstall
            }
            if J91FixtureLaunch.requested { removal = .helper }
            #endif
        }
        .overlay {
            if let removal {
                PlatinumConfirmDialog(
                    title: removal == .helper ? SettingsRootView.removeHelperTitle : "Uninstall Watt?",
                    message: removal == .helper ? SettingsRootView.removeHelperMessage : SettingsRootView.uninstallMessage,
                    confirm: removal == .helper ? "Remove" : "Uninstall",
                    destructive: true,
                    onCancel: {
                        if let intent = router.uninstallIntent { router.cancelUninstall(intent) }
                        self.removal = nil
                    },
                    onConfirm: { confirmRemoval(removal) }
                )
            }
        }
    }

    private var showsTabs: Bool {
        !helperExcerpt && !menuBarExcerpt && !relaunchExcerpt && !removalExcerpt && !removedExcerpt && !uninstallExcerpt && !confirmUninstallExcerpt
    }

    private var initialTab: SettingsPlatinumTab {
        if helperExcerpt || removalExcerpt || removedExcerpt { return .helper }
        if uninstallExcerpt || confirmUninstallExcerpt || relaunchExcerpt { return .general }
        return .menuBar
    }

    private var width: CGFloat {
        if uninstallExcerpt || (removalExcerpt && router.settingsHelperSetup.reconnectedFromLastInstall) { return 540 }
        if helperExcerpt || menuBarExcerpt || relaunchExcerpt || removalExcerpt || removedExcerpt { return WattSpacing.settingsExcerptWidth }
        return WattSpacing.settingsWidth
    }

    @ViewBuilder private var page: some View {
        switch showsTabs ? tab : initialTab {
        case .menuBar: menuBar
        case .readings: readings
        case .helper: helper
        case .notifications: notifications
        case .general: general
        }
    }

    private var menuBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            popupRow("Show", selection: $preferences.displayMode, options: Array(WattDisplayMode.allCases), label: { $0.title })
                .accessibilityIdentifier("settings.show")
            if !helperExcerpt {
                if !menuBarExcerpt {
                    check("Show symbol", isOn: $preferences.showSymbol)
                        .accessibilityIdentifier("settings.showSymbol")
                }
                popupRow("Precision", selection: $preferences.precision, options: Array(WattPrecision.allCases), label: { $0.rawValue })
                    .accessibilityIdentifier("settings.precision")
                if MenuBarBatteryAvailability.isPresent(powerStore.currentReading) {
                    popupRow("Show battery percentage", selection: $preferences.batteryPercentageStyle, options: Array(MenuBarBatteryPercentageStyle.allCases), label: { $0.title })
                        .accessibilityIdentifier("settings.batteryPercentage")
                    popupRow("Menu bar icon", selection: $preferences.menuBarIcon, options: Array(MenuBarIconChoice.allCases), label: { $0.title })
                        .accessibilityIdentifier("settings.menuBarIcon")
                }
            }
            if !menuBarExcerpt && (!helperExcerpt || componentsExcerpt) {
                PlatinumSettingRow(title: "Components", detail: componentsExcerpt ? SettingsRootView.componentsSubtitle : SettingsRootView.fullSettingsComponentSubtitle) {
                    ComponentSelectionMenu(preferences: preferences, powerStore: powerStore, helper: router.settingsHelperSetup)
                }
            }
            Text("Menu bar full? Choose Icon and Watt? stays put.")
                .font(PlatinumFontRegistration.font(.small))
                .foregroundStyle((tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)).color((tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)).textSecondary))
        }
    }

    private var readings: some View {
        VStack(alignment: .leading, spacing: 8) {
            popupRow("Update", selection: $preferences.updateInterval, options: updateChoices, label: { $0 })
                .accessibilityIdentifier("settings.update")
                .accessibilityValue(preferences.updateInterval)
            check("Smooth readings", detail: preferences.smoothReadings
                  ? "On: averages the last 5 seconds, so the number doesn’t jump."
                  : "Off: shows each reading without averaging.", isOn: $preferences.smoothReadings)
                .accessibilityIdentifier("settings.smoothReadings")
            check("App energy impact", detail: router.settingsHelperSetup.appEnergyImpactSubtitle, isOn: $preferences.appEnergyImpactEnabled,
                  enabled: router.settingsHelperSetup.canEnableAppEnergyImpact)
                .accessibilityIdentifier("settings.appEnergyImpact")
            if let session = carbonSession {
                PlatinumSeparator()
                CarbonSettingsView(session: session)
                PlatinumSeparator()
                Text("History").wattThemedFont(.headline, role: .applicationEmphasized)
                CarbonHistorySwitcher(session: session, powerStore: powerStore)
            }
            if powerStore.currentReading.batteryState != .noBattery,
               powerStore.currentBatteryHealth != nil || !(powerStore.batteryHealthHistory?.samples.isEmpty ?? true) {
                Text("Battery Health").font(.headline)
                BatteryHealthView(current: powerStore.currentBatteryHealth,
                                  samples: powerStore.batteryHealthHistory?.samples ?? [],
                                  failed: powerStore.batteryHealthHistory?.failed ?? false)
            }
        }
    }

    private var helper: some View {
        PlatinumHelperBlock(removing: removing, remove: { removal = .helper }, message: removalMessage)
    }

    private var notifications: some View {
        VStack(alignment: .leading, spacing: 8) {
            check("Charger can’t keep up", detail: SettingsRootView.chargerNotificationDetail(minutes: preferences.insufficientChargerMinutes), isOn: notificationEnabled(\.chargerNotification))
                .accessibilityIdentifier("settings.chargerNotification")
            popupRow("Duration", selection: notificationChoice(get: { preferences.insufficientChargerMinutes }, set: { preferences.insufficientChargerMinutes = $0 }), options: thresholdChoices(PreferencesStore.insufficientChargerMinuteChoices, current: preferences.insufficientChargerMinutes), label: { PreferencesStore.chargerDurationLabel(minutes: $0) })
                .accessibilityIdentifier("settings.chargerDuration")
            check("Fully charged", detail: SettingsRootView.fullyChargedNotificationDetail(percentage: preferences.fullyChargedPercentage), isOn: notificationEnabled(\.fullyChargedNotification))
                .accessibilityIdentifier("settings.fullyChargedNotification")
            popupRow("Fully charged at", selection: notificationChoice(get: { preferences.fullyChargedPercentage }, set: { preferences.fullyChargedPercentage = $0 }), options: thresholdChoices(PreferencesStore.fullyChargedPercentageChoices, current: preferences.fullyChargedPercentage), label: { "\($0)%" })
                .accessibilityIdentifier("settings.fullyChargedPercentage")
            check("Low battery", detail: SettingsRootView.lowBatteryNotificationDetail(percentage: preferences.lowBatteryPercentage), isOn: notificationEnabled(\.lowBatteryNotification))
                .accessibilityIdentifier("settings.lowBatteryNotification")
            popupRow("Low battery at", selection: notificationChoice(get: { preferences.lowBatteryPercentage }, set: { preferences.lowBatteryPercentage = $0 }), options: thresholdChoices(PreferencesStore.lowBatteryPercentageChoices, current: preferences.lowBatteryPercentage), label: { "\($0)%" })
                .accessibilityIdentifier("settings.lowBatteryPercentage")
            if router.notificationAuthorization == .denied {
                Text(SettingsRootView.notificationsUnavailable)
                    .font(PlatinumFontRegistration.font(.small))
                    .foregroundStyle((tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)).color((tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)).textSecondary))
                    .accessibilityIdentifier("settings.notificationsUnavailable")
            }
        }
        .task {
            guard let bridge = router.notificationBridge else { return }
            router.notificationAuthorization = await bridge.authorization()
        }
    }

    private var general: some View {
        VStack(alignment: .leading, spacing: 8) {
            popupRow("Theme", selection: $preferences.theme, options: Array(WattTheme.allCases), label: { $0.title }, detail: "Platinum is a classic Mac look.")
                .accessibilityIdentifier("settings.theme")
            if preferences.theme == .platinum {
                popupRow("Accent", selection: $preferences.platinumAccent, options: Array(PlatinumAccent.allCases), label: { $0.title }, detail: "Blue or Graphite. Light and dark follow the system.")
                    .accessibilityIdentifier("settings.accent")
            }
            PlatinumSeparator()
            check("Open at login", isOn: $preferences.openAtLogin)
                .accessibilityIdentifier("settings.openAtLogin")
            SettingsLoginItemFeedback(platinum: true)
            if !confirmUninstallExcerpt {
                check("Check for updates automatically", isOn: $preferences.checkForUpdatesAutomatically)
                    .accessibilityIdentifier("settings.automaticUpdates")
                PlatinumSettingRow(title: "Check for Updates", detail: router.updateUnavailableReason) {
                    PlatinumPushButton(title: "Check for Updates Now", enabled: router.canCheckForUpdates) {
                        router.checkForUpdatesNow()
                    }
                    .accessibilityIdentifier("settings.checkForUpdatesNow")
                }
            }
            PlatinumSettingRow(title: "Uninstall Watt?", detail: confirmUninstallExcerpt ? SettingsRootView.uninstallMessage : "Removes the helper and your settings, then moves Watt? to the Trash.") {
                PlatinumPushButton(title: "Uninstall…", destructive: true, enabled: router.canRequestUninstall(presentation: uninstallPresentation, removing: removing)) {
                    if router.requestUninstall(presentation: uninstallPresentation, removing: removing) {
                        removalMessage = nil
                        removal = .uninstall
                    }
                }
                .accessibilityIdentifier("settings.uninstall")
            }
            if !confirmUninstallExcerpt {
                PlatinumSettingRow(title: "Version") {
                    Text(version).font(PlatinumFontRegistration.font(.application)).foregroundStyle((tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)).color((tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)).textSecondary))
                }
                .accessibilityIdentifier("settings.version")
            }
            if let removalMessage {
                Text(removalMessage).font(PlatinumFontRegistration.font(.small)).accessibilityIdentifier("settings.removalResult")
            }
            if preferences.persistenceFailure != nil {
                Text("Your settings could not be saved.").font(PlatinumFontRegistration.font(.small))
            }
        }
    }

    private func popupRow<Selection: Hashable>(_ title: String, selection: Binding<Selection>, options: [Selection], label: @escaping (Selection) -> String, detail: String? = nil) -> some View {
        PlatinumSettingRow(title: title, detail: detail) {
            PlatinumPopup(selection: selection, options: options, label: label)
        }
    }

    private func check(_ title: String, detail: String? = nil, isOn: Binding<Bool>, enabled: Bool = true) -> some View {
        PlatinumSettingRow(title: title, detail: detail, enabled: enabled) {
            PlatinumCheckbox(title: "", isOn: isOn, enabled: enabled)
                .accessibilityLabel(title)
        }
    }

    private func notificationEnabled(_ keyPath: ReferenceWritableKeyPath<PreferencesStore, Bool>) -> Binding<Bool> {
        Binding {
            preferences[keyPath: keyPath]
        } set: { enabled in
            Task { await SettingsRootView.updateNotification(keyPath, enabled: enabled, preferences: preferences, router: router, store: powerStore) }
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
        let short = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let build = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "1"
        return "\(short) (\(build))"
    }

    private func confirmRemoval(_ target: AppRouter.SettingsRemoval) {
        let presentation = uninstallPresentation
        removing = true
        removal = nil
        Task {
            let outcome: RemovalOutcome
            if target == .helper {
                outcome = await router.removeVerifiedHelper(preferences: preferences)
            } else {
                guard let intent = router.uninstallIntent, let confirmed = await router.confirmUninstall(intent) else {
                    removing = false
                    return
                }
                outcome = confirmed
            }
            guard router.isCurrentUninstallPresentation(presentation) else { return }
            removalMessage = SettingsPlatinumCopy.removalMessage(target: target, outcome: outcome)
            if target == .helper, case .verifiedAbsent = outcome {
                preferences.componentReadings = false
                router.settingsHelperSetup.resetAfterVerifiedRemoval()
            }
            removing = false
        }
    }
}

private enum SettingsPlatinumCopy {
    static func removalMessage(target: AppRouter.SettingsRemoval, outcome: RemovalOutcome) -> String? {
        switch outcome {
        case .verifiedAbsent: return target == .helper ? "Helper removed." : "Watt? removed."
        case .cancelled: return nil
        case .adminRequired: return target == .helper
            ? "Administrator access is required. Use the Watt? installer to remove the helper."
            : "Administrator access is required. Use the Watt? installer to remove this installation."
        case .handoffAccepted: return "Watt? will close while removal finishes."
        case .failed(.adminRequired) where target == .helper: return SettingsRootView.helperRemovalNeedsAdministrator
        default: return "Removal could not be verified. No successful removal has been reported."
        }
    }
}

struct PlatinumHelperBlock: View {
    var removing: Bool
    var remove: () -> Void
    var message: String?
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var router: AppRouter
    @Environment(\.platinumTokens) private var tokens

    private var setup: SettingsHelperSetup { router.settingsHelperSetup }

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        VStack(alignment: .leading, spacing: 8) {
            PlatinumSettingRow(title: SettingsHelperRows.statusTitle,
                               detail: setup.isRemoving ? nil : setup.statusSubtitle) {
                Text(setup.statusTitle)
                    .font(PlatinumFontRegistration.font(.application))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
                    .accessibilityIdentifier("settings.helper.status")
            }
            if setup.state == .requiresApproval && !setup.isRemoving {
                PlatinumPushButton(title: SettingsHelperRows.openSettings, prominent: true, enabled: !removing) {
                    router.openApprovalSettings()
                }
                .accessibilityIdentifier("settings.helper.openSettings")
            }
            if setup.canRepairHelper && !setup.isRemoving {
                PlatinumPushButton(title: "Repair Helper…", enabled: !removing && !setup.isLoading) {
                    Task { await setup.repairHelper() }
                }
                .accessibilityIdentifier("settings.helper.repair")
            }
            if setup.canInstallHelper && !setup.isRemoving {
                PlatinumPushButton(title: setup.helperInstallButtonTitle, enabled: !removing && !setup.isInstalling) {
                    Task { await setup.installFromInterface(preferences: preferences) }
                }
                .accessibilityIdentifier("settings.helper.install")
            } else if setup.canRemoveHelper || setup.isRemoving {
                PlatinumPushButton(title: "Remove…", enabled: !removing && !setup.isLoading && !setup.isRemoving,
                                   action: remove)
                    .accessibilityIdentifier("settings.helper.remove")
            } else if setup.helperServiceAvailable {
                PlatinumPushButton(title: setup.actionTitle, prominent: !setup.wasRemoved, enabled: !removing && setup.canTurnOn) {
                    Task { await setup.turnOn(preferences: preferences) }
                }
                .accessibilityIdentifier("settings.helper.turnOn")
            } else {
                Text(setup.actionTitle)
                    .font(PlatinumFontRegistration.font(.application))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
                    .accessibilityIdentifier("settings.helper.turnOn")
            }
            if setup.helperOn, let capture = setup.captureDiagnostic {
                PlatinumPushButton(title: "Export Helper Diagnostic…") { Task { await capture() } }
                    .accessibilityIdentifier("settings.helper.diagnostic")
            }
            if setup.isLoading || setup.isInstalling {
                PlatinumProgressBar(fraction: nil).accessibilityLabel("Checking helper")
            }
            if let result = setup.message {
                Text(result).font(PlatinumFontRegistration.font(.small)).accessibilityIdentifier("settings.helper.result")
            }
            if setup.state == .denied {
                PlatinumPushButton(title: "Open System Settings") { router.openApprovalSettings() }
            }
            if setup.isLoading {
                PlatinumPushButton(title: "Cancel") { setup.cancel() }
            }
            if let message {
                Text(message).font(PlatinumFontRegistration.font(.small)).accessibilityIdentifier("settings.removalResult")
            }
            if setup.helperOn && setup.reconnectedFromLastInstall {
                Text(SettingsHelperRows.reconnectNote)
                    .font(PlatinumFontRegistration.font(.small))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
                    .accessibilityIdentifier("settings.helper.reconnected")
            } else if setup.canInstallHelper && !setup.isRemoving {
                Text(HelperPurpose.explanation)
                    .font(PlatinumFontRegistration.font(.small))
                    .foregroundStyle(tokens.color(tokens.textSecondary))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("settings.helper.purpose")
            }
        }
    }
}

struct PlatinumConfirmDialog: View {
    var title: String
    var message: String
    var confirm: String
    var destructive = false
    var onCancel: () -> Void
    var onConfirm: () -> Void
    @Environment(\.platinumTokens) private var tokens

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        ZStack {
            tokens.color(tokens.bevelDarkShadow).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .top, spacing: 12) {
                    CautionMarkFill(color: tokens.color(tokens.alertCaution))
                        .frame(width: 32, height: 32)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(title).font(PlatinumFontRegistration.font(.systemEmphasized)).foregroundStyle(tokens.color(tokens.textPrimary))
                        Text(message).font(PlatinumFontRegistration.font(.application)).foregroundStyle(tokens.color(tokens.textSecondary)).fixedSize(horizontal: false, vertical: true)
                    }
                }
                HStack {
                    Spacer()
                    PlatinumPushButton(title: "Cancel", action: onCancel)
                    PlatinumPushButton(title: confirm, prominent: true, destructive: destructive, action: onConfirm)
                }
            }
            .padding(20)
            .frame(width: 380)
            .background(tokens.color(tokens.windowBg))
            .overlay(Rectangle().strokeBorder(tokens.color(tokens.controlBorder), lineWidth: 1))
            .overlay(Rectangle().strokeBorder(tokens.color(tokens.controlBorder), lineWidth: 2).padding(3))
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

private struct CautionMarkFill: View {
    var color: Color
    var body: some View {
        CautionTriangle().fill(color)
    }
}

private struct CautionTriangle: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.midX, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        path.closeSubpath()
        return path
    }
}
