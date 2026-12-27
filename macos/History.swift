import SwiftUI

struct AlertHistory {
    struct Entry: Identifiable {
        let id = UUID()
        let at: Date
        var notice: BarNotice
        var unread = true
    }

    private(set) var entries: [Entry] = []
    private var muted: [String: Date] = [:]
    var unread: Int { entries.filter(\.unread).count }

    private static func key(_ notice: BarNotice) -> String? {
        notice.destination.map { notice.provider.rawValue + "/" + $0 }
    }
    func isMuted(_ notice: BarNotice, at now: Date) -> Bool {
        guard let id = Self.key(notice), let end = muted[id] else { return false }
        return end > now
    }
    mutating func toggleMute(_ notice: BarNotice, at now: Date) {
        guard let id = Self.key(notice) else { return }
        muted[id] = isMuted(notice, at: now) ? nil : now.addingTimeInterval(1800)
    }
    mutating func prune(_ now: Date) {
        entries.removeAll { now.timeIntervalSince($0.at) >= 86400 }
        muted = muted.filter { $0.value > now }
    }
    mutating func record(_ notice: BarNotice, at now: Date, seen: Bool = false) -> Bool {
        prune(now)
        guard !notice.preview, !isMuted(notice, at: now) else { return false }
        if let id = Self.key(notice) { entries.removeAll { Self.key($0.notice) == id } }
        entries.insert(Entry(at: now, notice: notice, unread: !seen), at: 0)
        entries = Array(entries.prefix(5))
        return true
    }
    mutating func markRead() {
        for i in entries.indices { entries[i].unread = false }
    }
    mutating func clear() { entries.removeAll() }
    mutating func hideNames() {
        for i in entries.indices where entries[i].notice.review || entries[i].notice.budget {
            entries[i].notice.title = entries[i].notice.budget ? "Chat budget" : "Heavy chat activity"
        }
    }
}

struct HistoryPanel: View {
    @ObservedObject var model: Model
    @ObservedObject private var monitor = BarMonitor.shared
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Recent alerts").font(.title2.bold())
                Spacer()
                if !monitor.history.entries.isEmpty || monitor.away.latest != nil {
                    Button("Clear") { monitor.clearHistory() }.buttonStyle(.plain).foregroundStyle(Ink.muted)
                }
            }
            Text("Last 5 alerts across both apps · Up to 24 hours")
                .font(.callout).foregroundStyle(Ink.muted)
            if monitor.history.entries.isEmpty && monitor.away.latest == nil {
                Spacer()
                VStack(spacing: 12) {
                    Image(systemName: "bell").font(.system(size: 28, weight: .light))
                    Text("No recent alerts").font(.headline)
                    Text("Missed a pop-up? Your alerts stay here until you clear them, quit the W or a day passes.")
                        .multilineTextAlignment(.center).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                    Button("Alert settings") { model.inbox = false; model.settings = true }
                }.padding(18).frame(maxWidth: .infinity)
                Spacer()
            } else {
                ScrollView {
                    VStack(spacing: 10) {
                        if let report = monitor.away.latest { AwaySummary(report: report) }
                        ForEach(monitor.history.entries) { item in
                            let alert = item.notice
                            VStack(alignment: .leading, spacing: 8) {
                                Button { monitor.open?(alert) } label: {
                                    VStack(alignment: .leading, spacing: 6) {
                                        HStack {
                                            Text(alert.provider.rawValue).fontWeight(.semibold)
                                            Spacer()
                                            Text(item.at.formatted(.dateTime.month(.abbreviated).day().hour().minute()))
                                            Image(systemName: alert.destination == nil ? "chevron.right" : "arrow.up.right")
                                        }.font(.caption).foregroundStyle(Ink.muted)
                                        Text(alert.title).font(.headline).lineLimit(2)
                                        Text(alert.detail).font(.callout).foregroundStyle(Ink.muted)
                                    }.frame(maxWidth: .infinity, alignment: .leading).contentShape(Rectangle())
                                }.buttonStyle(.plain)
                                if alert.destination != nil {
                                    Button {
                                        monitor.toggleMute(alert)
                                    } label: {
                                        let muted = monitor.history.isMuted(alert, at: Date())
                                        Label(muted ? "Unmute chat" : "Mute chat for 30 min", systemImage: muted ? "bell" : "bell.slash")
                                            .font(.caption.weight(.medium))
                                    }.buttonStyle(.plain)
                                }
                            }.insetSurface()
                        }
                    }.padding(.vertical, 4)
                }
            }
        }.padding(.horizontal, 18).padding(.bottom, 10)
            .onAppear {
                monitor.history.prune(Date())
                monitor.markHistoryRead()
                monitor.viewingHistory = true
                if monitor.current != nil { monitor.dismiss() }
            }
            .onDisappear { monitor.viewingHistory = false }
    }
}
