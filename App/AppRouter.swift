import AppKit
import SwiftUI
import Combine
import ServiceManagement

enum UpdateOfferAction: Equatable { case skip, remindLater, install }
struct UpdateOfferIntent: Equatable {
    let action: UpdateOfferAction
    let version: String
    let automaticUpdates: Bool
}
struct OfferedUpdateNotes: Equatable {
    let version: String
    let notes: String?
}

/// Presentation requests only. Feature progress belongs to PreferencesStore.
@MainActor
final class AppRouter: ObservableObject {
    struct UninstallIntent: Equatable {
        let presentation: UUID
        let generation = UUID()
        let destination = "J12.2"
    }
    @Published private(set) var uninstallIntent: UninstallIntent?
    private var uninstallPresentation: UUID?
    @Published private(set) var uninstallInFlight = false
    @Published private(set) var uninstallCompleted = false
    /// The app composition supplies native termination; unit tests observe without exiting.
    var onUninstalled: () -> Void = OptionalCallback.ignore
    var onMaintenanceHandoff: () -> Void = OptionalCallback.ignore
    /// Writes the open panel or Settings window before this process quits for an update.
    var captureUpdateInterface: () -> Void = OptionalCallback.ignore
    /// Arms the detached relaunch. False means this process must stay; the install did not come back.
    var armUpdateRelaunch: () -> Bool = { true }
    /// Set only when this process was opened by an update relaunch.
    var pendingUpdateInterface: UpdateInterfaceSnapshot?

    @Published private(set) var loginItem: LoginReconciliation?
    private var loginItemObservation: AnyCancellable?
    private var loginItemTask: Task<Void, Never>?
    private var readLoginItem: (() -> LoginReconciliation)?

    func configureLoginItem(service: SystemLoginItemService, preferences: PreferencesStore) {
        readLoginItem = { service.reconcile(desiredEnabled: preferences.openAtLogin) }
        loginItemObservation = preferences.$openAtLogin.sink { [weak self] _ in
            guard let self else { return }
            self.loginItemTask?.cancel()
            // @Published emits before didSet saves. Read the preference after that write.
            self.loginItemTask = Task { @MainActor [weak self] in
                guard let self, !Task.isCancelled, !self.uninstallInFlight else { return }
                _ = await service.apply(preferences)
                guard !Task.isCancelled else { return }
                self.refreshLoginItemStatus()
            }
        }
    }

    func refreshLoginItemStatus() {
        guard let current = readLoginItem?(), loginItem != current else { return }
        loginItem = current
    }

    /// P05 owns effects and evidence. No presentation-supplied paths or broad cleanup.
    func configureUninstall(coordinator: any UninstallCoordinator) {
        var uninstallReceipt: OperationReceipt?
        let previousRemoval = removeFromSettings
        removeFromSettings = { target in
            guard target == .uninstall else { return await previousRemoval(target) }
            let receipt = uninstallReceipt ?? OperationReceipt(createdAt: Date())
            uninstallReceipt = receipt
            return await coordinator.removeOwnedResources(receipt: receipt)
        }
    }

    /// Resolve the trust generation at explicit confirmation. A retry retains
    /// its receipt only if the authorized installation and route have not changed.
    func configureUninstall(factory: @escaping () throws -> ProductionRemovalComposition) {
        var last: (identity: ProductionRemovalComposition.ReceiptIdentity, receipt: OperationReceipt)?
        let previousRemoval = removeFromSettings
        removeFromSettings = { target in
            guard target == .uninstall else { return await previousRemoval(target) }
            let coordinator: ProductionRemovalComposition
            do { coordinator = try factory() }
            catch { return .failed((error as? ServiceFailure) ?? .untrustedIdentity) }
            let identity = coordinator.receiptIdentity
            let receipt = last.flatMap { $0.identity == identity ? $0.receipt : nil } ?? OperationReceipt(createdAt: Date())
            last = (identity, receipt)
            return await coordinator.removeOwnedResources(receipt: receipt)
        }
    }

    func configureUninstall(adapter: ScopedRemovalAdapter) {
        guard Set(adapter.manifest.resources.map(\.kind)) == Set(RemovalManifest.Kind.allCases) else {
            let previous = removeFromSettings
            removeFromSettings = { target in target == .uninstall ? .failed(.invalidData) : await previous(target) }
            return
        }
        configureUninstall(coordinator: adapter)
    }

    func beginUninstallPresentation() -> UUID {
        let token = UUID()
        uninstallPresentation = token
        uninstallIntent = nil
        return token
    }

    func canRequestUninstall(presentation: UUID?, removing: Bool) -> Bool {
        presentation != nil && presentation == uninstallPresentation
            && uninstallIntent == nil && !removing && !uninstallInFlight && !uninstallCompleted
    }

    /// J12.1 is consent to open confirmation, never consent to remove anything.
    /// No receipt, preference write, helper call or cleanup belongs at this boundary.
    @discardableResult
    func requestUninstall(presentation: UUID?, removing: Bool) -> Bool {
        guard let presentation, canRequestUninstall(presentation: presentation, removing: removing) else { return false }
        uninstallIntent = UninstallIntent(presentation: presentation)
        return true
    }

    /// Consume exact explicit consent once, before crossing any asynchronous boundary.
    /// Dismissal, reopening and retries cannot reuse an old generation.
    func confirmUninstall(_ intent: UninstallIntent) async -> RemovalOutcome? {
        guard uninstallIntent == intent, uninstallPresentation == intent.presentation,
              !uninstallInFlight, !uninstallCompleted else { return nil }
        uninstallIntent = nil
        uninstallInFlight = true
        defer { uninstallInFlight = false }
        let result = await removeFromSettings(.uninstall)
        if case .verifiedAbsent = result {
            uninstallCompleted = true
            uninstallIntent = nil
            uninstallPresentation = nil
            statusPanelPresented = false
            onUninstalled()
        }
        if case .handoffAccepted = result {
            uninstallIntent = nil
            uninstallPresentation = nil
            statusPanelPresented = false
            onMaintenanceHandoff()
        }
        return result
    }

    func cancelUninstall(_ intent: UninstallIntent) {
        guard uninstallIntent == intent else { return }
        uninstallIntent = nil
    }

    func isCurrentUninstallPresentation(_ presentation: UUID?) -> Bool {
        presentation != nil && presentation == uninstallPresentation
    }

    func dismissUninstallIntent(presentation: UUID?) {
        guard let presentation, presentation == uninstallPresentation else { return }
        uninstallIntent = nil
    }

    func closeUninstallPresentation(_ presentation: UUID?) {
        guard let presentation, presentation == uninstallPresentation else { return }
        uninstallIntent = nil
        uninstallPresentation = nil
    }

    private(set) var leftoverHelper: LeftoverHelperPrompt?

    func configureLeftoverHelper(adapter: ScopedRemovalAdapter, storage: any PreferenceStorage,
                                 installationID: UUID, preferences: PreferencesStore, onCompleted: @escaping (LeftoverHelperPrompt.Action) -> Void = OptionalCallback.ignore) {
        leftoverHelper?.close()
        let prompt = LeftoverHelperPrompt(storage: storage, installationID: installationID)
        prompt.configure(adapter: adapter, installationID: installationID)
        settingsHelperSetup.service = adapter.helper
        prompt.onCompleted = { [weak self] action in
            if action == .reconnect, let self {
                try self.completeLeftoverReconnect(preferences: preferences)
            }
            onCompleted(action)
        }
        leftoverHelper = prompt
    }

