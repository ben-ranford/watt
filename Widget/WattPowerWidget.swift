import AppIntents
import SwiftUI
import WidgetKit

struct PowerEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetPowerSnapshot?
}

struct PowerProvider: TimelineProvider {
    func placeholder(in context: Context) -> PowerEntry {
        PowerEntry(date: Date(), snapshot: nil)
    }

    func getSnapshot(in context: Context, completion: @escaping (PowerEntry) -> Void) {
        completion(entry(now: Date()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<PowerEntry>) -> Void) {
        let now = Date()
        let current = entry(now: now)
        let refresh = now.addingTimeInterval(WidgetPowerSnapshot.reloadInterval)
        var entries = [current]
        if let snapshot = current.snapshot {
            entries.append(PowerEntry(date: snapshot.timestamp.addingTimeInterval(WidgetPowerSnapshot.maximumAge), snapshot: nil))
        }
        completion(Timeline(entries: entries, policy: .after(refresh)))
    }

    private func entry(now: Date) -> PowerEntry {
        let snapshot = WidgetPowerSnapshot.productionURL().flatMap { WidgetPowerSnapshot.read(from: $0, at: now) }
        return PowerEntry(date: now, snapshot: snapshot)
    }
}

struct PowerWidgetView: View {
    let entry: PowerEntry

    var body: some View {
        if #available(macOS 14.0, *) {
            content.containerBackground(for: .widget) { Color(nsColor: .windowBackgroundColor) }
        } else {
            content.padding().background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 4) {
            header
            Spacer(minLength: 3)
            if let snapshot = entry.snapshot {
                if #available(macOS 14.0, *) {
                    reading(snapshot).invalidatableContent()
                } else {
                    reading(snapshot)
                }
            } else {
                Text("No reading").font(.headline)
                Text("Open Watt? for a fresh reading.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private var header: some View {
        HStack(spacing: 4) {
            Label("Watt?", systemImage: "bolt.fill")
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
            Spacer(minLength: 0)
            if #available(macOS 14.0, *) {
                Button(intent: RefreshPowerWidgetIntent()) {
                    Image(systemName: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                        .frame(width: 26, height: 26)
                        .background(.primary.opacity(0.09), in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Refresh power reading")
            }
        }
    }

    private func reading(_ snapshot: WidgetPowerSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(snapshot.title)
                .font(.caption).foregroundStyle(.secondary)
                .lineLimit(1)
            if let value = snapshot.value {
                Text(value).font(.system(size: 29, weight: .semibold, design: .rounded))
                    .monospacedDigit().minimumScaleFactor(0.55).lineLimit(1)
            } else if snapshot.showsWatts || (snapshot.batteryPercentage == nil && snapshot.batteryStatus == nil) {
                Text("No reading").font(.headline)
            }
            if let percentage = snapshot.batteryPercentage {
                HStack(spacing: 4) {
                    Text("\(percentage)%").font(.subheadline.weight(.semibold)).monospacedDigit()
                    if let status = snapshot.batteryStatus {
                        Text(status).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1).minimumScaleFactor(0.7)
            } else if let status = snapshot.batteryStatus {
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 2)
            Text("Updated \(snapshot.timestamp, style: .relative) ago")
                .lineLimit(1).minimumScaleFactor(0.75)
                .font(.caption2).foregroundStyle(.secondary)
        }
    }
}

@main
struct WattPowerWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetPowerSnapshot.kind, provider: PowerProvider()) { entry in
            PowerWidgetView(entry: entry)
        }
        .configurationDisplayName("Power")
        .description("Recent power and battery readings from Watt?.")
        .supportedFamilies([.systemSmall])
    }
}
