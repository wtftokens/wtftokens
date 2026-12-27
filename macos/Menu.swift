import AppKit
import ServiceManagement
import SwiftUI

enum Period: String, CaseIterable {
    case recent = "Recent", today = "Today", yesterday = "Yesterday", all = "All time", week = "7 days"

    func bounds(at now: Date, calendar: Calendar = .current) -> (Int, Int) {
        let start = calendar.startOfDay(for: now)
        let prior = calendar.date(byAdding: .day, value: -1, to: start)!
        switch self {
        case .week:
            let end = Int(now.timeIntervalSince1970) + 1
            return (end - 7 * 86400, end)
        case .recent: return (Int(now.timeIntervalSince1970) - 3599, Int(now.timeIntervalSince1970) + 1)
        case .today: return (Int(start.timeIntervalSince1970), Int(now.timeIntervalSince1970) + 1)
        case .yesterday: return (Int(prior.timeIntervalSince1970), Int(start.timeIntervalSince1970))
        case .all: return (0, Int(now.timeIntervalSince1970) + 1)
        }
    }
}

struct Snapshot: Decodable {
    var budgets: [BudgetReading?]? = nil
    struct Window: Decodable {
        struct Reading: Decodable {
            let minutes: Int
            let used: Double
            let reset, at: TimeInterval
        }
        let reading: Reading
        let expired: Bool
    }
    struct Forecast: Decodable {
        let daily_budget, daily_rate, runs_out: Double?
    }
    var comparison: [Window.Reading]? = nil
    let forecast: Forecast?
    struct Weekly: Decodable {
        let previous, previous_helpers: Int
        let headline, detail: String
    }
    var weekly: Weekly? = nil
    struct Chat: Decodable {
        var previous_work: Int? = nil
        var destination: String? = nil
        var title: String? = nil
        let project: String?
        let started: TimeInterval
        let work, reused, helpers: Int
        let active: Bool
        let retries, peak: Int
        let peak_at: TimeInterval
        let helper_peak: Bool
    }
    struct Alert: Decodable {
        var title: String? = nil
        let project: String?
        let started: TimeInterval
        let helper: Bool
        let issue: String
        var advice: String {
            switch issue {
            case "retry": return "The same command keeps failing. Pause the chat and check the error."
            case "runaway": return "Heavy use has continued for several minutes. Check that the chat is making progress."
            case "cache": return "Codex is reusing less text. Avoid resending long instructions if you can."
            default: return "At least 50,000 fresh tokens in five minutes. Pause the chat if this was unexpected."
            }
        }
    }
    let windows: [Window]
    let chats: [Chat]
    let alerts: [Alert]
    let active: Int
    let partial: Bool
    var work: Int { chats.reduce(0) { $0 + $1.work } }
    var reused: Int { chats.reduce(0) { $0 + $1.reused } }
    var helpers: Int { chats.reduce(0) { $0 + $1.helpers } }
}

