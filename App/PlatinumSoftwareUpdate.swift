import SwiftUI

/// Platinum software-update window. The standard theme keeps `SoftwareUpdateContent`.
struct PlatinumSoftwareUpdateScreen: View {
    @ObservedObject var router: AppRouter
    @ObservedObject var store: UpdateStore
    var dismiss: () -> Void
    @Environment(\.platinumTokens) private var tokens

    static func platinumStyle(tokens: PlatinumTokens) -> PlatinumSurfaceStyle {
        PlatinumSurface.softwareUpdate.style(tokens: tokens)
    }

    var body: some View {
        let chrome = SoftwareUpdateChrome.presented(
            upToDate: router.upToDatePresented,
            couldntCheck: router.couldntCheckPresented,
            unattended: router.isUnattendedInstall,
            pendingRecovery: router.pendingProtectedReceipt != nil,
            ready: router.readyReceipt != nil,
            downloadVersion: router.downloadVersion,
            state: store.state)
        Group {
            switch chrome {
            case .alert:
                Color.clear.frame(width: SoftwareUpdateWindowMetrics.compactWidth, height: SoftwareUpdateWindowMetrics.minimumHeight)
            case .adminRequired:
                message("The update is ready. Administrator installation is required to update Watt? and its helper together. Use the Watt? installer, then launch the installed app.",
                        button: "Discard Download") { Task { if await router.cancelUpdateDownload() { dismiss() } } }
            case .closing:
                Text("Watt? will close while the update finishes.")
                    .font(PlatinumFontRegistration.font(.system))
                    .padding(16)
                    .frame(width: SoftwareUpdateWindowMetrics.compactWidth, alignment: .leading)
            case .downloading(let version):
                downloading(version)
            case .recovery:
                message("An update needs recovery. Resume to verify the installer result and relaunch Watt?.",
                        button: "Resume Install and Relaunch", prominent: true) { Task { await router.resumeProtectedUpdate() } }
            case .ready(let version):
                if let receipt = router.readyReceipt {
                    ready(version, receipt: receipt)
                }
            case .offer(let version):
                offer(version)
            case .checking:
                checking
            case .finished:
                Color.clear.frame(width: SoftwareUpdateWindowMetrics.compactWidth, height: SoftwareUpdateWindowMetrics.minimumHeight)
                    .onAppear { dismiss() }
            }
        }
        .background(panelBackground)
    }

    private var panelBackground: Color {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        return tokens.color(tokens.windowBg)
    }

    private var checking: some View {
        VStack(alignment: .leading, spacing: 12) {
            PlatinumStepHeader(title: "Checking for updates…", message: "Watt? is looking for a newer version.")
                .accessibilityIdentifier("softwareUpdate.checking")
            PlatinumProgressBar(fraction: nil).accessibilityLabel("Checking for updates…")
            HStack {
                Spacer()
                PlatinumPushButton(title: "Cancel") {
                    let ended = router.cancelUpdateCheck()
                    if ended || router.updates.state != .checking { dismiss() }
                }
                .accessibilityIdentifier("softwareUpdate.cancel")
            }
        }
        .padding(16)
        .frame(width: SoftwareUpdateWindowMetrics.compactWidth, alignment: .leading)
    }