    func completeLeftoverReconnect(preferences: PreferencesStore) throws {
        if settingsHelperSetup.reconnectedFromLastInstall && preferences.onboarding.checkpoint == .allSet { return }
        let previous = preferences.onboarding
        var next = previous
        next.checkpoint = .allSet
        next.completed = false
        next.helperOptIn = true
        guard preferences.transitionOnboarding(from: previous, to: next) else { throw ServiceFailure.persistence }
        settingsHelperSetup.acceptVerifiedReconnect()
        present(.onboarding)
    }

    func presentLeftoverHelperAfterReinstall() async {
        guard let leftoverHelper else { return } // No untrusted/default live driver.
        await LeftoverHelperAlert.present(leftoverHelper)
    }

    let helperUpdate = HelperUpdatePrompt()
    let settingsHelperSetup = SettingsHelperSetup()
    var lowPowerMode: LowPowerModeModel?
    @Published var helperNotApprovedPresented = false {
        didSet { if oldValue, !helperNotApprovedPresented { noteBackgroundInstallSurfaceChanged() } }
    }
    private(set) var failureOrigin: ApprovalOrigin = .settings

    private var helperObservation: AnyCancellable?

    let updates: UpdateStore
    private let updateService: (any UpdateService)?
    let updateConfigurationFailure: ServiceFailure?
    private var updateCheck: Task<Void, Never>?
    /// Matches `updateCheck`. A timed-out check can start another before the old task ends.
    private var updateCheckToken: UUID?
    /// A check still in `.checking` after this interval is failed. The manifest
    /// deadline is shorter, but a dropped completion never reaches it. Tests
    /// shorten this. Zero disables it.
    var updateCheckTimeout: TimeInterval = 75
    /// Production sleeps on the main actor. Tests advance a fake clock instead.
    var updateCheckScheduler: any UpdateScheduling = TaskUpdateScheduler()
    private var updateCheckDeadlineID: UUID?
    /// The Software Update window is on screen for this check, including a blank
    /// frame that has not drawn Checking yet. The timeout then shows couldn’t-check.
    private var updateCheckShowsResult = false
    private var automaticUpdateCoordinator: AutomaticUpdateCoordinator?
    private var unattendedInstallReceipt: OperationReceipt?
    /// A download started by an automatic check while install-on-update is already on.
    /// A manual check does not set this, so it still installs from the window.
    private var backgroundInstallReceipt: OperationReceipt?
    /// Staged, and waiting until setup and other unrestored windows are gone.
    private var deferredBackgroundInstall: OperationReceipt?
    private var helperUpdateObservation: AnyCancellable?
    /// True while a window the relaunch snapshot does not restore is open.
    /// The panel and Settings are restored, so they are not an obstruction.
    var backgroundInstallObstruction: () -> Bool = { false }
    /// True only while a fresh automatic check in this process opted into install.
    /// A saved preference is not consent for a staged or restored transaction.
    var isUnattendedInstall: Bool { unattendedInstallReceipt != nil }
    /// Existing helper-update alert. Production sets this from the helper lifecycle.
    /// Default stays quiet: missing evidence is not a changed helper.
    var helperChangedAfterUpdate: () -> Bool = { false }
    private var presentationReady = false
    private var helperFollowUpReceipt: OperationReceipt?
    var canScheduleAutomaticChecks: Bool {
        updateService != nil && updateConfigurationFailure == nil
    }
    /// Why the updater is off. Launch sets this from the feed and where this copy runs.
    var updateUnavailableCause: UpdateUnavailableCause = .notConfigured
    /// Shown under the disabled Check for Updates button. A configured updater in a supported folder stays quiet.
    var updateUnavailableReason: String? {
        guard updateService == nil || updateConfigurationFailure != nil else { return nil }
        return updateUnavailableCause.message
    }
    @Published private(set) var updateOfferIntent: UpdateOfferIntent?
    /// Notes from the signed manifest for the offer currently on screen.
    @Published private(set) var offeredUpdateNotes: OfferedUpdateNotes?

    func promptNotes(version: String) -> String? {
        guard offeredUpdateNotes?.version == version else { return nil }
        return offeredUpdateNotes?.notes
    }

    private func applyCheckedOffer(_ outcome: ServiceOutcome<String?>, generation: UUID) -> UpdateState? {
        let next: UpdateState
        switch outcome {
        case .success(let version): next = version.map { .available(version: $0) } ?? .idle
        case .failure(let reason): next = .failed(reason, nil)
        }
        if case .success(let version?) = outcome, let updateService {
            offeredUpdateNotes = OfferedUpdateNotes(version: version, notes: updateService.releaseNotes(for: version))
        } else {
            offeredUpdateNotes = nil
        }
        guard updates.accept(next, generation: generation) else {
            offeredUpdateNotes = nil
            return nil
        }
        return next
    }
    @Published private(set) var upToDateGeneration: UUID?
    var upToDatePresented: Bool {
        upToDateGeneration == updates.generation && updates.state == .idle
    }
    var upToDateMessage: String { UpToDateAlert.message(version: currentAppVersion) }

    func dismissUpToDate() { upToDateGeneration = nil }

    struct CheckFailurePresentation: Equatable {
        let id: UUID
        let generation: UUID
        let reason: ServiceFailure
    }
    @Published private(set) var checkFailurePresentation: CheckFailurePresentation?
    var couldntCheckPresented: Bool {
        guard let token = checkFailurePresentation else { return false }
        return token.generation == updates.generation && updates.state == .failed(token.reason, nil)
            && updates.downloadReceipt == nil
    }

    @discardableResult
    func dismissCouldntCheck(_ token: CheckFailurePresentation) -> Bool {
        guard couldntCheckPresented, checkFailurePresentation == token else { return false }
        checkFailurePresentation = nil
        return true
    }

    @discardableResult
    func retryCouldntCheck(_ token: CheckFailurePresentation) -> Bool {
        guard couldntCheckPresented, checkFailurePresentation == token else { return false }
        return checkForUpdatesFromMenu(presentationID: beginMenuSetupPresentation())
    }

    func closeUpdatePresentation() {
        checkFailurePresentation = nil
        dismissUpToDate()
        _ = cancelUpdateCheck()
    }

    var currentAppVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    /// Version-scoped handoff only. Later stories own scheduling, skip persistence and download.
    /// A checkbox preference is not installation consent and no receipt is created here.
    @discardableResult
    func chooseUpdateOffer(_ action: UpdateOfferAction, version: String, generation: UUID,
                           automaticUpdates: Bool) -> Bool {
        guard updateService != nil, updateOfferIntent == nil,
              updates.generation == generation, updates.state == .available(version: version) else { return false }
        if action != .install {
            guard updates.accept(.idle, generation: generation) else { return false }
            updates.renewGeneration()
        }
        updateOfferIntent = UpdateOfferIntent(action: action, version: version, automaticUpdates: automaticUpdates)
        return true
    }

    /// Save the native offer choice before creating a download receipt or calling the service.
    @discardableResult
    func installOfferedUpdate(version: String, generation: UUID, automaticUpdates: Bool) -> Bool {
        guard updateService != nil, updateOfferIntent == nil, downloadTask == nil, !cancellationPending,
              updates.generation == generation, updates.state == .available(version: version),
              updates.saveAutomaticInstallChoice(automaticUpdates) else { return false }
        return startUpdateDownload(version: version, generation: generation)
    }