func readSnapshot(_ period: Period, provider: Provider, plans: [ChatBudget] = []) throws -> Snapshot {
    let (from, to) = period.bounds(at: Date())
    let process = Process()
    process.executableURL = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("engine")
    process.arguments = ["menu", String(from), String(to)] + (UserDefaults.standard.bool(forKey: "hideTitles") ? [] : ["--titles"])
    process.arguments?.append("--chat-links")
    if period == .recent { process.arguments?.append("--recent") }
    if provider == .claude {
        process.arguments?.append("--claude")
        if let file = ClaudeQuota.live.input() {
            process.standardInput = file
            process.arguments?.append("--quota-input")
        }
    }
    let input = Pipe()
    var payload = Data()
    if !plans.isEmpty {
        payload = try JSONEncoder().encode(plans)
        payload.append(10)
        if let quota = process.standardInput as? FileHandle {
            payload.append(try quota.read(upToCount: 131072) ?? Data())
        }
        process.arguments?.append("--budget-input")
        process.standardInput = input
    }
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try process.run()
    if !plans.isEmpty {
        defer { try? input.fileHandleForWriting.close() }
        try input.fileHandleForWriting.write(contentsOf: payload)
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
    return try JSONDecoder().decode(Snapshot.self, from: data)
}

@MainActor final class Model: ObservableObject {
    @Published var provider = Provider.initial { didSet { if provider != oldValue { readings = [:] } } }
    @Published var inbox = false
    @Published var drop: BarNotice?
    @Published var explaining = false {
        didSet {
            guard explaining != oldValue else { return }
            if explaining { reviewing = false } else { drop = nil }
            period = explaining ? .recent : .today
        }
    }
    @Published var feedback = false
    @Published var settings = false
    @Published var focusedAlert: BarNotice?
    @Published var reviewing = false {
        didSet { if !reviewing { focusedAlert = nil } }
    }
    @Published var period = Period.today
    @Published var snapshot: Snapshot?
    @Published var busy = false
    @Published var failed = false

    @Published private var budgets = [Provider: [ChatBudget]]()
    var plans: [ChatBudget] { budgets[provider] ?? [] }
    @Published private(set) var readings = [String: BudgetReading]()

    private var gates = [Provider: BudgetGate]()
    private var checking = Set<Provider>()

    private var budgetDefaults: UserDefaults?
    var hasBudgets: Bool { budgets.values.contains { !$0.isEmpty } }

    func restoreBudgets(from defaults: UserDefaults) {
        budgetDefaults = defaults
        let now = Int(Date().timeIntervalSince1970)
        for source in Provider.allCases {
            budgets[source] = gates[source, default: BudgetGate()].restore(source, from: defaults, now: now)
        }
    }

    @Published var reminderError = false

    private func saveBudgets(_ source: Provider, reached: ChatBudget? = nil, rapid: Bool = false) {
        guard let budgetDefaults else { return }
        gates[source, default: BudgetGate()].save(budgets[source] ?? [], for: source, in: budgetDefaults)
        #if !PREVIEW
        do { try Reminders.local(source).sync(budgets[source] ?? [], reached: reached, rapid: rapid) }
        catch { reminderError = true }
        #endif
    }

    func expireBudgets(at now: Int) {
        for source in Provider.allCases {
            for plan in budgets[source] ?? [] where plan.reset <= now {
                removeBudget(plan.id, from: source)
            }
        }
    }

    func watching(_ source: Provider) -> Bool {
        let options = BarMonitor.shared.options
        let gate = gates[source] ?? BudgetGate()
        return ((options.bursts && (source == .codex || options.claude)) || Reminders.local(source).enabled)
            && budgets[source]?.contains(where: gate.pending) == true
    }

    func check(_ result: Snapshot, _ source: Provider, _ requested: [ChatBudget]) {
        guard let values = result.budgets, values.count == requested.count,
              budgets[source] == requested else { return }
        let monitor = BarMonitor.shared
        let names = !UserDefaults.standard.bool(forKey: "hideTitles")
        let now = Int(Date().timeIntervalSince1970)
        for (plan, value) in zip(requested, values) {
            if plan.reset <= now {
                removeBudget(plan.id, from: source)
                continue
            }
            guard gates[source, default: BudgetGate()].pending(plan) else { continue }
            let title = result.chats.first { $0.destination == plan.id }?.title
            let notice = gates[source, default: BudgetGate()].accept(plan, value, provider: source,
                    title: title, options: monitor.options, names: names)
            if !gates[source, default: BudgetGate()].pending(plan) {
                saveBudgets(source, reached: plan, rapid: value?.rapid == true)
            }
            if let notice { monitor.enqueue(notice) }
        }
    }

    func pollBudgets(excluding visible: Provider?) {
        for source in Provider.allCases where source != visible && watching(source) {
            guard checking.insert(source).inserted else { continue }
            let requested = budgets[source] ?? []
            Task {
                defer { checking.remove(source) }
                if let result = await Task.detached(priority: .utility, operation: {
                    try? readSnapshot(.week, provider: source, plans: requested)
                }).value {
                    check(result, source, requested)
                }
            }
        }
    }

    var weeklyReset: Int? {
        guard let window = snapshot?.windows.first(where: { $0.reading.minutes == 10080 && !$0.expired }),
              window.reading.reset > Date().timeIntervalSince1970 else { return nil }
        return Int(window.reading.reset)
    }

    func setBudget(_ chat: Snapshot.Chat, limit: Int) {
        guard let reset = weeklyReset, let id = chat.destination, UUID(uuidString: id) != nil, (1...100).contains(limit),
              plans.count < 32, !plans.contains(where: { $0.id == id }) else { return }
        budgets[provider, default: []].append(ChatBudget(id: id, start: Int(Date().timeIntervalSince1970 * 1000),
                                                         limit: limit, reset: reset, started: chat.started))
        saveBudgets(provider)
        refresh()
    }

    #if PREVIEW
    func previewBudget(_ chat: Snapshot.Chat) {
        guard let id = chat.destination else { return }
        let now = Int(Date().timeIntervalSince1970 * 1000)
        budgets[provider] = [.init(id: id, start: now - 3600000, limit: 20, reset: now / 1000 + 3600, started: chat.started)]
        readings[id] = .init(used: 12, shared: 3, crossed: nil, partial: false, ended: false, updated: now / 1000)
    }
    #endif

    func removeBudget(_ id: String) { removeBudget(id, from: provider) }

    private func removeBudget(_ id: String, from source: Provider) {
        guard let plan = budgets[source]?.first(where: { $0.id == id }) else { return }
        gates[source]?.remove(plan)
        budgets[source]?.removeAll { $0.id == id }
        if provider == source { readings[id] = nil }
        saveBudgets(source)
    }

    func openUsage(_ range: Period) {
        explaining = true
        period = range
    }

    func refresh() {
        guard !busy else { return }
        expireBudgets(at: Int(Date().timeIntervalSince1970))
        busy = true
        let selected = period
        let source = provider
        let requested = plans
        Task {
            let result = await Task.detached(priority: .utility) { try? readSnapshot(selected, provider: source, plans: requested) }.value
            busy = false
            guard period == selected && provider == source && requested == plans else { refresh(); return }
            if let result { check(result, source, requested) }
            readings = [:]
            if let values = result?.budgets, values.count == requested.count {
                for (plan, value) in zip(requested, values) where plans.contains(plan) { readings[plan.id] = value }
            }
            failed = result == nil
            snapshot = result
        }
    }
}

func compact(_ count: Int) -> String {
    count.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)).locale(Locale(identifier: "en_US")))
}
private func moment(_ seconds: TimeInterval) -> String {
    Date(timeIntervalSince1970: seconds).formatted(.dateTime.month(.abbreviated).day().hour().minute())
}