    private func offer(_ version: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            PlatinumStepHeader(
                title: UpdateAvailableContent.headline(version: version),
                message: UpdateAvailableContent.summary(installedVersion: router.currentAppVersion))
            Text(UpdateAvailableContent.changesHeading)
                .font(PlatinumFontRegistration.font(.applicationEmphasized))
            ReleaseNotesBlock(notes: router.promptNotes(version: version))
            if store.persistenceFailure != nil {
                Text("Couldn’t save your choice. Try again.").font(PlatinumFontRegistration.font(.small))
            }
            HStack {
                PlatinumPushButton(title: "Skip This Version") { chooseOffer(.skip, version: version) }
                Spacer()
                PlatinumPushButton(title: "Remind Me Later") { chooseOffer(.remindLater, version: version) }
                PlatinumPushButton(title: "Install Update", prominent: true) { chooseOffer(.install, version: version) }
                    .accessibilityIdentifier("softwareUpdate.install")
            }
        }
        .padding(16)
        .frame(width: SoftwareUpdateWindowMetrics.offerWidth, alignment: .leading)
    }

    private func downloading(_ version: String) -> some View {
        let fraction = downloadFraction
        let preparing = router.downloadProgress == nil && fraction == 0
        let stopped: Bool = {
            if case .failed = store.state { return true }
            return false
        }()
        let title = if stopped {
            "Download stopped"
        } else if preparing {
            "Preparing download…"
        } else {
            "Downloading Watt? \(version)…"
        }
        return VStack(alignment: .leading, spacing: 12) {
            PlatinumStepHeader(
                title: title,
                message: router.downloadProgress?.label ?? (stopped ? "Cancel to clean up before retrying." : "Preparing download…"))
            PlatinumProgressBar(fraction: preparing && !stopped ? nil : fraction)
                .accessibilityLabel("Download progress")
            HStack {
                Spacer()
                PlatinumPushButton(title: "Cancel") { Task { if await router.cancelUpdateDownload() { dismiss() } } }
            }
            if store.persistenceFailure != nil {
                Text("Couldn’t save download state. Try Cancel again.").font(PlatinumFontRegistration.font(.small))
            }
        }
        .padding(16)
        .frame(width: SoftwareUpdateWindowMetrics.compactWidth, alignment: .leading)
    }

    private func ready(_ version: String, receipt: OperationReceipt) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            PlatinumStepHeader(title: UpdateReadyContent.title, message: "Watt? \(version) is ready.")
            Text(UpdateReadyContent.footnote).font(PlatinumFontRegistration.font(.small))
            PlatinumProgressBar(fraction: UpdateReadyContent.progress).accessibilityLabel("Download complete")
            HStack {
                Spacer()
                PlatinumPushButton(title: "Later") { chooseReady(.later, version: version, receipt: receipt) }
                PlatinumPushButton(title: "Install and Relaunch", prominent: true) { chooseReady(.installAndRelaunch, version: version, receipt: receipt) }
            }
            if let message = router.readyInstallFailure?.message {
                Text(message).font(PlatinumFontRegistration.font(.small))
            }
        }
        .padding(16)
        .frame(width: SoftwareUpdateWindowMetrics.compactWidth, alignment: .leading)
        .onAppear { _ = router.beginReadyPresentation() }
    }

    private func message(_ text: String, button: String, prominent: Bool = false, action: @escaping () -> Void) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(text).font(PlatinumFontRegistration.font(.system)).fixedSize(horizontal: false, vertical: true)
            HStack { Spacer(); PlatinumPushButton(title: button, prominent: prominent, action: action) }
        }
        .padding(16)
        .frame(width: SoftwareUpdateWindowMetrics.compactWidth, alignment: .leading)
    }

    private var downloadFraction: Double {
        if case .downloading(let value) = store.state { return value }
        if case .staged = store.state { return 1 }
        return router.downloadProgress?.fraction ?? 0
    }

    private func chooseOffer(_ action: UpdateOfferAction, version: String) {
        if action == .install {
            _ = router.installOfferedUpdate(version: version, generation: store.generation, automaticUpdates: store.installFutureUpdatesAutomatically)
        } else if router.chooseUpdateOffer(action, version: version, generation: store.generation, automaticUpdates: store.installFutureUpdatesAutomatically) {
            dismiss()
        }
    }

    private func chooseReady(_ action: AppRouter.ReadyIntent.Action, version: String, receipt: OperationReceipt) {
        guard let presentation = router.beginReadyPresentation() else { return }
        if router.chooseReadyUpdate(action, version: version, generation: store.generation, receipt: receipt, presentation: presentation) {
            dismiss()
        }
    }
}

struct PlatinumHelperUpdateView: View {
    @ObservedObject var prompt: HelperUpdatePrompt
    @Environment(\.platinumTokens) private var tokens

    var body: some View {
        let tokens = tokens ?? PlatinumTokens.resolve(mode: .blueLight, increaseContrast: false)
        VStack(alignment: .leading, spacing: 12) {
            PlatinumStepHeader(title: "Helper update", message: prompt.message)
            if prompt.busy {
                PlatinumProgressBar(fraction: nil).accessibilityLabel("Verifying helper update")
            }
            HStack {
                Spacer()
                if case .success(.awaitingApproval) = prompt.outcome {
                    PlatinumPushButton(title: "Check Approval", prominent: true, enabled: !prompt.busy) {
                        Task { await prompt.update() }
                    }
                } else if case .failure = prompt.outcome {
                    PlatinumPushButton(title: "Retry", prominent: true, enabled: !prompt.busy) { prompt.presented = true }
                }
                PlatinumPushButton(title: "Later") { prompt.later() }
            }
        }
        .padding(16)
        .frame(minWidth: 360, idealWidth: 420, alignment: .leading)
        .background(tokens.color(tokens.windowBg))
        .onAppear { prompt.presented = true }
    }
}
