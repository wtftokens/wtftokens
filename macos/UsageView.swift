import SwiftUI

struct UsageView: View {
    @ObservedObject var model: Model

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { model.explaining = false } label: {
                    Image(systemName: "chevron.left").font(.headline).frame(width: 24, height: 24)
                        .background(Ink.text.opacity(0.07), in: Circle())
                }.buttonStyle(.plain).accessibilityLabel("Back to overview")
                Text("Where did my usage go?").font(.title3.bold())
            }
            ChoiceBar(options: Period.allCases, selection: $model.period) { $0.rawValue }
            if let data = model.snapshot {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        if let alert = model.drop, alert.provider == model.provider, let time = alert.dropTime, model.period == .recent {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(alert.title).font(.headline)
                                Text("At \(time), we saw no matching work here. Check other devices or apps using this account. Records can also arrive late.")
                                    .font(.callout).foregroundStyle(Ink.muted)
                            }.insetSurface()
                        }
                        UsageSummary(data: data, period: model.period, provider: model.provider)
                        if data.work > 0 {
                            HStack {
                                Text("Chats on this Mac").font(.headline)
                                Spacer()
                                Text(compact(data.work) + " fresh tokens").font(.caption).foregroundStyle(Ink.muted)
                            }
                            ForEach(Array(data.chats.enumerated()), id: \.offset) { _, chat in
                                if chat.work > 0 {
                                    ChatRow(chat: chat, total: data.work, provider: model.provider)
                                        .id(chat.destination ?? String(chat.started))
                                    Divider()
                                }
                            }
                            Text("Shares count new input and replies on this Mac, including helpers. Reused text is excluded. Your plan may count this work differently.")
                                .font(.callout).foregroundStyle(Ink.muted)
                        }
                        if data.partial {
                            Label("Some records are incomplete. The breakdown may miss activity.", systemImage: "info.circle")
                                .font(.caption).foregroundStyle(Ink.muted)
                        }
                    }.padding(.vertical, 4)
                }.id(model.period)
            } else {
                Spacer()
                if model.failed {
                    Text("Couldn’t load local activity. Try refreshing.").foregroundStyle(Ink.muted)
                } else {
                    ProgressView("Checking local activity…").frame(maxWidth: .infinity)
                }
                Spacer()
            }
        }.padding(.horizontal, 18).padding(.bottom, 8)
    }
}

struct UsageSummary: View {
    let data: Snapshot
    let period: Period
    let provider: Provider

    private func left(_ r: Snapshot.Window.Reading) -> String {
        (100 - r.used).formatted(.number.precision(.fractionLength(0...2))) + "%"
    }

    private func clock(_ r: Snapshot.Window.Reading) -> String {
        let date = Date(timeIntervalSince1970: r.at)
        return date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .standard)
    }

    private var change: [Snapshot.Window.Reading]? {
        guard period == .recent, let pair = data.comparison, pair.count == 2 else { return nil }
        return pair
    }

    private var explanation: String {
        guard data.work > 0, let first = data.chats.first else {
            if let pair = change, pair[1].used > pair[0].used {
                return "No matching work was recorded on this Mac. Check other apps or devices using your account."
            }
            return "No work recorded on this Mac for this period. Try another time range."
        }
        let name = first.title ?? first.project ?? "Your busiest chat"
        let share = (Double(first.work) / Double(data.work)).formatted(.percent.precision(.fractionLength(0)))
        var text = "\(name) accounted for \(share) of the work recorded on this Mac."
        if first.helpers > first.work / 2 { text += " Helpers did most of that work." }
        return text
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let pair = change {
                Text(pair[1].minutes == 300 ? "5-HOUR ALLOWANCE" : "WEEKLY ALLOWANCE")
                    .font(.system(size: 10, weight: .semibold)).tracking(1.1)
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(left(pair[0])).foregroundStyle(.white.opacity(0.72))
                    Image(systemName: "arrow.right").font(.headline).accessibilityLabel("to")
                    Text(left(pair[1]))
                    Text("left").font(.callout)
                }.font(.system(size: 26, weight: .semibold, design: .rounded))
                Text(clock(pair[0]) + " – " + clock(pair[1])).font(.caption).foregroundStyle(.white.opacity(0.8))
            } else {
                Text(period == .recent ? "LAST HOUR" : period.rawValue.uppercased())
                    .font(.system(size: 10, weight: .semibold)).tracking(1.1)
                let count = data.chats.filter { $0.work > 0 }.count
                Text(count == 1 ? "1 chat" : "\(count) chats").font(.system(size: 26, weight: .semibold, design: .rounded))
                if period == .recent {
                    Text(provider == .claude && ClaudeQuota.live.state != .connected
                         ? "Local activity only. Connect Claude Code to compare allowance readings."
                         : "Local activity only. Waiting for two recent readings from the same reset period.")
                        .font(.caption).foregroundStyle(.white.opacity(0.8))
                }
            }
            Divider().overlay(.white.opacity(0.3))
            Text(explanation).font(.callout.weight(.medium)).lineSpacing(2)
        }.fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).foregroundStyle(.white).background(AllowanceSurface())
    }
}