struct Allowance: View {
    let snapshot: Snapshot
    var claude = false
    var body: some View {
        let week = snapshot.windows.first { $0.reading.minutes == 10080 && !$0.expired }?.reading
        VStack(alignment: .leading, spacing: 11) {
            HStack {
                Text("WEEKLY ALLOWANCE").font(.system(size: 10, weight: .semibold)).tracking(1.3)
                Spacer()
                if let week, week.used >= 90 { Label("Low", systemImage: "exclamationmark.triangle.fill").font(.caption.bold()) }
            }
            if let week {
                let remaining = min(100, max(0, 100 - week.used))
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text(remaining.formatted(.number.precision(.fractionLength(0...1))) + "%")
                        .font(.system(size: 40, weight: .semibold, design: .rounded))
                    Text("left").foregroundStyle(.white.opacity(0.8))
                    Spacer()
                    Text("Resets " + moment(week.reset)).font(.caption)
                }
                GeometryReader { g in
                    Capsule().fill(.white.opacity(0.16)).overlay(alignment: .leading) {
                        Capsule().fill(Ink.silver)
                            .frame(width: g.size.width * remaining / 100)
                    }
                }.frame(height: 6)
                Pace(forecast: snapshot.forecast, reading: week)
            } else {
                Text(claude ? "Waiting for a new weekly reading." : "Waiting for Codex to report a new limit.").font(.callout)
            }
            if claude || snapshot.windows.contains(where: { $0.reading.minutes == 300 && !$0.expired }) { shortWindow(week?.at) }
        }
        .foregroundStyle(.white).padding(16)
        .background(AllowanceSurface())
    }

    @ViewBuilder private func shortWindow(_ weeklyTime: TimeInterval?) -> some View {
        Divider().overlay(.white.opacity(0.25))
        if let short = snapshot.windows.first(where: { $0.reading.minutes == 300 && !$0.expired })?.reading {
            HStack {
                let left = (100.0 - short.used).formatted(.number.precision(.fractionLength(0...1)))
                Text("5 hours · " + left + "% left").bold()
                Spacer()
                Text("Resets " + moment(short.reset)).font(.caption)
            }
            if short.at != weeklyTime && Date().timeIntervalSince1970 - short.at > 120 {
                Text("Last reported " + moment(short.at)).font(.caption)
            }
        } else {
            Text("Waiting for a new 5-hour reading.").font(.callout)
        }
    }
}

