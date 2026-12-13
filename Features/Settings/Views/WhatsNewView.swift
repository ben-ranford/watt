import SwiftUI

/// One native window for the signed notes of the version that is running.
/// Appearance records that the notes were shown. Closing does not.
/// Done on the automatic post-update window plays the Finish Setup bolt, then closes.
struct WhatsNewView: View {
    static func headline(version: String) -> String { "What’s New in Watt? \(version)" }
    static func summary(version: String) -> String { "You updated to \(version)." }
    static let closeTitle = "Done"

    let version: String
    let notes: String?
    var recordAppearance: () -> Void = {}
    var strikeAnchor: FinishSetupStrikeAnchor? = nil
    var onClose: () -> Void = {}

    /// Done on the automatic What's New window. Plays the Finish Setup bolt, then
    /// closes. The notes stay up until Done: appearing only records that they
    /// were shown. A manual reopen, or any window that was not that automatic
    /// one, just closes. A second Done while the bolt is playing does nothing.
    static func finish(router: AppRouter, strike: any FinishSetupStrikePlaying,
                       request: FinishSetupStrikeRequest, dismiss: @escaping () -> Void) {
        guard router.takeWhatsNewStrike() else {
            if !router.whatsNewStrikePlaying { dismiss() }
            return
        }
        strike.play(request) {
            router.whatsNewStrikeDidEnd()
            dismiss()
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 16) {
                Image("WattAppIcon").resizable().frame(width: 64, height: 64)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 6) {
                    Text(Self.headline(version: version))
                        .font(.body).fontWeight(.semibold)
                        .accessibilityIdentifier("whatsNew.title")
                        .accessibilityLabel(Self.headline(version: version))
                    Text(Self.summary(version: version))
                        .font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityLabel(Self.summary(version: version))
                }
            }
            Text(UpdateAvailableContent.changesHeading).font(.headline)
                .accessibilityLabel(UpdateAvailableContent.changesHeading)
            ReleaseNotesBlock(notes: notes)
                .accessibilityIdentifier("whatsNew.notes")
            HStack {
                Spacer()
                Button(Self.closeTitle, action: onClose)
                    .buttonStyle(.borderedProminent)
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("whatsNew.done")
                    .modifier(WhatsNewStrikeAnchor(anchor: strikeAnchor))
            }
        }
        .padding(20)
        .frame(width: 520)
        .frame(minHeight: 280)
        .onAppear(perform: recordAppearance)
    }
}

/// Aims the existing Finish Setup bolt at Done. No anchor leaves the button as it was.
private struct WhatsNewStrikeAnchor: ViewModifier {
    let anchor: FinishSetupStrikeAnchor?

    func body(content: Content) -> some View {
        if let anchor {
            content.finishSetupStrikeAnchor(anchor)
        } else {
            content
        }
    }
}

struct WhatsNewScene: View {
    @EnvironmentObject private var router: AppRouter
    @Environment(\.dismiss) private var dismiss
    @Environment(\.wattTheme) private var theme
    @State private var strikeAnchor = FinishSetupStrikeAnchor()

    var body: some View {
        if theme == .platinum {
            PlatinumWhatsNewView(
                version: router.whatsNewPresentation?.version ?? router.currentAppVersion,
                notes: router.whatsNewPresentation?.notes,
                strikeAnchor: strikeAnchor,
                onClose: finish
            )
            .onAppear { router.whatsNewDidAppear() }
        } else {
            WhatsNewView(
                version: router.whatsNewPresentation?.version ?? router.currentAppVersion,
                notes: router.whatsNewPresentation?.notes,
                recordAppearance: { router.whatsNewDidAppear() },
                strikeAnchor: strikeAnchor,
                onClose: finish
            )
        }
    }

    private func finish() {
        WhatsNewView.finish(router: router, strike: router.finishSetupStrike,
                            request: strikeAnchor.request(router: router), dismiss: { dismiss() })
    }
}
