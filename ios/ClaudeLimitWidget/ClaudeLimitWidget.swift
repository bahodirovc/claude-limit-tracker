import WidgetKit
import SwiftUI

private let appGroupId = "group.com.example.claudelimittracker"

struct ClaudeLimitEntry: TimelineEntry {
    let date: Date
    let fiveHourPct: Int
    let fiveHourReset: String
    let sevenDayPct: Int
    let sevenDayReset: String
    let planName: String
    let lastUpdated: String
}

struct ClaudeLimitProvider: TimelineProvider {
    func placeholder(in context: Context) -> ClaudeLimitEntry {
        ClaudeLimitEntry(
            date: Date(),
            fiveHourPct: 42,
            fiveHourReset: "2s 30d",
            sevenDayPct: 27,
            sevenDayReset: "4k 11s",
            planName: "Claude Pro",
            lastUpdated: "12:00"
        )
    }

    func getSnapshot(in context: Context, completion: @escaping (ClaudeLimitEntry) -> Void) {
        completion(readEntry())
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ClaudeLimitEntry>) -> Void) {
        let entry = readEntry()
        let nextRefresh = Calendar.current.date(byAdding: .minute, value: 15, to: Date()) ?? Date()
        let timeline = Timeline(entries: [entry], policy: .after(nextRefresh))
        completion(timeline)
    }

    private func readEntry() -> ClaudeLimitEntry {
        let defaults = UserDefaults(suiteName: appGroupId)
        return ClaudeLimitEntry(
            date: Date(),
            fiveHourPct: defaults?.integer(forKey: "five_hour_pct") ?? 0,
            fiveHourReset: defaults?.string(forKey: "five_hour_reset") ?? "--",
            sevenDayPct: defaults?.integer(forKey: "seven_day_pct") ?? 0,
            sevenDayReset: defaults?.string(forKey: "seven_day_reset") ?? "--",
            planName: defaults?.string(forKey: "plan_name") ?? "Claude",
            lastUpdated: defaults?.string(forKey: "last_updated") ?? "--:--"
        )
    }
}

struct ClaudeLimitWidgetView: View {
    var entry: ClaudeLimitEntry
    @Environment(\.widgetFamily) var family

    private let accentColor = Color(red: 0.85, green: 0.47, blue: 0.34)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(entry.planName)
                    .font(.caption.bold())
                    .foregroundColor(accentColor)
                Spacer()
                Text(entry.lastUpdated)
                    .font(.caption2)
                    .foregroundColor(.secondary)
            }

            limitRow(
                title: "5 soatlik",
                pct: entry.fiveHourPct,
                reset: entry.fiveHourReset,
                tint: accentColor
            )

            if family != .systemSmall {
                limitRow(
                    title: "Haftalik",
                    pct: entry.sevenDayPct,
                    reset: entry.sevenDayReset,
                    tint: .green
                )
            } else {
                HStack {
                    Text("Haftalik: \(entry.sevenDayPct)%")
                        .font(.caption2.bold())
                    Spacer()
                    Text(entry.sevenDayReset)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        }
        .padding()
        .containerBackground(.fill.tertiary, for: .widget)
    }

    @ViewBuilder
    private func limitRow(title: String, pct: Int, reset: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title)
                    .font(.caption.bold())
                Spacer()
                Text("\(pct)%")
                    .font(.caption.bold())
            }
            ProgressView(value: Double(pct), total: 100.0)
                .tint(tint)
            Text("Yangilanish: \(reset)")
                .font(.caption2)
                .foregroundColor(.secondary)
        }
    }
}

@main
struct ClaudeLimitWidget: Widget {
    let kind: String = "ClaudeLimitWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ClaudeLimitProvider()) { entry in
            ClaudeLimitWidgetView(entry: entry)
        }
        .configurationDisplayName("Claude Limitlar")
        .description("5 soatlik va haftalik Claude.ai limitlaringizni kuzating.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}
