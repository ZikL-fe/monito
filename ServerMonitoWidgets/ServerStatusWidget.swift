import WidgetKit
import SwiftUI

struct ServerStatusEntry: TimelineEntry {
    let date: Date
    let nodes: [WidgetNodeSnapshot]
}

struct ServerStatusProvider: TimelineProvider {
    func placeholder(in context: Context) -> ServerStatusEntry {
        ServerStatusEntry(date: Date(), nodes: Self.sampleNodes)
    }

    func getSnapshot(in context: Context, completion: @escaping (ServerStatusEntry) -> Void) {
        let saved = SharedContainer.loadWidgetNodes()
        completion(ServerStatusEntry(date: Date(), nodes: saved.isEmpty ? Self.sampleNodes : saved))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<ServerStatusEntry>) -> Void) {
        let saved = SharedContainer.loadWidgetNodes()
        let entry = ServerStatusEntry(date: Date(), nodes: saved.isEmpty ? Self.sampleNodes : saved)
        let next = Calendar.current.date(byAdding: .minute, value: 5, to: Date()) ?? Date().addingTimeInterval(300)
        completion(Timeline(entries: [entry], policy: .after(next)))
    }

    static let sampleNodes: [WidgetNodeSnapshot] = [
        WidgetNodeSnapshot(
            id: "sample-1",
            panelId: UUID(),
            panelName: "Komari",
            panelType: .komari,
            name: "OVH-DE",
            region: "DE",
            os: "Debian 13",
            isOnline: true,
            cpuPercent: 9.4,
            ramPercent: 68.9,
            diskPercent: 47.0,
            netDownBps: 12_288,
            netUpBps: 39_936,
            latencyMs: 146,
            uptimeSeconds: 3_200_000,
            updatedAt: Date()
        ),
        WidgetNodeSnapshot(
            id: "sample-2",
            panelId: UUID(),
            panelName: "Komari",
            panelType: .komari,
            name: "HK-BGP",
            region: "HK",
            os: "Debian 12",
            isOnline: true,
            cpuPercent: 21.8,
            ramPercent: 71.0,
            diskPercent: 58.0,
            netDownBps: 98_500,
            netUpBps: 124_000,
            latencyMs: 36,
            uptimeSeconds: 1_650_000,
            updatedAt: Date()
        )
    ]
}

struct ServerStatusWidgetEntryView: View {
    @Environment(\.widgetFamily) private var family
    var entry: ServerStatusEntry

    var body: some View {
        switch family {
        case .systemSmall:
            smallView
        default:
            mediumOrLargeView
        }
    }

    private var smallView: some View {
        let node = entry.nodes.first
        return VStack(alignment: .leading, spacing: 6) {
            if let node {
                HStack(spacing: 6) {
                    Text(Formatters.flagEmoji(for: node.region))
                    Text(node.name)
                        .font(.headline)
                        .lineLimit(1)
                    Spacer()
                    Image(systemName: node.panelType.symbolName)
                        .font(.caption2)
                        .foregroundStyle(.blue)
                }
                Text(node.isOnline ? "● 在线" : "● 离线")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(node.isOnline ? .green : .red)
                Spacer()
                HStack {
                    Text("CPU").font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.1f%%", node.cpuPercent)).font(.caption.weight(.bold).monospacedDigit())
                }
                HStack {
                    Text("内存").font(.caption2).foregroundStyle(.secondary)
                    Spacer()
                    Text(String(format: "%.0f%%", node.ramPercent)).font(.caption.weight(.bold).monospacedDigit())
                }
                HStack {
                    Text("↓ \(Formatters.speed(node.netDownBps))")
                    Spacer()
                    if let ms = node.latencyMs {
                        Text("\(ms)ms").foregroundStyle(.blue)
                    }
                }
                .font(.system(size: 10).monospacedDigit())
                .foregroundStyle(.secondary)
            } else {
                Text("暂无节点").font(.caption).foregroundStyle(.secondary)
            }
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }

    private var mediumOrLargeView: some View {
        let count = family == .systemLarge ? 5 : 2
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("ServerMonito 服务器状态", systemImage: "server.rack")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(entry.date, style: .time)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            ForEach(entry.nodes.prefix(count)) { node in
                HStack(spacing: 8) {
                    Text(Formatters.flagEmoji(for: node.region))
                    Circle()
                        .fill(node.isOnline ? .green : .red)
                        .frame(width: 7, height: 7)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 4) {
                            Text(node.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                            Image(systemName: node.panelType.symbolName).font(.caption2).foregroundStyle(.blue)
                        }
                        Text("↓ \(Formatters.speed(node.netDownBps))  ↑ \(Formatters.speed(node.netUpBps))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(String(format: "C %.0f%% · M %.0f%%", node.cpuPercent, node.ramPercent))
                            .font(.caption2.weight(.semibold).monospacedDigit())
                        if let ms = node.latencyMs {
                            Text("\(ms) ms")
                                .font(.caption2.weight(.bold).monospacedDigit())
                                .foregroundStyle(ms < 100 ? .green : .orange)
                        }
                    }
                }
                if node.id != entry.nodes.prefix(count).last?.id {
                    Divider().opacity(0.4)
                }
            }
            Spacer(minLength: 0)
        }
        .containerBackground(.fill.tertiary, for: .widget)
    }
}

struct ServerStatusWidget: Widget {
    let kind = "ServerStatusWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: ServerStatusProvider()) { entry in
            ServerStatusWidgetEntryView(entry: entry)
        }
        .configurationDisplayName("服务器状态")
        .description("实时展示 Komari / 哪吒 / SSH / CF-Monitor / 极简探针节点指标。")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
    }
}
