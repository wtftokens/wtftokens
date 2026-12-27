import SwiftUI

struct UsageView: View {
    @ObservedObject var model: Model
    private var weekly: Bool { model.period == .week }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Button { model.explaining = false } label: {
                    Image(systemName: "chevron.left").font(.headline).frame(width: 24, height: 24)
                        .background(Ink.text.opacity(0.07), in: Circle())
                }.buttonStyle(.plain).accessibilityLabel("Back to overview")
                Text(weekly ? "Weekly comparison" : "Usage by chat").font(.title3.bold())
                Spacer()
                if !weekly {
                    Picker("Time range", selection: $model.period) {
                        ForEach([Period.recent, .today, .yesterday, .all], id: \.self) { period in
                            Text(period.rawValue).tag(period)
                        }
                    }.labelsHidden().fixedSize()
                }
            }
            if let data = model.snapshot {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
                        BudgetSummary(model: model, data: data)
                        if let alert = model.drop, alert.provider == model.provider, let time = alert.dropTime, model.period == .recent {
                            VStack(alignment: .leading, spacing: 6) {
                                Text(alert.title).font(.headline)
                                Text("At \(time), we saw no matching work here. Check other devices or apps using this account. Records can also arrive late.")
                                    .font(.callout).foregroundStyle(Ink.muted)
                            }.insetSurface()
                        }
                        if weekly, let week = data.weekly {
                            WeeklySummary(data: data, week: week)
                        } else {
                            UsageSummary(data: data, period: model.period, provider: model.provider)
                        }
                        if data.work > 0 {
                            HStack {
                                Text(weekly ? "Chats this week" : "Chats on this Mac").font(.headline)
                                Spacer()
                                if !weekly {
                                    Text(compact(data.work) + " fresh tokens").font(.caption).foregroundStyle(Ink.muted)
                                }
                            }
                            ForEach(Array(data.chats.enumerated()), id: \.offset) { _, chat in
                                if chat.work > 0 {
                                    ChatRow(model: model, chat: chat, total: data.work, provider: model.provider)
                                        .id(chat.destination ?? String(chat.started))
                                    Divider()
                                }
                            }
                        }
                        if !weekly || data.weekly == nil {
                            if data.partial {
                                Label("Some records are missing.", systemImage: "info.circle")
                                    .font(.caption).foregroundStyle(Ink.muted)
                            }
                            if data.work > 0 {
                                Text("Chat shares exclude reused text and may differ from your plan usage.")
                                    .font(.caption).foregroundStyle(Ink.muted)
                            }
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
        return date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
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

private struct WeeklySummary: View {
    let data: Snapshot
    let week: Snapshot.Weekly
    @State private var expanded = false

    private func line(_ label: String, _ amount: Int) -> some View {
        VStack(spacing: 5) {
            HStack {
                Text(label)
                Spacer()
                Text(compact(amount)).bold().monospacedDigit()
            }
            GeometryReader { box in
                let fraction = CGFloat(amount) / CGFloat(max(1, data.work, week.previous))
                Capsule().fill(.white.opacity(0.18)).overlay(alignment: .leading) {
                    Capsule().fill(.white).frame(width: box.size.width * fraction)
                }
            }.frame(height: 5)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            Text("NEW TOKENS ON THIS MAC").font(.system(size: 10, weight: .semibold)).tracking(1)
            Text(week.headline).font(.system(size: 23, weight: .semibold, design: .rounded))
            line("Last 7 days", data.work)
            line("7 days before", week.previous)
            Text(week.detail).fontWeight(.medium)
            if data.partial {
                Label("Some records are missing.", systemImage: "info.circle").font(.caption)
            }
            Button { expanded.toggle() } label: {
                HStack {
                    Text("How we count").font(.caption.weight(.medium))
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption)
                }.foregroundStyle(.white.opacity(0.8)).contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded {
                if data.helpers > 0 || week.previous_helpers > 0 {
                    Text("Helpers used " + compact(data.helpers) + " tokens, previously " + compact(week.previous_helpers) + ".")
                }
                Text("New input and replies on this Mac, excluding reused text. Your plan may count usage differently.")
                    .font(.caption).foregroundStyle(.white.opacity(0.8))
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(16).foregroundStyle(.white).background(AllowanceSurface())
    }
}
