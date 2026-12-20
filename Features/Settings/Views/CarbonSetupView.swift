import SwiftUI

private struct CarbonSessionKey: EnvironmentKey {
    static let defaultValue: CarbonSession? = nil
}

private struct NativeCarbonCloseManagedKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var nativeCarbonCloseManaged: Bool {
        get { self[NativeCarbonCloseManagedKey.self] }
        set { self[NativeCarbonCloseManagedKey.self] = newValue }
    }
    var carbonSession: CarbonSession? {
        get { self[CarbonSessionKey.self] }
        set { self[CarbonSessionKey.self] = newValue }
    }
}

/// Shared, opt-in setup. Network consent is kept in this transient flow until a grid is confirmed.
struct CarbonSetupView: View {
    @ObservedObject var session: CarbonSession
    var startsWithOffer = true
    var completion: () -> Bool
    @Environment(\.wattTheme) private var theme
    @State private var step: Step = .offer
    @State private var selected: CarbonRegion?
    @State private var failure = false

    private enum Step { case offer, consent, region }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            switch step {
            case .offer:
                heading("Carbon-aware use", "See when your grid is forecast to have lower carbon intensity, and optionally estimate the emissions from your Mac’s charger input.")
                GroupBox("Your choice") {
                    Text("Set a grid region manually or find it with a one-time location request. You can change your choice in Settings.")
                        .foregroundStyle(.secondary)
                }
            case .consent:
                heading("Allow grid lookups?", "Watt? uses public grid data to check regional carbon intensity.")
                GroupBox("Providers") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("NESO (Great Britain) or AEMO (Australian NEM)")
                        Text("Only your confirmed grid region and fixed date ranges are used for requests. Power readings and precise location stay on your Mac.")
                    }
                    .foregroundStyle(.secondary)
                }
            case .region:
                if case let .suggested(region) = session.locationState {
                    heading("Confirm your region", "Your one-time location request suggests this grid. You can choose another region.")
                    GroupBox(region.displayName) {
                        VStack(alignment: .leading, spacing: 8) {
                            Text(region.carbonCapability)
                            Text("Only the grid region will be saved.")
                        }.foregroundStyle(.secondary)
                    }
                    action("Choose Manually") { session.cancelDetection() }
                } else {
                    heading("Choose a grid region", "Choose manually or find a suggested region using your location once.")
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(CarbonRegion.allCases) { region in
                            Button {
                                selected = region
                                session.cancelDetection()
                            } label: {
                                HStack {
                                    Image(systemName: selected == region ? "checkmark.circle.fill" : "circle")
                                    Text(region.displayName)
                                    Spacer()
                                    Text(region.supportsForecast ? "Forecast + history" : "History only")
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selected == region ? .isSelected : [])
                        }
                    }.padding(8)
                    if case .unavailable = session.locationState {
                        Text("Location is unavailable. Select your grid manually.")
                            .foregroundStyle(.secondary)
                    }
                    if case .detecting = session.locationState {
                        ProgressView("Finding your region…").controlSize(.small)
                    } else {
                        action("Find My Region") { Task { await session.detectRegion() } }
                            .accessibilityIdentifier("carbon.detect")
                    }
                }
            }
            if failure { Text("Couldn’t save your preferences. Try again.").foregroundStyle(.secondary) }
            Spacer(minLength: 12)
            HStack {
                action("Skip") { session.cancelDetection(); failure = !completion() }
                    .accessibilityIdentifier("carbon.skip")
                Spacer()
                switch step {
                case .offer: action("Set Up", prominent: true) { step = .consent }
                case .consent: action("Allow & Continue", prominent: true) { step = .region }
                case .region:
                    action("Confirm Region", prominent: true, enabled: proposed != nil) {
                        guard let region = proposed else { return }
                        guard session.enable(region: region) else { failure = true; return }
                        session.cancelDetection()
                        failure = !completion()
                    }
                    .accessibilityIdentifier("carbon.confirm")
                }
            }
        }
        .padding(24)
        .frame(width: WattSpacing.onboardingWidth).frame(minHeight: 350)
        .onAppear { if !startsWithOffer { step = .consent } }
        .background(OnboardingCloseObserver(onClose: { session.cancelDetection() }))
        .onDisappear { session.cancelDetection() }
        .wattThemedFont(.body, role: .application)
    }

    private var proposed: CarbonRegion? {
        if case let .suggested(region) = session.locationState { return region }
        return selected
    }

    private func heading(_ title: String, _ subtitle: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).wattThemedFont(.title2.bold(), role: .systemEmphasized)
                .accessibilityAddTraits(.isHeader)
            Text(subtitle).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    @ViewBuilder private func action(_ title: String, prominent: Bool = false, enabled: Bool = true, perform: @escaping () -> Void) -> some View {
        if theme == .platinum {
            PlatinumPushButton(title: title, prominent: prominent, enabled: enabled, action: perform)
        } else if prominent {
            Button(title, action: perform).buttonStyle(.borderedProminent).disabled(!enabled)
        } else {
            Button(title, action: perform).disabled(!enabled)
        }
    }
}

extension CarbonRegion {
    var carbonCapability: String {
        providerName + (supportsForecast ? " · Forecast and observed estimates" : " · History only · Forecast unavailable")
    }
}
