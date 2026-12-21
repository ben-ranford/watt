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
    @State private var chosenRegion: CarbonRegion?
    @State private var chosenSource: CarbonDataSource = .openElectricity
    @State private var acceptedCommunityTerms = false
    @State private var recordHistory = true

    private enum Step { case offer, consent, region, source }

    private var upgradingAEMO: Bool {
        startsWithOffer && session.enabled && session.source == .aemo
    }

    var body: some View {
        CarbonSetupPage(minimumHeight: step == .source ? 480 : 350) {
            switch step {
            case .offer:
                heading(upgradingAEMO ? "Live carbon guidance" : "Carbon-aware use",
                        upgradingAEMO
                        ? "Compare current grid emissions with the past day and match charger energy to five-minute carbon readings."
                        : "Find lower-carbon times to use your Mac and estimate the impact of your charger energy.")
                Text(upgradingAEMO
                     ? "Your existing AEMO history stays separate. Skip to keep your current data source."
                     : "Choose a grid manually or use your location once. You can change sources and regions in Settings.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            case .consent:
                heading("Allow grid lookups?", "Watt? uses public grid data to check regional carbon intensity.")
                GroupBox("Providers") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("NESO (Great Britain) · Open Electricity or AEMO (Australian NEM)")
                        Text("Only your confirmed grid region and fixed date ranges are used for requests. Power readings and precise location stay on your Mac.")
                    }
                    .foregroundStyle(.secondary)
                }
                Text("Watt? records estimated carbon impact from charger energy on this Mac by default. You can turn recording off in Settings.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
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
                                    Text(region.supportsForecast ? "Forecast + history" : "Live or daily history")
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
            case .source:
                if let region = chosenRegion {
                    CarbonSourceChoice(region: region, source: $chosenSource,
                                       acceptedCommunityTerms: $acceptedCommunityTerms, recordHistory: $recordHistory)
                }
            }
            if failure { Text("Couldn’t save your preferences. Try again.").foregroundStyle(.secondary) }
        } footer: {
            HStack(spacing: 12) {
                Spacer(minLength: 0)
                action("Skip") { session.cancelDetection(); failure = !completion() }
                    .accessibilityIdentifier("carbon.skip")
                switch step {
                case .offer:
                    action("Next", prominent: true) {
                        if upgradingAEMO, let region = session.region { chooseSource(for: region) }
                        else { step = .consent }
                    }
                        .accessibilityIdentifier("carbon.next")
                case .consent: action("Allow & Continue", prominent: true) { step = .region }
                case .region:
                    action("Confirm Region", prominent: true, enabled: proposed != nil) {
                        guard let region = proposed else { return }
                        if region.supportsForecast {
                            commit(region: region, source: .neso)
                        } else {
                            chooseSource(for: region)
                        }
                    }
                    .accessibilityIdentifier("carbon.confirm")
                case .source:
                    action("Enable", prominent: true, enabled: chosenSource != .openElectricity || acceptedCommunityTerms) {
                        guard let region = chosenRegion else { return }
                        commit(region: region, source: chosenSource)
                    }
                    .accessibilityIdentifier("carbon.source.enable")
                }
            }
        }
        .onAppear {
            recordHistory = session.enabled ? session.historyEnabled : true
            if !startsWithOffer { step = .consent }
        }
        .background(OnboardingCloseObserver(onClose: { session.cancelDetection() }))
        .onDisappear { session.cancelDetection() }
        .wattThemedFont(.body, role: .application)
    }

    private func chooseSource(for region: CarbonRegion) {
        chosenRegion = region
        chosenSource = session.source == .aemo && !upgradingAEMO ? .aemo : .openElectricity
        acceptedCommunityTerms = false
        session.cancelDetection()
        step = .source
    }

    private func commit(region: CarbonRegion, source: CarbonDataSource) {
        guard session.enable(region: region, source: source, acceptedCommunityTerms: acceptedCommunityTerms,
                             recordHistory: recordHistory) else {
            failure = true
            return
        }
        session.cancelDetection()
        failure = !completion()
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
            Button(title, action: perform).buttonStyle(.bordered).disabled(!enabled)
        }
    }
}

