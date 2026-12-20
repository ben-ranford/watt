import AppIntents
import OSLog
import WidgetKit

/// Shared by the app and widget extension so WidgetKit can resolve the action
/// from the containing app's metadata and execute it in the widget process.
@available(macOS 14.0, *)
struct RefreshPowerWidgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Refresh Watt? widget"
    static let openAppWhenRun = false
    static let isDiscoverable = false

    #if compiler(>=6.2)
    @available(macOS 26.0, *)
    static var supportedModes: IntentModes { .background }
    @available(macOS 27.0, *)
    static var allowedExecutionTargets: IntentExecutionTargets { .widgetKitExtension }
    #endif

    func perform() async throws -> some IntentResult {
        // Read the newest local snapshot via the timeline provider. This neither
        // launches Watt? nor invokes its optional privileged sampler.
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetPowerSnapshot.kind)
        Logger(subsystem: "io.github.ben-ranford.watt.widget", category: "refresh")
            .notice("Manual widget refresh requested")
        return .result()
    }
}
