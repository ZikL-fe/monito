import WidgetKit
import ActivityKit
import SwiftUI

struct KomariNetworkEntry: TimelineEntry {
    let date: Date
    let lines: [WidgetPingLineSnapshot]
}

struct KomariNetworkProvider: TimelineProvider {
    func placeholder(in context: Context) -> KomariNetworkEntry {
        KomariNetworkEntry(date: Date(), lines: Self.sampleLines)
    }

    func getSnapshot(in context: Context, completion: @escaping (KomariNetworkEntry) -> Void) {
        let saved = SharedContainer.loadWidgetPingLines()
        completion(KomariNetworkEntry(date: Date(), lines: saved.isEmpty ? Self.sampleLines : saved))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<KomariNetworkEntry>) -> Void) {
        let saved = SharedContainer.loadWidgetPingLines()
        let entry = KomariNetworkEntry(date: Date(), lines: saved.isEmpty ? Self.sampleLines : saved)
        let next = Calendar.current.date(byAdding: .minute, value: 5, to: Date()) ?? Date().addingTimeInterval(300)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    static let sampleLines: [WidgetPingLineSnapshot] = [
        WidgetPingLineSnapshot(id: "1", nodeName: "OVH-DE", taskName: "电信 CT", target: "202.97.x.x", latestMs: 146, avgMs: 148, lossPercent: 0, updatedAt: Date()),
        WidgetPingLineSnapshot(id: "2", nodeName: "OVH-DE", taskName: "联通 CU", target: "219.158.x.x", latestMs: 132, avgMs: 135, lossPercent: 0, updatedAt: Date()),
        WidgetPingLineSnapshot(id: "3", nodeName: "OVH-DE", taskName: "移动 CM", target: "221.176.x.x", latestMs: 164, avgMs: 171, lossPercent: 0.5, updatedAt: Date())
    ]
}

struct KomariNetworkWidgetView: View {
    var entry: KomariNetworkEntry

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("Komari 网络线路", systemImage: "antenna.radiowaves.left.and.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.blue)
                Spacer()
                Text(entry.date, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            ForEach(entry.lines.prefix(3)) { line in
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("\(line.nodeName) · \(line.taskName)")
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                        Text(String(format: "平均 %dms · 丢包 %.1f%%", line.avgMs, line.lossPercent))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(line.latestMs >= 0 ? "\(line.latestMs) ms" : "超时")
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(line.latestMs < 100 ? .green : (line.latestMs < 200 ? .orange : .red))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.blue.opacity(0.1), in: Capsule())
                }
            }
            Spacer(minLength: 0)
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct KomariNetworkWidget: Widget {
    let kind = "KomariNetworkWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: KomariNetworkProvider()) { entry in
            KomariNetworkWidgetView(entry: entry)
        }
        .configurationDisplayName("Komari 网络线路")
        .description("展示 Komari 各线路实时 Ping 延迟与丢包率。")
        .supportedFamilies([.systemMedium])
    }
}

// MARK: - Live Activity Widget for Terminal Sessions (v1.2.1)

struct TerminalSessionLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: TerminalSessionAttributes.self) { context in
            HStack(spacing: 12) {
                Image(systemName: "terminal.fill")
                    .font(.title3)
                    .foregroundStyle(.green)
                VStack(alignment: .leading, spacing: 2) {
                    Text(context.attributes.nodeName)
                        .font(.headline)
                    Text("\(context.attributes.panelName) · \(context.state.statusText)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Text("\(context.state.activeSessionsCount) 会话")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(.green.opacity(0.16), in: Capsule())
            }
            .padding()
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label(context.attributes.nodeName, systemImage: "terminal.fill")
                        .font(.caption.weight(.semibold))
                }
                DynamicIslandExpandedRegion(.trailing) {
                    Text("\(context.state.activeSessionsCount) 会话")
                        .font(.caption2)
                        .foregroundStyle(.green)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text("\(context.attributes.panelName) · \(context.state.statusText)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            } compactLeading: {
                Image(systemName: "terminal.fill")
                    .foregroundStyle(.green)
            } compactTrailing: {
                Text("\(context.state.activeSessionsCount)")
                    .font(.caption2.weight(.bold))
            } minimal: {
                Image(systemName: "terminal.fill")
                    .foregroundStyle(.green)
            }
        }
    }
}
