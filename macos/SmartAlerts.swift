import Foundation

struct ActivityFrame: Decodable, Equatable {
    struct Profile: Decodable, Equatable {
        let periods, days, high, median: Int

        func label(_ floor: Int) -> String {
            guard high > 0 else { return "Learning · 100K minimum" }
            let threshold = max(floor, high, 2 * median)
            return "About " + threshold.formatted(.number.notation(.compactName).precision(.significantDigits(1...3))) + " in 5 min"
        }
    }
    let codex, claude: Profile?
    let codexIdle, claudeIdle: Bool
}

// Require continuous, quiet monitoring. A saved allowance alone cannot tell
// whether this Mac was working while the monitor was asleep.
struct DropDetector {
    typealias Reading = Snapshot.Window.Reading
    private struct Track {
        var samples = [Reading]()
        var pending: Double?
        var poll: Double = 0
    }
    private var tracks = [Provider: [Int: Track]]()
    private var warned = [Provider: Double]()

    mutating func check(_ provider: Provider, rows: [Reading], idle: Bool, now: Double,
                        options: AlertOptions, limitAlert: Bool) -> BarNotice? {
        let claude = provider == .claude
        guard options.smartEnabled, options.dropsEnabled, options.bursts, !claude || options.claude,
              idle, !limitAlert, now >= (warned[provider] ?? -.infinity) + 3600 else {
            tracks[provider] = nil
            return nil
        }
        for minutes in [300, 10080] {
            let short = minutes == 300
            let level = claude ? (short ? options.claudeShort : options.claudeWeek)
                               : (short ? options.codexShort : options.codexWeek)
            var track = tracks[provider]?[minutes] ?? Track()
            tracks[provider]?[minutes] = nil
            guard level > 0, let r = rows.first(where: { $0.minutes == minutes }),
                  (0...100).contains(r.used), r.reset > now, r.reset <= r.at + Double(minutes * 60),
                  (0...900).contains(now - r.at) else { continue }
            if let last = track.samples.last,
               !(0...20).contains(now - track.poll) || r.at < last.at || r.used < last.used
                || abs(r.reset - track.samples[0].reset) > 60 || (r.at == last.at && r.used != last.used) {
                track = Track()
            }
            track.poll = now
            track.samples.removeAll { r.at - $0.at > 900 }
            if track.samples.last?.at != r.at {
                guard now - r.at <= 15 else { continue }
                if track.samples.last?.used == r.used { track.samples.removeLast() }
                track.samples.append(r)
            }
            let delta = r.used - track.samples[0].used
            if delta >= 5 {
                let since = track.pending ?? now
                track.pending = since
                if now - since >= 60 && now - r.at <= 120 {
                    warned[provider] = now
                    tracks[provider] = nil
                    let points = delta.formatted(.number.precision(.fractionLength(0...1)))
                    let time = Date(timeIntervalSince1970: r.at).formatted(date: .abbreviated, time: .shortened)
                    return BarNotice(provider: provider, title: (short ? "5-hour" : "Weekly") + " allowance fell \(points) points",
                                     detail: "No matching work on this Mac · Review usage", dropTime: time)
                }
            } else {
                track.pending = nil
            }
            tracks[provider, default: [:]][minutes] = track
        }
        return nil
    }
}
