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
        let refresh = now.addingTimeInterval(15 * 60)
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
            content.containerBackground(for: .widget) { Color.clear }
        } else {
            content.padding()
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("Watt?", systemImage: "bolt.fill")
                .font(.headline)
            Spacer(minLength: 4)
            if let snapshot = entry.snapshot {
                Text(snapshot.title).font(.caption).foregroundStyle(.secondary)
                if let value = snapshot.value {
                    Text(value).font(.system(.title2, design: .rounded, weight: .semibold))
                        .monospacedDigit().minimumScaleFactor(0.6).lineLimit(1)
                } else if snapshot.showsWatts || (snapshot.batteryPercentage == nil && snapshot.batteryStatus == nil) {
                    Text("No reading").font(.headline)
                }
                if let percentage = snapshot.batteryPercentage {
                    Text("\(percentage)%").font(.headline).monospacedDigit()
                }
                if let status = snapshot.batteryStatus {
                    Text(status).font(.caption).foregroundStyle(.secondary)
                }
                Text(snapshot.timestamp, style: .relative)
                    .font(.caption2).foregroundStyle(.secondary)
            } else {
                Text("No reading").font(.headline)
                Text("Open Watt? for a fresh reading.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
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