    struct ReadyIntent: Equatable {
        enum Action: Equatable { case later, installAndRelaunch }
        let action: Action
        let version: String
        let generation: UUID
        let receipt: OperationReceipt
    }
    struct ReadyInstallFailure: Equatable {
        let id: UUID
        let message: String
        init(message: String) {
            id = UUID()
            self.message = message
        }
    }
    @Published private(set) var readyIntent: ReadyIntent?
    @Published private(set) var readyInstallFailure: ReadyInstallFailure?

    static func readyInstallFailureMessage(_ reason: ServiceFailure) -> String {
        if reason == .timedOut { return "The update didn’t start in time. Try again." }
        return "Couldn’t finish installing. Try again."
    }
    private var installReady: ((OperationReceipt) async -> ServiceOutcome<UpdateState>)?
    @Published private(set) var pendingProtectedReceipt: OperationReceipt?
    @Published private(set) var resumingProtectedUpdate = false

    func recoverUpdateStartup(adapter: UpdateAdapter) async {
        reconcilePersistedUpdate(adapter: adapter)
        let pending = await adapter.recoverProtectedStartup()
        switch adapter.state {
        case .completed(let receipt):
            downloadVersion = nil
            pendingProtectedReceipt = nil
            pendingReadyOffer = false
            if updates.restoreVerifiedTransaction(.completed(receipt)) || updates.state == .completed(receipt) {
                noteHelperFollowUp(receipt)
            }
        case .staged(let receipt):
            if let item = pending.first(where: { $0.receipt == receipt }) {
                pendingProtectedReceipt = item.receipt
                downloadVersion = item.version
                _ = updates.restoreVerifiedTransaction(.staged(receipt))
                pendingReadyOffer = true
                showReadyUpdateIfPresentationAllows()
            }
        default:
            // The previous process quit after persisting completion. This process
            // is the one that should offer the helper follow-up.
            if case .completed(let receipt) = updates.state {
                noteHelperFollowUp(receipt)
            }
        }
    }

    /// Launch and every manual check call this before trusting a saved receipt.
    /// A stale staged update is dropped so Check for Updates can run. A newer
    /// staged update is offered as Install.
    func reconcilePersistedUpdate(adapter: UpdateAdapter, now: Date = Date()) {
        let offers = adapter.reconcilePersistedReadyUpdates(now: now)
        if let offer = offers.max(by: { $0.build < $1.build }) {
            adoptReadyOffer(offer)
            return
        }
        guard !adapter.hasUnresolvedUpdate() else { return }
        releaseBlockingReceipt()
    }

    private var pendingReadyOffer = false

    /// The Settings and menu controls offer Install instead of a disabled check.
    var offersReadyInstall: Bool { readyReceipt != nil || pendingProtectedReceipt != nil }

    private func adoptReadyOffer(_ offer: UpdateAdapter.PersistedReadyUpdate) {
        if case .failed(_, .some(let blocking)) = updates.state, blocking != offer.receipt {
            _ = updates.acknowledgeDiscard(blocking, generation: updates.generation)
        }
        let adopted = updates.restoreVerifiedTransaction(.staged(offer.receipt))
        guard adopted || updates.state == .staged(offer.receipt) else { return }
        downloadVersion = offer.version
        pendingReadyOffer = true
        showReadyUpdateIfPresentationAllows()
    }

    private func showReadyUpdateIfPresentationAllows() {
        guard pendingReadyOffer, presentationReady else { return }
        pendingReadyOffer = false
        present(.softwareUpdate)
    }

    /// A persisted receipt that reconciliation proved is not installable.
    private func releaseBlockingReceipt() {
        switch updates.state {
        case .failed(_, .some(let receipt)):
            _ = updates.acknowledgeDiscard(receipt, generation: updates.generation)
        case .staged(let receipt), .installing(let receipt), .awaitingRelaunch(let receipt),
             .handoffAccepted(let receipt), .adminRequired(let receipt):
            let generation = updates.generation
            guard updates.accept(.failed(.cancelled, receipt), generation: generation) else { return }
            _ = updates.acknowledgeDiscard(receipt, generation: updates.generation)
        default:
            break
        }
        pendingReadyOffer = false
        downloadVersion = nil
    }

    func resumeProtectedUpdate() async {
        guard !resumingProtectedUpdate, let receipt = pendingProtectedReceipt, let installReady else { return }
        resumingProtectedUpdate = true
        defer { resumingProtectedUpdate = false }
        let token = updates.renewGeneration()
        let outcome = await installReady(receipt)
        guard updates.generation == token else { return }
        let next: UpdateState
        switch outcome {
        case .success(let value): next = value
        case .failure(let reason): next = .failed(reason, receipt)
        }
        guard updates.accept(next, generation: token) else { return }
        if case .handoffAccepted = next { onMaintenanceHandoff() }
    }

    func configureUpdateInstallation(_ perform: @escaping (OperationReceipt) async -> ServiceOutcome<UpdateState>) {
        installReady = perform
    }

    func configureUpdateInstallation(adapter: UpdateAdapter) {
        configureUpdateInstallation { receipt in
            let recovered = await adapter.recover(receipt: receipt)
            switch recovered {
            case .success(.completed), .success(.handoffAccepted):
                return recovered
            case .success(.awaitingRelaunch):
                return await adapter.relaunch(receipt: receipt)
            default:
                break
            }
            do { try adapter.confirmInstall(receipt: receipt) }
            catch { return .failure(error as? ServiceFailure ?? .invalidData) }
            let installed = await adapter.install(receipt: receipt)
            if case .success(.awaitingRelaunch) = installed { return await adapter.relaunch(receipt: receipt) }
            return installed
        }
    }
    private var readyPresentation: UUID?

    var readyReceipt: OperationReceipt? {
        guard downloadVersion != nil, case .staged(let receipt) = updates.state,
              updates.downloadReceipt == receipt else { return nil }
        return receipt
    }

    func beginReadyPresentation() -> UUID? {
        guard readyReceipt != nil, readyIntent?.action != .installAndRelaunch else { return nil }
        readyIntent = nil
        let token = UUID()
        readyPresentation = token
        return token
    }

    func closeReadyPresentation(_ token: UUID?) {
        guard let token, readyPresentation == token else { return }
        readyPresentation = nil
    }

    /// Handoff only: never translates a preference or restored receipt into install consent.
    /// Persist the staged recovery marker before accepting either intent. Failure is retryable.
    @discardableResult
    func chooseReadyUpdate(_ action: ReadyIntent.Action, version: String, generation: UUID,
                           receipt: OperationReceipt, presentation: UUID) -> Bool {
        guard updateService != nil, readyIntent == nil, !cancellationPending,
              readyPresentation == presentation, updates.generation == generation,
              downloadVersion == version, readyReceipt == receipt,
              updates.checkpointStaged(receipt, generation: generation) else { return false }
        readyInstallFailure = nil
        readyIntent = ReadyIntent(action: action, version: version, generation: generation, receipt: receipt)
        readyPresentation = nil
        updates.renewGeneration()
        if action == .installAndRelaunch, let installReady {
            let token = updates.generation
            let presentationToken = presentation
            Task { [weak self] in
                let outcome = await installReady(receipt)
                guard let self else { return }
                guard self.updates.generation == token else {
                    // A superseded attempt must not leave Install and Relaunch disabled.
                    if case .installAndRelaunch = self.readyIntent?.action {
                        self.readyIntent = nil
                        self.readyPresentation = presentationToken
                        self.readyInstallFailure = ReadyInstallFailure(message: Self.readyInstallFailureMessage(.cancelled))
                        self.present(.softwareUpdate)
                    }
                    return
                }
                switch outcome {
                case .success(let value):
                    switch value {
                    case .completed, .handoffAccepted:
                        self.finishLaunchedUpdate(value, receipt: receipt, generation: token)
                    case .adminRequired:
                        _ = self.updates.accept(.adminRequired(receipt), generation: token)
                        self.readyIntent = nil
                        self.present(.softwareUpdate)
                    default:
                        self.failReadyInstall(.invalidData, receipt: receipt, generation: token, presentation: presentationToken)
                    }
                case .failure(let reason):
                    self.failReadyInstall(reason, receipt: receipt, generation: token, presentation: presentationToken)
                }
            }
        }
        return true
    }

