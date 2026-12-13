import SwiftUI

/// First-run steps drawn with Platinum controls. Navigation and copy stay on the existing views.
struct PlatinumOnboardingFlow: View {
    var welcomeVariant: WelcomeView.Variant = .standard
    var closeAction: (() -> Void)? = nil
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var router: AppRouter
    @EnvironmentObject private var powerStore: PowerReadingStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.platinumTokens) private var tokens

    static func platinumStyle(tokens: PlatinumTokens) -> PlatinumSurfaceStyle {
        PlatinumSurface.onboarding.style(tokens: tokens)
    }

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        Group {
            // Saving moves the checkpoint on while the strike is still playing.
            if (preferences.onboarding.checkpoint == .allSet || router.finishSetupStrikePlaying)
                && (router.finishSetupStrikePlaying || !preferences.onboarding.completed) {
                allSet
            } else if OnboardingWindowRouting.route(for: preferences.onboarding) != nil {
                OnboardingRouteAway(close: { dismissOrClose() })
            } else {
                setup
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(tokens.color(tokens.windowBg))
    }

    @ViewBuilder private var setup: some View {
        switch preferences.onboarding.checkpoint {
        case .welcome:
            welcome
        case .picker:
            picker
        case .helperOffer:
            offer
        case .approval:
            if router.settingsHelperSetup.helperServiceAvailable {
                approval
            } else {
                offer
            }
        case .preview:
            if router.settingsHelperSetup.helperServiceAvailable {
                preview
            } else {
                offer
            }
        case .allSet:
            allSet
        default:
            unavailable
        }
    }

    private var welcome: some View {
        step(title: WelcomeView.title, message: welcomeVariant.message) {
            EmptyView()
        } buttons: {
            PlatinumPushButton(title: "Continue", prominent: true) {
                OnboardingFlowView.continueWelcome(preferences: preferences)
            }
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding.welcome.continue")
        }
    }

    private var offer: some View {
        let helperReady = router.settingsHelperSetup.helperServiceAvailable
        let installOffered = router.settingsHelperSetup.canInstallHelper
        let installing = router.settingsHelperSetup.isInstalling
        let title = helperReady || installOffered ? OfferComponentReadingsView.title : OfferComponentReadingsView.unavailableTitle
        let message = helperReady
            ? OfferComponentReadingsView.message
            : installOffered
            ? OfferComponentReadingsView.installMessage
            : OfferComponentReadingsView.unavailableMessage(for: router.settingsHelperSetup.unavailableReason)
        return step(title: title, message: message) {
            if installing {
                VStack(alignment: .leading, spacing: 6) {
                    PlatinumProgressBar(fraction: nil)
                    Text(HelperPurpose.installing)
                        .font(PlatinumFontRegistration.font(.system))
                }
                .accessibilityIdentifier("onboarding.helper.installing")
            } else if installOffered, let result = router.settingsHelperSetup.installResult {
                Text(result)
                    .font(PlatinumFontRegistration.font(.application))
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("onboarding.helper.installResult")
            }
        } buttons: {
            PlatinumPushButton(title: helperReady || installOffered ? "Not Now" : "Continue") {
                OfferComponentReadingsView.perform(.notNow, preferences: preferences, helperAvailable: helperReady)
            }
            .accessibilityIdentifier("onboarding.helper.notNow")
            if helperReady {
                PlatinumPushButton(title: "Turn On…", prominent: true) {
                    OfferComponentReadingsView.perform(.turnOn, preferences: preferences, helperAvailable: helperReady)
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("onboarding.helper.turnOn")
            } else if installOffered {
                PlatinumPushButton(title: "Install Helper…", prominent: true, enabled: !installing) {
                    Task { await installHelper() }
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("onboarding.helper.install")
            }
        }
    }

    private var approval: some View {
        step(title: WaitingForApprovalView.title, message: WaitingForApprovalView.message) {
            PlatinumProgressBar(fraction: nil)
                .accessibilityLabel(WaitingForApprovalView.title)
                .accessibilityIdentifier("onboarding.approval.progress")
        } buttons: {
            PlatinumPushButton(title: "Cancel") {
                WaitingForApprovalView.cancel(preferences: preferences, router: router)
            }
            .keyboardShortcut(.cancelAction)
            .accessibilityIdentifier("onboarding.approval.cancel")
            PlatinumPushButton(title: "Open System Settings", prominent: true) {
                WaitingForApprovalView.openSettings(preferences: preferences, router: router)
            }
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding.approval.openSettings")
        }
        .task {
            do { try await Task.sleep(nanoseconds: 120_000_000_000) } catch { return }
            guard !Task.isCancelled,
                  router.settingsHelperSetup.approvals.checkpoint.origins[.onboarding]?.interested == true else { return }
            router.approvalNotGiven(.timedOut, preferences: preferences)
        }
        .modifier(HelperNotApprovedPresentation(router: router, preferences: preferences, origin: .onboarding))
    }

    private var preview: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        return step(title: ComponentPreviewView.title, message: ComponentPreviewView.message) {
            VStack(alignment: .leading, spacing: 4) {
                ForEach(ComponentPreviewView.componentNames, id: \.self) { name in
                    HStack {
                        Text(name).font(PlatinumFontRegistration.font(.application))
                        Spacer()
                        Text(ComponentPreviewView.value(for: name, reading: powerStore.statusReading))
                            .font(PlatinumFontRegistration.font(.mono))
                    }
                    .foregroundStyle(tokens.color(tokens.textPrimary))
                    .accessibilityIdentifier("onboarding.preview." + name.lowercased())
                }
            }
            .accessibilityIdentifier("onboarding.preview.readings")
        } buttons: {
            PlatinumPushButton(title: "Continue", prominent: true) {
                ComponentPreviewView.advance(preferences: preferences)
            }
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding.preview.continue")
        }
    }

    private var picker: some View {
        let reading = powerStore.currentReading
        let helperAvailable = router.settingsHelperSetup.helperServiceAvailable
        let unavailable = ChooseMenuReadingView.unavailableModes(reading: reading, helperAvailable: helperAvailable)
        let options = ChooseMenuReadingView.options(reading: reading, helperAvailable: helperAvailable,
                                                    installOffered: router.settingsHelperSetup.canInstallHelper)
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        return step(title: ChooseMenuReadingView.title, message: ChooseMenuReadingView.Variant(reading: reading).message) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(options) { option in
                    let enabled = !unavailable.contains(option.mode)
                    VStack(alignment: .leading, spacing: 2) {
                        PlatinumRadio(title: option.mode.title, selected: preferences.displayMode == option.mode, enabled: enabled) {
                            guard enabled else { return }
                            preferences.displayMode = option.mode
                        }
                        if let description = option.description {
                            Text(description)
                                .font(PlatinumFontRegistration.font(.small))
                                .foregroundStyle(tokens.color(enabled ? tokens.textSecondary : tokens.textDisabled))
                                .padding(.leading, 18)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
            }
            .accessibilityIdentifier("onboarding.reading.picker")
        } buttons: {
            PlatinumPushButton(title: "Back") {
                ChooseMenuReadingView.back(preferences: preferences,
                                           returnToInstall: !helperAvailable && router.settingsHelperSetup.canInstallHelper)
            }
            .accessibilityIdentifier("onboarding.reading.back")
            PlatinumPushButton(title: "Continue", prominent: true) {
                ChooseMenuReadingView.advance(preferences: preferences,
                                              helperOn: router.settingsHelperSetup.helperOn,
                                              requiresApproval: router.settingsHelperSetup.state == .requiresApproval)
            }
            .keyboardShortcut(.defaultAction)
            .accessibilityIdentifier("onboarding.reading.continue")
        }
        .onAppear {
            ChooseMenuReadingView.prepareSelection(preferences: preferences, reading: reading, helperAvailable: helperAvailable)
        }
        .onChange(of: powerStore.currentReading) { reading in
            ChooseMenuReadingView.prepareSelection(preferences: preferences, reading: reading, helperAvailable: helperAvailable)
        }
    }

    private var allSet: some View {
        AllSetPlatinum(close: { dismissOrClose() })
    }

    private var unavailable: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        return VStack(alignment: .leading, spacing: 14) {
            Text("Setup")
                .font(PlatinumFontRegistration.font(.systemEmphasized))
                .foregroundStyle(tokens.color(tokens.textPrimary))
                .accessibilityAddTraits(.isHeader)
            Text("This step isn’t available.")
                .font(PlatinumFontRegistration.font(.system))
            HStack {
                Text("Current step")
                Spacer()
                Text(checkpointLabel)
                    .foregroundStyle(tokens.color(tokens.textSecondary))
            }
            .font(PlatinumFontRegistration.font(.application))
            Text("Close the window and Watt? keeps running.")
                .font(PlatinumFontRegistration.font(.application))
                .foregroundStyle(tokens.color(tokens.textSecondary))
            HStack {
                Spacer()
                PlatinumPushButton(title: "Close") { dismissOrClose() }
                    .keyboardShortcut(.cancelAction)
            }
        }
        .padding(16)
        .frame(width: WattSpacing.onboardingWidth, alignment: .leading)
    }

    private var checkpointLabel: String {
        switch preferences.onboarding.checkpoint {
        case .welcome: return "welcome"
        case .picker: return "menu-bar reading"
        case .helperOffer: return "component readings"
        case .approval: return "helper approval"
        case .preview: return "component preview"
        case .allSet: return "all set"
        case .coachMark: return "coach mark"
        case .livePanel: return "live panel"
        case .welcomeClosed: return "setup deferred"
        case .runningDefaults: return "running with defaults"
        }
    }

    private func step<Content: View, Buttons: View>(title: String, message: String,
                                                    @ViewBuilder content: () -> Content,
                                                    @ViewBuilder buttons: () -> Buttons) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            PlatinumStepHeader(title: title, message: message)
            content()
            HStack(spacing: 8) {
                Spacer()
                buttons()
            }
        }
        .padding(16)
        .frame(width: WattSpacing.onboardingWidth, alignment: .topLeading)
    }

    private func installHelper() async {
        let failure = await router.settingsHelperSetup.installFromInterface(preferences: preferences)
        guard failure == nil else { return }
        OfferComponentReadingsView.finishInstall(preferences: preferences,
                                                 helperOn: router.settingsHelperSetup.helperOn,
                                                 requiresApproval: router.settingsHelperSetup.state == .requiresApproval)
    }

    private func dismissOrClose() {
        if !preferences.onboarding.completed, preferences.onboarding.checkpoint == .welcome {
            guard OnboardingFlowView.closeWelcome(preferences: preferences, router: router) else { return }
        }
        if let closeAction { closeAction() } else { dismiss() }
    }
}