struct ChatRow: View {
    @ObservedObject var model: Model
    let chat: Snapshot.Chat
    let total: Int
    let provider: Provider
    @State private var linkFailed = false
    @State private var opening = false
    @State private var expanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 10) {
                    Image(systemName: expanded ? "chevron.down" : "chevron.right")
                        .font(.caption.bold()).foregroundStyle(Ink.muted).frame(width: 10)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(chat.title ?? chat.project ?? "Chat").fontWeight(.medium).lineLimit(expanded ? nil : 2).fixedSize(horizontal: false, vertical: true)
                        if expanded || chat.active || (chat.title == nil && chat.project == nil) {
                            Text(expanded || !chat.active ? "Started " + moment(chat.started) : "Active now")
                                .font(.caption).foregroundStyle(Ink.muted)
                        }
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(compact(chat.work)).fontWeight(.semibold).monospacedDigit()
                        if total > 0 {
                            Text((Double(chat.work) / Double(total)).formatted(.percent.precision(.fractionLength(0))))
                                .font(.caption).foregroundStyle(Ink.muted)
                        }
                    }
                }.contentShape(Rectangle())
            }.buttonStyle(.plain)
            GeometryReader { g in
                Capsule().fill(Ink.text.opacity(0.08)).overlay(alignment: .leading) {
                    Capsule().fill(Ink.text.gradient).frame(width: g.size.width * CGFloat(chat.work) / CGFloat(max(1, total)))
                }
            }.frame(height: 4)
            if expanded {
                VStack(spacing: 5) {
                    if let previous = chat.previous_work {
                        LabeledContent("Previous 7 days", value: previous == 0 ? "None recorded" : previous.formatted())
                    }
                    if chat.title != nil, let project = chat.project { LabeledContent("Project", value: project) }
                    LabeledContent("Main chat", value: (chat.work - chat.helpers).formatted())
                    LabeledContent("Helpers", value: chat.helpers.formatted())
                    Divider()
                    LabeledContent("Reused text, counted separately", value: chat.reused.formatted())
                    if let id = chat.destination {
                        Divider()
                        BudgetControl(model: model, chat: chat, id: id)
                        Divider()
                        Button {
                            opening = true
                            Task {
                                linkFailed = !(await ChatLink.open(provider, id: id))
                                opening = false
                            }
                        } label: {
                            Label(opening ? "Opening…" : "Open chat", systemImage: "arrow.up.right")
                        }.disabled(opening)
                        if linkFailed { Text("Couldn’t open the chat. Check its original app or terminal.").font(.caption) }
                    }
                }.font(.callout).padding(10).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 9))
            }
        }.padding(.vertical, 4)
    }
}

struct Advice: View {
    let alert: Snapshot.Alert
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label("Check now · " + (alert.title ?? alert.project ?? "Chat"), systemImage: "exclamationmark.triangle.fill")
                .fontWeight(.semibold).lineLimit(1)
            Text((alert.helper ? "Helper · " : "") + "Chat started " + moment(alert.started)).font(.caption)
            Text(alert.advice).fixedSize(horizontal: false, vertical: true)
        }.frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(.white).padding(12).background(Ink.graphite, in: RoundedRectangle(cornerRadius: 12))
    }
}

struct Pace: View {
    let forecast: Snapshot.Forecast?
    let reading: Snapshot.Window.Reading
    @State private var expanded = false

    private var summary: String {
        if reading.used >= 100 { return "Weekly limit reached" }
        if let end = forecast?.runs_out { return "May run out " + moment(end) }
        if forecast?.daily_rate != nil { return "On track until reset" }
        if let budget = forecast?.daily_budget { return "Daily guide · " + percent(budget) + " per day" }
        return "Waiting for a forecast"
    }