    /// The replacement bundle is in place. Arm a relaunch that survives this
    /// process, remember what was open, then quit. If the relaunch cannot be
    /// armed, stay running.
    func finishLaunchedUpdate(_ next: UpdateState, receipt: OperationReceipt, generation: UUID) {
        switch next {
        case .completed(let completed) where completed == receipt:
            _ = updates.accept(.installing(receipt), generation: generation)
            _ = updates.accept(.awaitingRelaunch(receipt), generation: generation)
            _ = updates.accept(.completed(receipt), generation: generation)
            guard armUpdateRelaunch() else {
                readyIntent = nil
                readyInstallFailure = ReadyInstallFailure(message: Self.readyInstallFailureMessage(.interruptedUpdate))
                present(.softwareUpdate)
                return
            }
            captureUpdateInterface()
        case .handoffAccepted(let accepted) where accepted == receipt:
            _ = updates.accept(.handoffAccepted(receipt), generation: generation)
            captureUpdateInterface()
        default:
            return
        }
        readyInstallFailure = nil
        onMaintenanceHandoff()
    }

    /// Opens the panel or Settings that were up when the update began.
    func applyPendingUpdateInterface() {
        guard !whatsNewCarbonOffer, let snapshot = pendingUpdateInterface else { return }
        pendingUpdateInterface = nil
        // Settings closes the dropdown. Open it first, then the panel, so a
        // panel that was up is still up when both were open.
        if snapshot.settingsOpen { showSettings() }
        if snapshot.panelOpen { showStatusPanel() }
    }

    private func failReadyInstall(_ reason: ServiceFailure, receipt: OperationReceipt, generation: UUID, presentation: UUID) {
        if reason == .adminRequired {
            _ = updates.accept(.adminRequired(receipt), generation: generation)
            readyIntent = nil
            readyInstallFailure = nil
            present(.softwareUpdate)
            return
        }
        // Stay on Ready to install with the buttons enabled. Moving to .failed
        // hides those buttons and leaves a download-stopped screen.
        readyIntent = nil
        readyPresentation = presentation
        readyInstallFailure = ReadyInstallFailure(message: Self.readyInstallFailureMessage(reason))
        present(.softwareUpdate)
    }

    @Published private(set) var downloadVersion: String?
    @Published private(set) var downloadProgress: UpdateDownloadProgress?
    private var downloadTask: Task<Void, Never>?
    private var cancellationPending = false
    private var discardedDownload: OperationReceipt?

    @discardableResult
    func startUpdateDownload(version: String, generation: UUID) -> Bool {
        guard let updateService, downloadTask == nil, !cancellationPending,
              updates.beginDownload(version: version, receipt: OperationReceipt(createdAt: Date()), generation: generation),
              let receipt = updates.downloadReceipt else { return false }
        downloadVersion = version
        readyIntent = nil; readyPresentation = nil
        downloadProgress = nil
        downloadTask = Task { [weak self] in
            let outcome = await updateService.download(version: version, receipt: receipt) { [weak self] progress in
                guard let self, self.updates.generation == generation,
                      self.updates.downloadReceipt == receipt, progress.isValid,
                      case .downloading = self.updates.state else { return }
                if let prior = self.downloadProgress,
                   (progress.total != prior.total || progress.received < prior.received) { return }
                if self.updates.accept(.downloading(progress: progress.fraction), generation: generation) {
                    self.downloadProgress = progress
                }
            }
            guard let self else { return }
            self.downloadTask = nil
            guard self.updates.generation == generation else {
                self.releaseUnattendedTracking(receipt)
                return
            }
            switch outcome {
            case .success(.staged(let returned)) where returned == receipt:
                if self.updates.accept(.staged(receipt), generation: generation) {
                    if self.backgroundInstallReceipt == receipt {
                        self.installBackgroundUpdateWhenSafe(receipt)
                    } else {
                        self.continueUnattendedInstall(receipt: receipt)
                    }
                }
            case .failure(let reason):
                self.releaseUnattendedTracking(receipt)
                self.updates.accept(.failed(reason, receipt), generation: generation)
            default:
                self.releaseUnattendedTracking(receipt)
                self.updates.accept(.failed(.invalidData, receipt), generation: generation)
            }
        }
        return true
    }

    /// Invalidate first even when persistence fails. Keep receipt until exact discard acknowledgement.
    func cancelUpdateDownload() async -> Bool {
        guard !cancellationPending, let receipt = updates.downloadReceipt else { return false }
        switch updates.state {
        case .downloading, .staged, .failed, .adminRequired: break
        default: return false
        }
        releaseUnattendedTracking(receipt)
        cancellationPending = true
        defer { cancellationPending = false }
        let generation = updates.renewGeneration()
        downloadTask?.cancel()
        if discardedDownload == receipt {
            return finishDownloadDiscard(receipt, generation: generation)
        }
        guard updates.accept(.failed(.cancelled, receipt), generation: generation), let updateService else { return false }
        guard case .success(.failed(.cancelled, let returned)) = await updateService.cancel(receipt: receipt),
              returned == receipt, updates.generation == generation else { return false }
        // Drain non-cooperative work before cleanup/retry can reuse the adapter.
        await downloadTask?.value
        guard updates.generation == generation,
              case .success(let discarded) = await updateService.discard(receipt: receipt), discarded == receipt else { return false }
        discardedDownload = receipt
        return finishDownloadDiscard(receipt, generation: generation)
    }

    private func finishDownloadDiscard(_ receipt: OperationReceipt, generation: UUID) -> Bool {
        let saved = updates.acknowledgeDiscard(receipt, generation: generation)
        if saved {
            downloadVersion = nil; downloadProgress = nil; updateOfferIntent = nil
            discardedDownload = nil
        }
        return saved
    }

    struct WhatsNewPresentation: Equatable {
        let version: String
        let notes: String?
    }
    @Published private(set) var whatsNewPresentation: WhatsNewPresentation?
    private let whatsNew: WhatsNewStore
    private weak var carbonOfferPreferences: PreferencesStore?
    @Published private(set) var whatsNewCarbonOffer = false
    private var carbonOfferPresented = false
    private var carbonRestoreGeneration = UUID()

    func configureCarbonOffers(preferences: PreferencesStore) {
        carbonOfferPreferences = preferences
    }

