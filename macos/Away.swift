import SwiftUI

struct AwayFrame: Decodable {
    struct Work: Decodable {
        let root, thread: Int
        let at: Double
        let tokens: UInt64
        let reason, title: String?
    }
    let sampled: Double
    let codex, claude: [Work]?
}

struct AwayMode {
    struct Key: Hashable {
        let provider: Provider
        let label: Int
    }
    struct Finding {
        let provider: Provider
        let reason: String
        let tokens: UInt64
        let helper: Bool
        var title: String?
    }
    struct Report {
        let start: Double
        var chats = Set<Key>()
        var flagged = Set<Key>()
        var findings = [Finding]()
        var interrupted = false
        var end: Double?
    }

    private var pending = [Key: AwayFrame.Work]()
    private var lastPoll: Double?
    private(set) var current: Report?
    private(set) var latest: Report?
    private(set) var unread = false
    private(set) var unavailable = false

    static func idleSeconds() -> Double? {
        // Ask for elapsed time only. Never install an event tap or read input.
        guard let any = CGEventType(rawValue: UInt32.max) else { return nil }
        let idle = CGEventSource.secondsSinceLastEventType(.hidSystemState, eventType: any)
        return idle.isFinite && idle >= 0 && idle <= ProcessInfo.processInfo.systemUptime + 60 ? idle : nil
    }

    mutating func finish(gap: Bool) {
        if var report = current, !report.chats.isEmpty {
            report.interrupted = gap
            report.end = lastPoll
            latest = report
            unread = !report.flagged.isEmpty
        }
        pending.removeAll()
        current = nil
        lastPoll = nil
    }

    mutating func markRead() { unread = false }

    mutating func clearReport() {
        latest = nil
        markRead()
    }

    mutating func prune(_ now: Double) {
        if let end = latest?.end, now - end >= 86400 { clearReport() }
    }

    mutating func hideNames() {
        if let indices = latest?.findings.indices {
            for i in indices { latest?.findings[i].title = nil }
        }
        if let indices = current?.findings.indices {
            for i in indices { current?.findings[i].title = nil }
        }
        pending.removeAll()
    }

    mutating func observe(_ frame: AwayFrame, now: Double, idle: Double?) {
        unavailable = idle == nil
        prune(now)
        guard let idle, idle.isFinite, idle >= 0, (0...20).contains(now - frame.sampled) else {
            finish(gap: true)
            return
        }
        if let previous = lastPoll, !(0...20).contains(now - previous) {
            finish(gap: true)
        }
        guard idle >= 600 else { finish(gap: false); return }
        if current == nil { current = Report(start: max(now - idle + 600, frame.sampled)) }
        lastPoll = now
        guard var report = current else { return }
        var next = [Key: AwayFrame.Work]()
        if frame.codex == nil && frame.claude == nil { finish(gap: true); return }
        for provider in Provider.allCases {
            let rows = provider == .codex ? frame.codex : frame.claude
            for row in rows ?? [] where row.at >= report.start && (0...60).contains(now - row.at) {
                let root = Key(provider: provider, label: row.root)
                let thread = Key(provider: provider, label: row.thread)
                report.chats.insert(root)
                guard let reason = row.reason, ["retry", "unusual", "runaway", "sustained"].contains(reason),
                      !report.flagged.contains(root) else { continue }
                // Duplicate five-second polls never confirm an intervention.
                guard let first = pending[thread], first.root == row.root, first.reason == reason,
                      row.at >= first.at else { next[thread] = row; continue }
                guard row.at - first.at >= 30 else { next[thread] = first; continue }
                report.flagged.insert(root)
                report.findings.insert(Finding(provider: provider, reason: reason, tokens: row.tokens,
                    helper: row.thread != row.root, title: row.title), at: 0)
                report.findings = Array(report.findings.prefix(5))
            }
        }
        pending = next
        current = report
    }
}

struct AwaySummary: View {
    let report: AwayMode.Report

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Label("While you were away", systemImage: "moon").font(.headline)
            Text(Date(timeIntervalSince1970: report.start).formatted(date: .abbreviated, time: .shortened)
                 + (report.interrupted ? " · Partial check" : "")).font(.caption).foregroundStyle(Ink.muted)
            Text("\(report.chats.count) \(report.chats.count == 1 ? "chat" : "chats") active · \(report.flagged.count) flagged")
            Text("Test only. Nothing was paused.").font(.callout).foregroundStyle(Ink.muted)
            ForEach(Array(report.findings.enumerated()), id: \.offset) { _, finding in
                Divider()
                Text(finding.title ?? finding.provider.rawValue + " chat").fontWeight(.medium).lineLimit(1)
                let why = finding.reason == "retry" ? "Repeated failures" : "Sustained high use"
                let amount = finding.tokens.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
                Text("\(finding.provider.rawValue)\(finding.helper ? " helper" : "") · \(why) · \(amount) in 5 min")
                    .font(.caption).foregroundStyle(Ink.muted)
            }
            if report.flagged.count > report.findings.count {
                Text("Showing the latest five.").font(.caption)
            }
        }.frame(maxWidth: .infinity, alignment: .leading).insetSurface()
    }
}