    var body: some View {
        let stale = Date().timeIntervalSince1970 - reading.at > 120
        VStack(alignment: .leading, spacing: 6) {
            Button { expanded.toggle() } label: {
                HStack(spacing: 6) {
                    if forecast?.runs_out != nil {
                        Image(systemName: "exclamationmark.triangle.fill")
                    }
                    Text(summary).fontWeight(.medium)
                    Spacer(minLength: 0)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption)
                }.contentShape(Rectangle())
            }.buttonStyle(.plain).accessibilityValue(expanded ? "Expanded" : "Collapsed")
            if expanded && reading.used < 100 {
                if let rate = forecast?.daily_rate {
                    Text("Daily average · " + percent(rate))
                    if let budget = forecast?.daily_budget {
                        Text("To last until reset, aim for " + percent(budget) + " a day.")
                    }
                } else {
                    Text("A forecast needs at least a day of readings and a change in usage.")
                }
            }
            if expanded || stale {
                Text("Last reported " + moment(reading.at)).font(.caption).foregroundStyle(.white.opacity(0.8))
            }
        }.font(.callout).fixedSize(horizontal: false, vertical: true)
    }

    func percent(_ value: Double) -> String {
        value < 0.1 ? "under 0.1%" : value.formatted(.number.precision(.fractionLength(0...1))) + "%"
    }
}

struct Review: View {
    let provider: Provider
    let data: Snapshot

    var body: some View {
        let retries = data.chats.filter { $0.retries > 0 }
        let settings = BarMonitor.shared.options
        let limit = settings.bursts && (provider == .codex || settings.claude) ? settings.tokens : 50000
        let busy = data.chats.filter { $0.peak >= limit }.sorted { $0.peak > $1.peak }
        VStack(alignment: .leading, spacing: 13) {
            if provider == .codex {
            Label(retries.isEmpty ? "No repeated failures found" : "Repeated failures",
                  systemImage: retries.isEmpty ? "checkmark.circle" : "arrow.triangle.2.circlepath")
                .font(.headline)
            if !retries.isEmpty {
                Text("The same action failed at least three times in two minutes. Check the error before asking Codex to try again.")
                ForEach(Array(retries.enumerated()), id: \.offset) { _, chat in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(chat.title ?? chat.project ?? "Chat").fontWeight(.semibold)
                        Text("Started " + moment(chat.started) + " · " + String(chat.retries) + (chat.retries == 1 ? " retry loop" : " retry loops")).font(.callout)
                    }
                }
            }
            Divider()
            }
            Label("Busy moments", systemImage: "waveform.path.ecg").font(.headline)
            if busy.isEmpty {
                Text("No chat or helper used \(compact(limit)) fresh tokens in five minutes in the available records.")
            } else {
                Text("These chats or helpers used at least \(compact(limit)) fresh tokens in five minutes. A big task can explain a spike. Check for work that was done twice.")
                ForEach(Array(busy.enumerated()), id: \.offset) { _, chat in
                    VStack(alignment: .leading, spacing: 5) {
                        HStack {
                            Text(chat.title ?? chat.project ?? "Chat").fontWeight(.semibold).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Text(compact(chat.peak) + " tokens").monospacedDigit().fontWeight(.semibold)
                        }
                        Text((chat.helper_peak ? "Helper" : "Main chat") + " · Peak ended " + moment(chat.peak_at))
                        Text("Chat started " + moment(chat.started)).font(.caption).foregroundStyle(Ink.muted)
                    }.insetSurface()
                }
            }
            if data.partial {
                Text("Some activity is missing from the records.").font(.caption).foregroundStyle(Ink.muted)
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
}

struct Breakdown: View {
    @ObservedObject var model: Model
    let data: Snapshot

    private var reviewTitle: String {
        model.provider == .codex ? "Spikes and retries" : "Usage spikes"
    }

    private func destination(_ title: String, icon: String, note: String? = nil,
                             action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Image(systemName: icon).frame(width: 20)
                Text(title).fontWeight(.medium)
                Spacer()
                if let note { Text(note).font(.caption.weight(.medium)).foregroundStyle(Ink.muted) }
                Image(systemName: "chevron.right").font(.caption).foregroundStyle(Ink.muted)
            }.padding(.vertical, 14).padding(.horizontal, 4).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.reviewing {
                    Button { model.reviewing = false } label: {
                        Label("Overview", systemImage: "chevron.left")
                    }.buttonStyle(.plain).foregroundStyle(Ink.muted)
                    if let alert = model.focusedAlert, alert.provider == model.provider {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(alert.title).font(.headline)
                            Text(alert.summary ?? "").font(.callout)
                            Text(alert.provider == .claude
                                 ? "Couldn’t open this chat in Claude Desktop. If it’s running, check its original terminal."
                                 : "Couldn’t open this chat in Codex. Check the desktop app.")
                                .font(.caption).foregroundStyle(Ink.muted)
                        }.frame(maxWidth: .infinity, alignment: .leading).insetSurface()
                    }
                    Text(reviewTitle).font(.title3.bold())
                    ForEach(Array(data.alerts.enumerated()), id: \.offset) { _, alert in
                        Advice(alert: alert)
                    }
                } else {
                    if model.provider == .claude && !data.windows.contains(where: { !$0.expired }) {
                        ClaudeConnection(model: model).insetSurface()
                    } else {
                        Allowance(snapshot: data, claude: model.provider == .claude)
                    }
                    VStack(spacing: 0) {
                        destination("Usage by chat", icon: "bubble.left.and.bubble.right",
                                    note: model.provider == .codex && data.active > 0 ? "\(data.active) active" : nil) {
                            model.openUsage(.recent)
                        }
                        Divider().padding(.leading, 30)
                        destination("Weekly comparison", icon: "chart.bar") { model.openUsage(.week) }
                        Divider().padding(.leading, 30)
                        destination(reviewTitle, icon: data.alerts.isEmpty ? "magnifyingglass" : "exclamationmark.triangle.fill",
                                    note: data.alerts.isEmpty ? nil : "Check now") { model.reviewing = true }
                    }
                }
                if model.reviewing {
                    ChoiceBar(options: [Period.today, .yesterday, .all], selection: $model.period) { $0.rawValue }.disabled(model.busy)
                    Review(provider: model.provider, data: data)
                }
            }.padding(.horizontal, 18).padding(.bottom, 16)
        }
    }
}