    /// Only deliberate menu-bar and application reopen calls may use this path after login.
    @discardableResult
    func presentPendingCarbonOffer() -> Bool {
        if whatsNewCarbonOffer { return true }
        guard let preferences = carbonOfferPreferences, preferences.onboarding.completed,
              !preferences.carbon.offerHandled, !carbonOfferPresented else { return false }
        cancelDeferredCarbonRestore()
        carbonOfferPresented = true
        whatsNewCarbonOffer = true
        whatsNewPresentation = WhatsNewPresentation(version: currentAppVersion, notes: installedReleaseNotes())
        whatsNewStrikeArmed = true
        present(.whatsNew)
        return true
    }

    @discardableResult
    func finishCarbonOffer() -> Bool {
        guard let preferences = carbonOfferPreferences else { return true }
        guard preferences.carbon.offerHandled || preferences.markCarbonOfferHandled() else { return false }
        return true
    }

    /// Native close notifications can arrive before SwiftUI removes its retained host.
    /// Consume the offer once and restore the captured surfaces on the next main-actor turn.
    @discardableResult
    func carbonOfferWindowDidClose(restoreDeferredInterface: Bool = true) -> Task<Void, Never>? {
        guard whatsNewCarbonOffer else { return nil }
        whatsNewCarbonOffer = false
        whatsNewStrikeArmed = false
        // Retry on a later deliberate action if the presentation could not be saved.
        carbonOfferPresented = carbonOfferPreferences?.carbon.offerHandled == true
        guard let snapshot = pendingUpdateInterface else { return nil }
        pendingUpdateInterface = nil
        guard restoreDeferredInterface else { return nil }
        let generation = UUID()
        carbonRestoreGeneration = generation
        return Task { @MainActor [weak self] in
            guard let self, self.carbonRestoreGeneration == generation, !self.whatsNewCarbonOffer else { return }
            if snapshot.settingsOpen { self.showSettings() }
            if snapshot.panelOpen { self.showStatusPanel() }
        }
    }

    func cancelDeferredCarbonRestore() { carbonRestoreGeneration = UUID() }
    /// The Finish Setup bolt. What's New plays that same strike once, on Done.
    var finishSetupStrike: any FinishSetupStrikePlaying
    /// True for the automatic post-update What's New window, until Done starts the bolt.
    private(set) var whatsNewStrikeArmed = false
    /// True until that bolt closes the window, so a second Done does not dismiss early.
    private(set) var whatsNewStrikePlaying = false

    init(updateService: (any UpdateService)? = nil, updates: UpdateStore? = nil,
         updateConfigurationFailure: ServiceFailure? = nil,
         whatsNewStorage: (any PreferenceStorage)? = nil) {
        self.updateService = updateService
        self.updateConfigurationFailure = updateConfigurationFailure
        self.updates = updates ?? UpdateStore()
        self.whatsNew = WhatsNewStore(storage: whatsNewStorage ?? InMemoryStorage())
        self.finishSetupStrike = FinishSetupStrikeController.shared
        helperObservation = settingsHelperSetup.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
        settingsHelperSetup.onNotApproved = { [weak self] _ in
            self?.failureOrigin = .settings
            self?.helperNotApprovedPresented = true
        }
    }

    /// Async adapter replies must retain the original presentation token, not infer authority from a route.
    func receiveOnboardingApprovalFailure(_ reason: ServiceFailure, token: ApprovalToken,
                                          preferences: PreferencesStore) {
        guard token.origin == .onboarding, settingsHelperSetup.approvals.canNavigate(token) else { return }
        approvalNotGiven(reason, preferences: preferences)
    }

    func approvalNotGiven(_ reason: ServiceFailure, preferences: PreferencesStore,
                          origin: ApprovalOrigin = .onboarding) {
        guard [.denied, .cancelled, .timedOut].contains(reason) else { return }
        guard origin != .onboarding || preferences.onboarding.checkpoint == .approval else { return }
        do { try settingsHelperSetup.approvals.withdraw(origin, reason: reason) }
        catch { return } // Do not present a successful withdrawal after persistence failure.
        preferences.componentReadings = false
        failureOrigin = origin
        helperNotApprovedPresented = true
    }

    func openSettingsAfterApprovalFailure(preferences: PreferencesStore) {
        preferences.componentReadings = false
        helperNotApprovedPresented = false
        openApprovalSettings() // Opening the OS pane is never proof of approval.
    }

    func skipUnapprovedHelper(preferences: PreferencesStore) {
        do { try settingsHelperSetup.approvals.withdraw(failureOrigin) }
        catch { return }
        preferences.componentReadings = false
        helperNotApprovedPresented = false
        if failureOrigin == .onboarding {
            preferences.onboarding.helperOptIn = false
            preferences.onboarding.checkpoint = .allSet
        }
        // Settings stays available for a fresh, explicitly requested retry.
    }
    var present: (AppDestination) -> Void = OptionalCallback.ignore
    /// The real Watt? status-item button, when the menu-bar item is installed.
    /// The Finish Setup strike reads it to decide whether the menu-bar arc can show.
    var statusItemButton: () -> NSView? = { nil }
    /// True from Done until the strike closes the setup window. The window keeps
    /// showing "That's it" meanwhile, even though setup is already saved.
    @Published var finishSetupStrikePlaying = false {
        didSet { if oldValue, !finishSetupStrikePlaying { noteBackgroundInstallSurfaceChanged() } }
    }
    enum SettingsRemoval: String, Identifiable {
        case helper, uninstall
        var id: String { rawValue }
    }
    // Installed composition may inject verified service adapters. Never simulate success.
    var removeFromSettings: (SettingsRemoval) async -> RemovalOutcome = { _ in .failed(.unknownStatus) }
    /// Replace the currently enrolled helper independently of the uninstall transaction.
    var removeInstalledHelper: (() async -> RemovalOutcome)?
    var retireInstalledHelper: (() -> Void)?

    func retireHelperConnection() {
        let retire = retireInstalledHelper
        retireInstalledHelper = nil
        retire?()
    }
    // Adapter-owned effects; pending UI never synthesizes approval or cancellation success.
    var openApprovalSettings: () -> Void = { SMAppService.openSystemSettingsLoginItems() }
    var cancelOnboardingApproval: () -> Void = OptionalCallback.ignore
    // Observed runtime authorization, never persisted as user preference or inferred from delivery.
    @Published var notificationAuthorization: NotificationAuthorization?
    /// Production installs SystemNotificationBridge. Tests and fixtures leave both nil.
    var notificationBridge: (any NotificationBridge)?
    var powerNotificationEffects: PowerNotificationEffects?
    private var didAttemptAutomaticNotificationAuthorization = false

    /// `automatic` prompts at most once per launch, and only while the system choice is still not determined.
    /// Turning a notification on always asks, which is how a denied choice can be re-read after System Settings changes.
    func authorizeNotifications(automatic: Bool) async {
        guard let notificationBridge else { return }
        if automatic {
            guard !didAttemptAutomaticNotificationAuthorization else { return }
            guard await notificationBridge.authorization() == .notDetermined else { return }
            didAttemptAutomaticNotificationAuthorization = true
        }
        switch await notificationBridge.requestAuthorization() {
        case .success(let authorization):
            notificationAuthorization = authorization
        case .failure:
            notificationAuthorization = await notificationBridge.authorization()
        }
    }
    var statusPanelPresented = false {
        didSet { if !statusPanelPresented { panelSetupPresentationID = nil } }
    }
    private var panelSetupPresentationID: UUID?
    private var menuSetupPresentationID: UUID?
    private var launched = false