private struct AllSetPlatinum: View {
    var close: () -> Void
    @EnvironmentObject private var preferences: PreferencesStore
    @EnvironmentObject private var router: AppRouter
    @State private var strikeAnchor = FinishSetupStrikeAnchor()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            PlatinumStepHeader(title: AllSetView.title, message: AllSetView.message)
            PlatinumCheckbox(title: "Open at login", isOn: $preferences.openAtLogin)
                .accessibilityIdentifier("onboarding.allSet.openAtLogin")
            if preferences.persistenceFailure != nil {
                Text("Couldn’t save your preferences. Try again.")
                    .font(PlatinumFontRegistration.font(.application))
                    .foregroundStyle((tokens).color(tokens.textSecondary))
            }
            HStack {
                Spacer()
                PlatinumPushButton(title: "Done", prominent: true) {
                    AllSetView.finish(preferences: preferences, router: router, strike: FinishSetupStrikeController.shared,
                                      request: strikeAnchor.request(router: router), dismiss: close)
                }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("onboarding.allSet.done")
                .finishSetupStrikeAnchor(strikeAnchor)
            }
        }
        .padding(16)
        .frame(width: WattSpacing.onboardingWidth, alignment: .topLeading)
    }

    @Environment(\.platinumTokens) private var storedTokens
    private var tokens: PlatinumTokens { storedTokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false) }
}