/// A setup page reports its unconstrained vertical size to the native window.
struct CarbonSetupPage<Content: View, Footer: View>: View {
    let minimumHeight: CGFloat
    @ViewBuilder var content: () -> Content
    @ViewBuilder var footer: () -> Footer

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            content()
            Spacer(minLength: 12)
            footer()
        }
        .padding(24)
        .frame(width: WattSpacing.onboardingWidth)
        .frame(minHeight: minimumHeight)
        .fixedSize(horizontal: false, vertical: true)
        .background {
            GeometryReader { geometry in
                OnboardingWindowSizer(minimumContentSize: geometry.size)
            }
        }
    }
}

struct CarbonSourceChoice: View {
    let region: CarbonRegion
    @Binding var source: CarbonDataSource
    @Binding var acceptedCommunityTerms: Bool
    @Binding var recordHistory: Bool
    @Environment(\.wattTheme) private var theme

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Choose a data source").wattThemedFont(.title2.bold(), role: .systemEmphasized)
                .accessibilityAddTraits(.isHeader)
                .accessibilityIdentifier("carbon.source.title")
            Text(region.displayName + " · Australian NEM").foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 10) {
                ForEach([CarbonDataSource.openElectricity, .aemo], id: \.self) { option in
                    VStack(alignment: .leading, spacing: 3) {
                        sourceRadio(option)
                        Text(option == .openElectricity
                             ? "Five-minute operational CO₂ observations and comparison with the previous 24 hours."
                             : "Daily CO₂e factors published weekly.")
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.leading, 20)
                    }
                }
            }
            .padding(10)
            .background { RoundedRectangle(cornerRadius: theme == .platinum ? 0 : 8).fill(.secondary.opacity(0.08)) }
            if source == .openElectricity {
                Text("Only your confirmed region and fixed date ranges are sent to Open Electricity.")
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                CarbonCommunityConsent(accepted: $acceptedCommunityTerms)
            }
            if theme == .platinum {
                PlatinumCheckbox(title: "Record estimated carbon impact on this Mac", isOn: $recordHistory)
            } else {
                Toggle("Record estimated carbon impact on this Mac", isOn: $recordHistory).toggleStyle(.checkbox)
            }
            Text("Change source or turn recording off anytime in Settings.").foregroundStyle(.secondary)
        }
    }

    @ViewBuilder private func sourceRadio(_ option: CarbonDataSource) -> some View {
        if theme == .platinum {
            PlatinumRadio(title: option.displayTitle, selected: source == option) { source = option }
        } else {
            Button { source = option } label: {
                Label(option.displayTitle, systemImage: source == option ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(source == option ? Color.accentColor : .primary)
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(source == option ? .isSelected : [])
        }
    }
}

extension CarbonRegion {
    var carbonCapability: String {
        supportsForecast ? "NESO · Forecast and observed estimates" : "Live observations or daily history"
    }
}

extension CarbonDataSource {
    var displayTitle: String {
        switch self {
        case .neso: "NESO · Forecast and history"
        case .aemo: "AEMO · Daily history"
        case .openElectricity: "Open Electricity · Live"
        }
    }
}

/// This acknowledgment is intentionally separate from general grid lookup consent.
struct CarbonCommunityConsent: View {
    @Binding var accepted: Bool
    @Environment(\.wattTheme) private var theme
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            let title = "I acknowledge the Community data licence allows non-commercial use only."
            if theme == .platinum { PlatinumCheckbox(title: title, isOn: $accepted) }
            else { Toggle(title, isOn: $accepted).toggleStyle(.checkbox) }
            CarbonCommunityLinks()
        }
        .accessibilityIdentifier("carbon.source.communityConsent")
    }
}

struct CarbonCommunityLinks: View {
    var body: some View {
        HStack(spacing: 12) {
            Link("Open Electricity", destination: URL(string: "https://openelectricity.org.au/")!)
            Link("CC BY-NC 4.0", destination: URL(string: "https://creativecommons.org/licenses/by-nc/4.0/")!)
            Link("Community licence", destination: URL(string: "https://platform.openelectricity.org.au/license")!)
            Link("Terms", destination: URL(string: "https://platform.openelectricity.org.au/terms")!)
        }
        .wattThemedFont(.caption, role: .small)
    }
}