    /// Reverify before removal and apply only verified absence to shared preferences/presentation.
    func removeVerifiedHelper(preferences: PreferencesStore) async -> RemovalOutcome {
        await settingsHelperSetup.refreshStatus()
        guard settingsHelperSetup.canRemoveHelper else { return .failed(.unknownStatus) }
        guard settingsHelperSetup.beginRemoval() else { return .failed(.unknownStatus) }
        let result: RemovalOutcome
        if let removeInstalledHelper { result = await removeInstalledHelper() }
        else { result = await removeFromSettings(.helper) }
        settingsHelperSetup.endRemoval()
        if case .verifiedAbsent = result {
            retireHelperConnection()
            preferences.componentReadings = false
            preferences.appEnergyImpactEnabled = false
            preferences.displayMode = .delta
            settingsHelperSetup.resetAfterVerifiedRemoval()
        } else {
            // A failed removal is not proof that the helper is still connected.
            await settingsHelperSetup.refreshStatus()
        }
        return result
    }

    func launch(setupComplete: Bool) {
        guard !launched else { return }
        launched = true
        if !setupComplete { beginOnboarding() }
    }

    func reopen(setupComplete: Bool) {
        if setupComplete { showSettings() }
        else { beginOnboarding() }
    }

    func launch(preferences: PreferencesStore, openedAtLogin: Bool = false) {
        notePresentationReady(showPendingUI: !openedAtLogin)
        guard !launched else { return }
        launched = true
        guard !openedAtLogin else { return }
        let state = preferences.onboarding
        if state.completed, !CoachMarkView.canPresent(state), presentPendingCarbonOffer() { return }
        if CoachMarkView.canPresent(state) { showCoachMark() }
        else if state.completed && WattIntentSession.shouldPresentLaunchUI { showSettings() }
        else if OnboardingWindowRouting.route(for: state) == nil { beginOnboarding() }
        considerWhatsNew(version: currentAppVersion, notes: installedReleaseNotes(),
                         onboardingComplete: state.completed)
    }

    /// Shows the signed notes once, on the first launch after an update.
    /// A fresh install and a later launch of the same version stay quiet.
    /// The record is written when the window appears, not when it closes.
    func considerWhatsNew(version: String, notes: String?, onboardingComplete: Bool) {
        let evaluation = whatsNew.evaluate(current: version)
        switch evaluation.action {
        case .suppress:
            if let record = evaluation.persist { try? whatsNew.write(record) }
        case .show:
            guard onboardingComplete else { return }
            guard UpdateReleaseNotes.promptText(notes) != nil else {
                try? whatsNew.write(WhatsNewCenter.appearedRecord(current: version))
                return
            }
            whatsNewPresentation = WhatsNewPresentation(version: version, notes: notes)
            // Done on this window is the finish, same as setup. Settings restore does not arm it.
            whatsNewStrikeArmed = true
            present(.whatsNew)
        }
    }

    /// Starts the bolt for the automatic What's New window. A second call, a manual
    /// reopen, and any launch that did not present that window return false.
    func takeWhatsNewStrike() -> Bool {
        guard whatsNewStrikeArmed, !whatsNewStrikePlaying else { return false }
        whatsNewStrikeArmed = false
        whatsNewStrikePlaying = true
        return true
    }

    func whatsNewStrikeDidEnd() {
        whatsNewStrikePlaying = false
    }

    /// The window is on screen. A later launch of this version does not show it again.
    func whatsNewDidAppear() {
        guard let version = whatsNewPresentation?.version else { return }
        try? whatsNew.write(WhatsNewCenter.appearedRecord(current: version))
        if whatsNewCarbonOffer {
            // A displayed configuration invitation is handled even if closed with the window control.
            _ = carbonOfferPreferences?.markCarbonOfferHandled()
        }
    }

    /// About and any later manual control. This does not depend on the automatic once-flag.
    func showInstalledReleaseNotes() {
        cancelDeferredCarbonRestore()
        let version = currentAppVersion
        whatsNewPresentation = WhatsNewPresentation(version: version, notes: installedReleaseNotes())
        present(.whatsNew)
    }

    private func installedReleaseNotes() -> String? {
        guard let build = currentBuildNumber else { return nil }
        return updateService?.releaseNotesForInstalledBuild(build)
    }

    var currentBuildNumber: UInt64? {
        guard let raw = Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String else { return nil }
        return UInt64(raw)
    }

    func reopen(preferences: PreferencesStore) {
        if presentPendingCarbonOffer() { return }
        if !preferences.onboarding.completed,
           [.welcomeClosed, .runningDefaults].contains(preferences.onboarding.checkpoint) {
            resumeDeferredSetup(preferences: preferences)
        } else {
            reopen(setupComplete: preferences.onboarding.completed)
        }
    }

    @discardableResult
    func resumeDeferredSetup(preferences: PreferencesStore, expected: OnboardingState? = nil) -> Bool {
        let previous = expected ?? preferences.onboarding
        guard SetupPromptPresentation.canPresent(previous) else { return false }
        return resumeIncompleteSetup(preferences: preferences, expected: previous)
    }

    /// Shared persisted transition for the deferred prompt and the explicit menu action.
    private func resumeIncompleteSetup(preferences: PreferencesStore, expected previous: OnboardingState) -> Bool {
        guard !previous.completed, preferences.onboarding == previous else { return false }
        var next = previous
        next.checkpoint = .helperOffer
        next.deferredSetupID = nil
        guard preferences.transitionOnboarding(from: previous, to: next) else { return false }
        statusPanelPresented = false
        beginOnboarding()
        return true
    }

    func beginMenuSetupPresentation() -> UUID {
        let id = UUID()
        menuSetupPresentationID = id
        return id
    }

    func endMenuSetupPresentation(_ id: UUID) {
        guard id == menuSetupPresentationID else { return }
        menuSetupPresentationID = nil
    }

    /// One attempt per menu, including failed writes. Reopening provides a fresh action.
    @discardableResult
    func finishSetupFromMenu(preferences: PreferencesStore, expected: OnboardingState,
                             presentationID: UUID) -> Bool {
        guard presentationID == menuSetupPresentationID else { return false }
        menuSetupPresentationID = nil
        return resumeIncompleteSetup(preferences: preferences, expected: expected)
    }

    /// A closed or replaced panel cannot resume setup using a retained button callback.
    func beginPanelSetupPresentation() -> UUID {
        let id = UUID()
        panelSetupPresentationID = id
        statusPanelPresented = true
        return id
    }

    func endPanelSetupPresentation(_ id: UUID?) {
        guard let id, id == panelSetupPresentationID else { return }
        statusPanelPresented = false
    }

    @discardableResult
    func continuePanelSetup(preferences: PreferencesStore, expected: OnboardingState,
                            presentationID: UUID?) -> Bool {
        guard statusPanelPresented, let presentationID,
              presentationID == panelSetupPresentationID else { return false }
        return resumeDeferredSetup(preferences: preferences, expected: expected)
    }