struct Panel: View {
    @ObservedObject private var monitor = BarMonitor.shared
    @ObservedObject var model: Model
    private var compactOverview: Bool {
        !model.settings && !model.feedback && !model.inbox && !model.explaining && !model.reviewing && monitor.current == nil
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(nsImage: Brand.menuIcon()).renderingMode(.template).resizable()
                    .frame(width: 18, height: 16).accessibilityHidden(true)
                    .foregroundStyle(Ink.inverse).frame(width: 26, height: 26)
                    .background(Ink.text.gradient, in: RoundedRectangle(cornerRadius: 8))
                Text("wtftokens").font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                if model.inbox {
                    Button("Done") { model.inbox = false }.buttonStyle(.plain).fontWeight(.semibold)
                } else if !model.feedback {
                if !model.settings {
                    Button { model.inbox = true } label: {
                        Image(systemName: monitor.unread > 0 ? "bell.badge.fill" : "bell")
                            .frame(width: 23, height: 24)
                    }.buttonStyle(.plain).accessibilityLabel("Recent alerts").help("Recent alerts")
                }
                Button { model.settings.toggle() } label: {
                    if model.settings { Text("Done").fontWeight(.medium) }
                    else { Label("Settings", systemImage: "gearshape").font(.callout.weight(.medium)).fixedSize()
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Ink.text.opacity(0.075), in: Capsule()) }
                }.buttonStyle(.plain).accessibilityLabel(model.settings ? "Done" : "Settings")
                }
            }.padding(.horizontal, 16).padding(.vertical, 14)
            if let notice = monitor.current, !model.inbox {
                AlertBar(notice: notice, open: { monitor.open?(notice) }, dismiss: { monitor.dismiss() })
                    .padding(.horizontal, 14).padding(.bottom, 10)
            }
            if !model.settings && !model.feedback && !model.inbox {
                ChoiceBar(options: Provider.allCases, selection: $model.provider) { $0.rawValue }
                    .padding(.horizontal, 18).padding(.bottom, 12)
            }
            if model.inbox { HistoryPanel(model: model) }
            else if model.feedback { Feedback(model: model) }
            else if model.settings { SettingsPanel(model: model) }
            else if model.explaining { UsageView(model: model) }
            else if let data = model.snapshot {
                Breakdown(model: model, data: data).id(model.reviewing)
            } else {
                Spacer()
                if model.failed {
                    Label("No " + model.provider.rawValue + " history found", systemImage: "folder.badge.questionmark").font(.headline)
                    Text(model.provider == .claude ? "Start a chat in Claude Code on this Mac, then refresh. Regular Claude web chats aren’t available here." : "Open Codex and start a chat, then refresh.").foregroundStyle(Ink.muted).multilineTextAlignment(.center).padding(18)
                    Button("Try again") { model.refresh() }
                } else {
                    ProgressView("Reading local usage…")
                }
                Spacer()
            }
            Divider()
            HStack(spacing: 14) {
                Label("On this Mac", systemImage: "lock").foregroundStyle(Ink.muted)
                Spacer()
                if !model.settings && !model.feedback && !model.inbox {
                    Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain).disabled(model.busy).help("Refresh usage").accessibilityLabel("Refresh usage")
                }
                Menu {
                    if !model.feedback && !model.inbox {
                        Button("Beta feedback") { NSApp.activate(); model.feedback = true }
                    }
                    Button("Quit wtftokens") { NSApp.terminate(nil) }
                } label: {
                    Image(systemName: "ellipsis").frame(width: 22, height: 18)
                }.menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .accessibilityLabel("More options").help("More options")
            }.font(.callout).padding(.horizontal, 18).padding(.vertical, 9)
        }.frame(width: 374, height: compactOverview ? 494 : 612)
        .background(Ink.page)
        .foregroundStyle(Ink.text)
        .tint(Ink.text)
        .grayscale(1)
        .onChange(of: model.provider) { _, provider in
            UserDefaults.standard.set(provider.rawValue, forKey: "selectedProvider")
            model.snapshot = nil
            model.failed = false
            model.refresh()
        }
        .onChange(of: model.period) { _, _ in model.snapshot = nil; model.refresh() }
    }
}