    func beginOnboarding() { cancelDeferredCarbonRestore(); menuSetupPresentationID = nil; present(.onboarding) }
    func showCoachMark() { cancelDeferredCarbonRestore(); menuSetupPresentationID = nil; present(.coachMark) }
    func showStatusPanel() { cancelDeferredCarbonRestore(); menuSetupPresentationID = nil; present(.statusPanel) }
    func showSettings() { cancelDeferredCarbonRestore(); menuSetupPresentationID = nil; present(.settings) }
    /// No production endpoint/trust composition is configured by default. Fail closed.
    /// A folder the updater cannot replace keeps the check disabled.
    var canCheckForUpdates: Bool {
        guard updateUnavailableCause != .unsupportedLocation else { return false }
        guard !upToDatePresented, updateService != nil, updateCheck == nil, downloadTask == nil, !cancellationPending else { return false }
        switch updates.state {
        case .idle, .completed, .failed(_, nil): return true
        default: return false // Do not overwrite an offer or an unreconciled transaction.
        }
    }

    /// Schedules launch and periodic checks while the preference is on.
    /// Missing update configuration does not schedule anything.
    func startAutomaticUpdates(preferences: PreferencesStore,
                               scheduler: any UpdateScheduling = TaskUpdateScheduler(),
                               timing: AutomaticUpdateTiming = .production,
                               jitter: any UpdateJitter = SystemUpdateJitter()) {
        guard automaticUpdateCoordinator == nil, canScheduleAutomaticChecks else { return }
        let coordinator = AutomaticUpdateCoordinator(router: self, preferences: preferences,
                                                     scheduler: scheduler, timing: timing, jitter: jitter)
        automaticUpdateCoordinator = coordinator
        coordinator.start()
    }

    /// Background admission. Up to date and every check failure stay silent.
    /// An available update opens the existing software-update window, unless
    /// automatic install is already on. That path downloads and stages quietly,
    /// then installs once no unrestored window is open and relaunches through
    /// the same path as a manual install.
    @discardableResult
    func checkForUpdatesInBackground(isEnabled: @escaping @MainActor () -> Bool,
                                     finished: @escaping @MainActor (ServiceOutcome<String?>) -> Void) -> Bool {
        guard canScheduleAutomaticChecks, isEnabled(), canCheckForUpdates, let updateService else { return false }
        guard updates.accept(.checking, generation: updates.generation) else { return false }
        UpdateDiagnostics.checkStarted("automatic")
        let generation = updates.renewGeneration()
        updateOfferIntent = nil
        offeredUpdateNotes = nil
        checkFailurePresentation = nil
        dismissUpToDate()
        updateCheckShowsResult = false
        let token = UUID()
        updateCheckToken = token
        updateCheck = Task { [weak self] in
            let outcome = await updateService.check(initiator: .automatic)
            self?.finishBackgroundCheck(outcome, generation: generation, token: token, isEnabled: isEnabled, finished: finished)
        }
        armUpdateCheckTimeout(generation: generation)
        return true
    }

    private func finishBackgroundCheck(_ outcome: ServiceOutcome<String?>, generation: UUID, token: UUID,
                                       isEnabled: @MainActor () -> Bool,
                                       finished: @MainActor (ServiceOutcome<String?>) -> Void) {
        if updateCheckToken == token {
            updateCheck = nil
            updateCheckToken = nil
            disarmUpdateCheckTimeout()
        }
        var reported = outcome
        defer { finished(reported) }
        guard updates.generation == generation else {
            reported = .failure(.cancelled)
            return
        }
        guard updates.state == .checking else {
            if case .failed(let reason, _) = updates.state { reported = .failure(reason) }
            else { reported = .failure(.cancelled) }
            return
        }
        if Task.isCancelled || !isEnabled() {
            reported = .failure(.cancelled)
            _ = updates.accept(.idle, generation: generation)
            return
        }
        guard let next = applyCheckedOffer(outcome, generation: generation) else { return }
        guard case .available(let version) = next else { return }
        if updates.installFutureUpdatesAutomatically,
           installOfferedUpdate(version: version, generation: updates.generation, automaticUpdates: true),
           let receipt = updates.downloadReceipt {
            unattendedInstallReceipt = receipt
            backgroundInstallReceipt = receipt
            watchHelperUpdateDismissal()
            return
        }
        present(.softwareUpdate)
    }

    /// Installs a download that this process just fetched because automatic install was already on.
    /// Restored receipts never reach this path, and verification stays inside the adapter.
    private func continueUnattendedInstall(receipt: OperationReceipt) {
        deferredBackgroundInstall = nil
        guard unattendedInstallReceipt == receipt else { return }
        guard updates.installFutureUpdatesAutomatically, installReady != nil else {
            let wasBackground = backgroundInstallReceipt == receipt
            releaseUnattendedTracking(receipt)
            if wasBackground, case .staged = updates.state { present(.softwareUpdate) }
            return
        }
        let token = updates.renewGeneration()
        Task { [weak self] in
            guard let self else { return }
            guard let installReady = self.installReady else {
                let wasBackground = self.backgroundInstallReceipt == receipt
                self.releaseUnattendedTracking(receipt)
                if wasBackground, case .staged = self.updates.state { self.present(.softwareUpdate) }
                return
            }
            let outcome = await installReady(receipt)
            self.releaseUnattendedTracking(receipt)
            guard self.updates.generation == token else { return }
            self.applyUnattended(outcome, receipt: receipt, generation: token)
        }
    }

    private func applyUnattended(_ outcome: ServiceOutcome<UpdateState>, receipt: OperationReceipt, generation: UUID) {
        let next: UpdateState
        switch outcome {
        case .success(let value): next = value
        case .failure(.adminRequired): next = .adminRequired(receipt)
        case .failure(let reason): next = .failed(reason, receipt)
        }
        switch next {
        case .awaitingRelaunch:
            _ = updates.accept(.installing(receipt), generation: generation)
            _ = updates.accept(next, generation: generation)
        case .completed, .handoffAccepted:
            finishLaunchedUpdate(next, receipt: receipt, generation: generation)
        case .adminRequired:
            _ = updates.accept(next, generation: generation)
        case .failed:
            _ = updates.accept(next, generation: generation)
        default:
            _ = updates.accept(.failed(.invalidData, receipt), generation: generation)
        }
    }

    func notePresentationReady(showPendingUI: Bool = true) {
        presentationReady = true
        if showPendingUI {
            if pendingReadyOffer {
                pendingReadyOffer = false
                present(.softwareUpdate)
            }
            deliverHelperUpdateFollowUp()
        }
        noteBackgroundInstallSurfaceChanged()
    }

    /// The panel and Settings may stay open. Setup, What's New, the software
    /// update window, and an in-progress removal may not.
    private var backgroundInstallIsSafe: Bool {
        presentationReady
            && !helperUpdate.presented
            && !helperNotApprovedPresented
            && !uninstallInFlight
            && uninstallIntent == nil
            && !finishSetupStrikePlaying
            && !backgroundInstallObstruction()
    }

    /// Called when a blocking surface closes. A staged background update installs
    /// only then, through the same relaunch path as a manual install.
    func noteBackgroundInstallSurfaceChanged() {
        guard let receipt = deferredBackgroundInstall else { return }
        installBackgroundUpdateWhenSafe(receipt)
    }

    private func installBackgroundUpdateWhenSafe(_ receipt: OperationReceipt) {
        guard backgroundInstallReceipt == receipt else { return }
        guard case .staged(let staged) = updates.state, staged == receipt,
              updates.downloadReceipt == receipt else { return }
        guard updates.installFutureUpdatesAutomatically, unattendedInstallReceipt == receipt else {
            releaseUnattendedTracking(receipt)
            present(.softwareUpdate)
            return
        }
        guard backgroundInstallIsSafe else {
            deferredBackgroundInstall = receipt
            return
        }
        continueUnattendedInstall(receipt: receipt)
    }