#if !PREVIEW
@main @MainActor final class App: NSObject, NSApplicationDelegate, NSPopoverDelegate {
    private var item: NSStatusItem!
    private let popover = NSPopover()
    private let model = Model()
    private var timer: Timer?
    private var welcome: NSWindow?
    private var outsideClicks: Any?
    private lazy var bar = BarWindow()
    private let monitor = BarMonitor.shared

    private func showWelcome() {
        let panel = NSWindow(contentViewController: NSHostingController(rootView:
            Welcome(found: FirstRun.hasSessionsFolder()) { [weak self] in
                guard let self else { return }
                self.welcome?.orderOut(nil)
                self.welcome = nil
                self.model.provider = Provider.initial
                self.toggle()
            }))
        panel.title = "Welcome to wtftokens"
        panel.styleMask = [.titled, .closable]
        panel.isReleasedWhenClosed = false
        panel.center()
        welcome = panel
        toggle()
    }

    static func main() {
        if CommandLine.arguments.dropFirst().first == "--budget-reminder" {
            guard CommandLine.arguments.count == 3, ["codex", "claude"].contains(CommandLine.arguments[2]),
                  let input = ClaudeQuota.inputData() else { return }
            let service = Reminders.local(CommandLine.arguments[2] == "codex" ? .codex : .claude)
            if let output = try? service.respond(input, now: Int(Date().timeIntervalSince1970)) {
                FileHandle.standardOutput.write(output)
            }
            return
        }
        if CommandLine.arguments.dropFirst().first == "--claude-line" {
            ClaudeQuota.live.run()
            return
        }
        if CommandLine.arguments.contains("--enable-login") {
            do {
                if SMAppService.mainApp.status != .enabled { try SMAppService.mainApp.register() }
                print("Login enabled", SMAppService.mainApp.status == .enabled)
            } catch { print("Registration failed", (error as NSError).code); exit(1) }
            return
        }
        if CommandLine.arguments.contains("--check") {
            do {
                print("Login enabled", SMAppService.mainApp.status == .enabled)
                print("Bar alerts enabled", UserDefaults.standard.data(forKey: "barOptions").flatMap { try? JSONDecoder().decode(AlertOptions.self, from: $0) }?.enabled == true)
                guard !Provider.detected.isEmpty else { exit(1) }
                for provider in Provider.detected {
                print(provider.rawValue)
                for period in Period.allCases {
                    let data = try readSnapshot(period, provider: provider)
                    print("Named chats",data.chats.filter { $0.title != nil }.count)
                    guard data.helpers <= data.work else { exit(1) }
                    print(period.rawValue, data.chats.count, "chats,", data.work, "fresh tokens")
                }
                }
                return
            } catch { exit(1) }
        }
        let app = NSApplication.shared
        let delegate = App()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        if FirstRun.onInstaller(Bundle.main.bundleURL) {
            NSApp.activate(ignoringOtherApps: true)
            let alert = NSAlert()
            alert.messageText = "Move wtftokens to Applications"
            alert.informativeText = "Drag wtftokens onto the Applications folder in the installer. Then open the copy in Applications."
            alert.addButton(withTitle: "Got it")
            alert.runModal()
            NSApp.terminate(nil)
            return
        }
        item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let button = item.button!
        button.image = Brand.menuIcon()
        button.toolTip = "wtftokens · Codex and Claude Code"
        button.target = self
        button.action = #selector(toggle)
        popover.behavior = .transient
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: Panel(model: model))
        monitor.badge = { [weak button] count in
            button?.image = Brand.menuIcon(unread: count > 0)
            button?.toolTip = count > 0 ? "wtftokens · Unread alerts" : "wtftokens · Codex and Claude Code"
        }
        monitor.present = { [weak self] notice in
            guard let self else { return }
            if notice?.preview == true && self.popover.isShown {
                self.popover.performClose(nil)
                return
            }
            if let notice, !self.popover.isShown, let button = self.item.button {
                self.bar.show(notice, below: button)
            } else { self.bar.hide() }
        }
        monitor.open = { [weak self] notice in
            guard let self else { return }
            if !self.model.inbox { self.monitor.dismiss() }
            self.model.inbox = false
            if notice.preview {
                self.model.settings = true
                if !self.popover.isShown { self.toggle() }
                return
            }
            Task { @MainActor in
                if let id = notice.destination {
                    if self.popover.isShown { self.popover.performClose(nil) }
                    if await ChatLink.open(notice.provider, id: id) { return }
                    if self.popover.isShown { return }
                }
                self.model.settings = false
                self.model.inbox = false
                self.model.explaining = notice.dropTime != nil || notice.budget
                if notice.dropTime != nil {
                    self.model.drop = notice
                    self.model.period = .recent
                }
                self.model.feedback = false
                self.model.provider = notice.provider
                if notice.review { self.model.period = .today }
                if !self.popover.isShown { self.toggle() }
                else { self.model.refresh() }
                self.model.reviewing = notice.review
                self.model.focusedAlert = notice.review ? notice : nil
            }
        }
        let setup = FirstRun.needsSetup(defaults: .standard, existingMonitor: FileManager.default.fileExists(atPath: Monitor.file.path),
                               loginEnabled: SMAppService.mainApp.status == .enabled)
        monitor.start()
        model.restoreBudgets(from: .standard)
        if model.hasBudgets { startTimer() }
        if setup {
            showWelcome()
        } else if !CommandLine.arguments.contains("--quiet") { toggle() }
    }

    @objc func toggle() {
        if let welcome {
            NSApp.activate(ignoringOtherApps: true)
            welcome.makeKeyAndOrderFront(nil)
            return
        }
        if popover.isShown { popover.performClose(nil); return }
        guard let button = item.button else { return }
        bar.hide()
        model.refresh()
        NSApp.activate()
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        guard popover.isShown else { return }
        popover.contentViewController?.view.window?.makeKey()
        outsideClicks = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            self?.popover.performClose(nil)
        }
        startTimer()
    }
    private func startTimer() {
        timer = timer ?? Timer.scheduledTimer(timeInterval: 30, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
    }
    @objc func refresh() {
        let visible = popover.isShown && !model.settings && !model.feedback && !model.inbox
        if visible { model.refresh() }
        else { model.expireBudgets(at: Int(Date().timeIntervalSince1970)) }
        model.pollBudgets(excluding: visible ? model.provider : nil)
        stopIdleTimer()
    }
    private func stopIdleTimer() {
        if !popover.isShown && !model.hasBudgets {
            timer?.invalidate()
            timer = nil
        }
    }
    func applicationDidResignActive(_ notification: Notification) {
        if popover.isShown { popover.performClose(nil) }
    }
    func popoverDidClose(_ notification: Notification) {
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        stopIdleTimer()
        model.snapshot = nil
        model.inbox = false
        model.explaining = false
        model.reviewing = false
        model.settings = false
        model.feedback = false
        if let current = monitor.current { monitor.present?(current) }
    }
    func applicationWillTerminate(_ notification: Notification) { monitor.stop() }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !popover.isShown { toggle() }
        return true
    }
}
#endif