    private func releaseUnattendedTracking(_ receipt: OperationReceipt) {
        if unattendedInstallReceipt == receipt { unattendedInstallReceipt = nil }
        if backgroundInstallReceipt == receipt { backgroundInstallReceipt = nil }
        if deferredBackgroundInstall == receipt { deferredBackgroundInstall = nil }
    }

    private func watchHelperUpdateDismissal() {
        guard helperUpdateObservation == nil else { return }
        helperUpdateObservation = helperUpdate.$presented
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] presented in
                guard !presented else { return }
                Task { @MainActor in
                    self?.noteBackgroundInstallSurfaceChanged()
                }
            }
    }

    private func noteHelperFollowUp(_ receipt: OperationReceipt) {
        helperFollowUpReceipt = receipt
        if presentationReady { deliverHelperUpdateFollowUp() }
    }

    /// One alert per completed app-update receipt. The helper prompt still verifies before it installs.
    private func deliverHelperUpdateFollowUp() {
        guard presentationReady, let receipt = helperFollowUpReceipt else { return }
        helperFollowUpReceipt = nil
        guard helperChangedAfterUpdate(), updates.claimHelperFollowUp(receipt) else { return }
        showUpdate()
    }

    /// Settings and other live controls. The right-click item still has to match
    /// the menu that created it; a retained item is not a fresh user intent.
    @discardableResult
    func checkForUpdatesNow() -> Bool {
        guard canCheckForUpdates, updateService != nil else { return false }
        menuSetupPresentationID = nil
        return beginUpdateCheck()
    }

    /// Synchronous admission prevents two native actions from scheduling duplicate checks.
    /// A retained item from a closed/replaced menu is not a fresh user intent.
    @discardableResult
    func checkForUpdatesFromMenu(presentationID: UUID) -> Bool {
        guard presentationID == menuSetupPresentationID else { return false }
        return checkForUpdatesNow()
    }

    @discardableResult
    private func beginUpdateCheck() -> Bool {
        guard canCheckForUpdates, let updateService else { return false }
        guard updates.accept(.checking, generation: updates.generation) else { return false }
        UpdateDiagnostics.checkStarted("manual")
        let generation = updates.renewGeneration()
        updateOfferIntent = nil
        offeredUpdateNotes = nil
        checkFailurePresentation = nil
        updateCheckShowsResult = true
        let token = UUID()
        updateCheckToken = token
        updateCheck = Task { [weak self] in
            let outcome = await updateService.check(initiator: .manual)
            guard let self else { return }
            defer {
                if self.updateCheckToken == token {
                    self.updateCheck = nil
                    self.updateCheckToken = nil
                    self.disarmUpdateCheckTimeout()
                }
            }
            guard self.updateCheckToken == token, !Task.isCancelled else { return }
            guard self.updates.generation == generation, self.updates.state == .checking else { return }
            guard self.applyCheckedOffer(outcome, generation: generation) != nil else { return }
            if case .success(let version?) = outcome, self.updates.installFutureUpdatesAutomatically,
               self.installOfferedUpdate(version: version, generation: self.updates.generation, automaticUpdates: true) {
                self.unattendedInstallReceipt = self.updates.downloadReceipt
                return
            }
            if case .success(nil) = outcome {
                self.upToDateGeneration = generation
            } else if case .failure(let reason) = outcome, reason != .cancelled {
                self.checkFailurePresentation = CheckFailurePresentation(id: UUID(), generation: generation, reason: reason)
            }
        }
        armUpdateCheckTimeout(generation: generation)
        present(.softwareUpdate)
        return true
    }

    private func armUpdateCheckTimeout(generation: UUID) {
        disarmUpdateCheckTimeout()
        let timeout = updateCheckTimeout
        guard timeout.isFinite, timeout > 0 else { return }
        updateCheckDeadlineID = updateCheckScheduler.schedule(after: timeout) { [weak self] in
            self?.expireUpdateCheck(generation: generation)
        }
    }

    private func disarmUpdateCheckTimeout() {
        if let updateCheckDeadlineID {
            updateCheckScheduler.cancel(updateCheckDeadlineID)
        }
        updateCheckDeadlineID = nil
    }

    /// Moves a check that never finished out of `.checking`. A silent automatic
    /// check stays quiet. A check whose window is up, including a blank frame,
    /// shows the couldn’t-check alert and the Settings button can run again.
    func expireUpdateCheck(generation: UUID) {
        guard updates.generation == generation, updates.state == .checking else { return }
        UpdateDiagnostics.timedOut("check")
        guard updates.accept(.failed(.timedOut, nil), generation: generation) else { return }
        let task = updateCheck
        updateCheck = nil
        updateCheckToken = nil
        disarmUpdateCheckTimeout()
        task?.cancel()
        let showsResult = updateCheckShowsResult
        updateCheckShowsResult = false
        guard showsResult else { return }
        checkFailurePresentation = CheckFailurePresentation(id: UUID(), generation: generation, reason: .timedOut)
        present(.softwareUpdate)
    }

    /// Invalidate before signalling cancellation, including non-cooperative services.
    /// A saved cancel drops the in-flight task immediately so the next check is not
    /// stuck behind a transport that never resumes.
    @discardableResult
    func cancelUpdateCheck() -> Bool {
        guard updates.state == .checking else { return false }
        let saved = updates.cancel()
        let task = updateCheck
        if saved {
            updateCheck = nil
            updateCheckToken = nil
            updateCheckShowsResult = false
            disarmUpdateCheckTimeout()
            UpdateDiagnostics.checkOutcome("cancelled")
            SoftwareUpdateWindowMetrics.closePresentedWindow()
        }
        task?.cancel()
        return saved
    }

    func showUpdate() { menuSetupPresentationID = nil; present(.update) }
}


/// J3.1: all alert chrome, icon, typography and button layout belong to macOS.
enum HelperNotApprovedAlert {
    static let title = "Helper not approved"
    static let message = "Watt? can’t read components without it. Delta, Charger and Draw still work. Turn it on any time in Settings."
    static let primary = "Open System Settings"
    static let secondary = "Skip for Now"
}

struct HelperNotApprovedPresentation: ViewModifier {
    @ObservedObject var router: AppRouter
    let preferences: PreferencesStore
    let origin: ApprovalOrigin

    func body(content: Content) -> some View {
        content.alert(HelperNotApprovedAlert.title, isPresented: Binding(
            get: { router.helperNotApprovedPresented && router.failureOrigin == origin && preferences.theme != .platinum },
            set: { if !$0 && router.failureOrigin == origin { router.helperNotApprovedPresented = false } }
        )) {
            Button(HelperNotApprovedAlert.primary) {
                router.openSettingsAfterApprovalFailure(preferences: preferences)
            }
            .keyboardShortcut(.defaultAction)
            Button(HelperNotApprovedAlert.secondary, role: .cancel) {
                router.skipUnapprovedHelper(preferences: preferences)
            }
        } message: {
            Text(HelperNotApprovedAlert.message)
        }
        .onChange(of: router.helperNotApprovedPresented && router.failureOrigin == origin && preferences.theme == .platinum) { presented in
            guard presented else { return }
            PlatinumDeniedAlert.present(router: router, preferences: preferences)
        }
        .onDisappear {
            router.settingsHelperSetup.approvals.close(origin)
            if router.failureOrigin == origin { router.helperNotApprovedPresented = false }
        }
    }
}
