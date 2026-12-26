import AppKit
import ServiceManagement
import SwiftUI

enum Period: String, CaseIterable {
    case recent = "Recent", today = "Today", yesterday = "Yesterday", all = "All time"

    func bounds(at now: Date, calendar: Calendar = .current) -> (Int, Int) {
        let start = calendar.startOfDay(for: now)
        let prior = calendar.date(byAdding: .day, value: -1, to: start)!
        switch self {
        case .recent: return (Int(now.timeIntervalSince1970) - 3599, Int(now.timeIntervalSince1970) + 1)
        case .today: return (Int(start.timeIntervalSince1970), Int(now.timeIntervalSince1970) + 1)
        case .yesterday: return (Int(prior.timeIntervalSince1970), Int(start.timeIntervalSince1970))
        case .all: return (0, Int(now.timeIntervalSince1970) + 1)
        }
    }
}

struct Snapshot: Decodable {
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
    struct Chat: Decodable {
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

func readSnapshot(_ period: Period, provider: Provider) throws -> Snapshot {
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
    let pipe = Pipe()
    process.standardOutput = pipe
    process.standardError = FileHandle.nullDevice
    try process.run()
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    process.waitUntilExit()
    guard process.terminationStatus == 0 else { throw CocoaError(.fileReadUnknown) }
    return try JSONDecoder().decode(Snapshot.self, from: data)
}

@MainActor final class Model: ObservableObject {
    @Published var provider = Provider.initial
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

    func refresh() {
        guard !busy else { return }
        busy = true
        let selected = period
        let source = provider
        Task {
            let result = await Task.detached(priority: .utility) { try? readSnapshot(selected, provider: source) }.value
            busy = false
            guard period == selected && provider == source else { refresh(); return }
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
                Pace(forecast: snapshot.forecast, used: week.used)
                Text("Last reported " + moment(week.at)).font(.caption).foregroundStyle(.white.opacity(0.8))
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
            if short.at != weeklyTime {
                Text("Last reported " + moment(short.at)).font(.caption)
            }
        } else {
            Text("Waiting for a new 5-hour reading.").font(.callout)
        }
    }
}

struct ChatRow: View {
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
                        Text("Started " + moment(chat.started) + (chat.active ? " · Active now" : ""))
                            .font(.caption).foregroundStyle(Ink.muted)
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
                    if chat.title != nil, let project = chat.project { LabeledContent("Project", value: project) }
                    LabeledContent("Main chat", value: (chat.work - chat.helpers).formatted())
                    LabeledContent("Helpers", value: chat.helpers.formatted())
                    Divider()
                    LabeledContent("Reused text, counted separately", value: chat.reused.formatted())
                    if let id = chat.destination {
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
    let used: Double

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if used >= 100 {
                Text("Weekly limit reached. Wait for the reset.")
            } else if let forecast {
                if let rate = forecast.daily_rate {
                    if let end = forecast.runs_out {
                        Label("At this pace, you may run out around " + moment(end) + ".", systemImage: "exclamationmark.triangle.fill")
                            .fontWeight(.semibold)
                    } else {
                        Text("At this pace, you should make it to reset.")
                    }
                    Text("You've averaged about " + percent(rate) + " of your weekly limit per day.")
                        .font(.caption)
                } else {
                    Text("Still learning your pace").fontWeight(.medium)
                }
                if let budget = forecast.daily_budget {
                    Text("Daily guide · " + percent(budget) + " of your weekly limit until reset")
                        .font(.callout)
                } else if forecast.daily_rate == nil {
                    Text("Too little history to predict when you'll run out.").font(.caption)
                }
            } else {
                Text("Waiting for a fresh reading to estimate your pace.")
            }
        }.fixedSize(horizontal: false, vertical: true)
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
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if model.reviewing {
                    Button { model.reviewing = false } label: {
                        Label("Overview", systemImage: "chevron.left")
                    }.buttonStyle(.plain).foregroundStyle(Ink.muted)
                    if let alert = model.focusedAlert {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(alert.title).font(.headline)
                            Text(alert.summary ?? "").font(.callout)
                            Text(alert.provider == .claude
                                 ? "Couldn’t open this chat in Claude Desktop. If it’s running, check its original terminal."
                                 : "Couldn’t open this chat in Codex. Check the desktop app.")
                                .font(.caption).foregroundStyle(Ink.muted)
                        }.frame(maxWidth: .infinity, alignment: .leading).insetSurface()
                    }
                    Text("What’s wasting my tokens?").font(.title3.bold())
                    ForEach(Array(data.alerts.enumerated()), id: \.offset) { _, alert in
                        Advice(alert: alert)
                    }
                } else {
                    if model.provider == .claude && !data.windows.contains(where: { !$0.expired }) {
                        ClaudeConnection(model: model).insetSurface()
                    } else {
                        Allowance(snapshot: data, claude: model.provider == .claude)
                    }
                    Button { model.explaining = true } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "chart.bar.fill")
                            VStack(alignment: .leading, spacing: 4) {
                                Text("Where did my usage go?").fontWeight(.semibold)
                                Text("Recent changes and chat breakdown").font(.caption).foregroundStyle(Ink.muted)
                            }
                            Spacer()
                            Image(systemName: "chevron.right").foregroundStyle(Ink.muted)
                        }.insetSurface()
                    }.buttonStyle(.plain)
                    Button { model.reviewing = true } label: {
                        HStack {
                            Image(systemName: data.alerts.isEmpty ? "magnifyingglass" : "exclamationmark.triangle.fill")
                                .foregroundStyle(Ink.text)
                            Text("What’s wasting my tokens?").fontWeight(.medium)
                            Spacer()
                            if !data.alerts.isEmpty { Text("Check now").font(.caption.bold()).foregroundStyle(Ink.inverse).padding(5).background(Ink.text, in: Capsule()) }
                            Image(systemName: "chevron.right").foregroundStyle(Ink.muted)
                        }.insetSurface()
                    }.buttonStyle(.plain)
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
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Image(nsImage: Brand.menuIcon()).renderingMode(.template).resizable()
                    .frame(width: 18, height: 16).accessibilityHidden(true)
                    .foregroundStyle(Ink.inverse).frame(width: 26, height: 26)
                    .background(Ink.text.gradient, in: RoundedRectangle(cornerRadius: 8))
                Text("wtftokens").font(.system(size: 16, weight: .bold, design: .rounded))
                Spacer()
                if !model.settings && !model.feedback && !model.inbox && !model.explaining && model.provider == .codex, let data = model.snapshot {
                    Text(data.active == 0 ? "Idle" : "\(data.active) active")
                        .font(.caption).foregroundStyle(Ink.muted).lineLimit(1).minimumScaleFactor(0.8)
                }
                if model.inbox {
                    Button("Done") { model.inbox = false }.buttonStyle(.plain).fontWeight(.semibold)
                } else if !model.feedback {
                if !model.settings {
                    Button { model.inbox = true } label: {
                        Image(systemName: monitor.history.unread > 0 ? "bell.badge.fill" : "bell")
                            .frame(width: 23, height: 24)
                    }.buttonStyle(.plain).accessibilityLabel("Recent alerts").help("Recent alerts")
                }
                Button { model.settings.toggle() } label: {
                    if model.settings { Text("Done").fontWeight(.medium) }
                    else { Label("Settings", systemImage: "gearshape").font(.callout.weight(.medium)).fixedSize()
                        .padding(.horizontal, 9).padding(.vertical, 5)
                        .background(Ink.text.opacity(0.075), in: Capsule()) }
                }.buttonStyle(.plain).accessibilityLabel(model.settings ? "Done" : "Settings")
                if !model.settings {
                    Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.plain).disabled(model.busy).help("Refresh usage").accessibilityLabel("Refresh usage")
                }
                }
            }.padding(.horizontal, 16).padding(.vertical, 14)
            if let notice = monitor.current, !model.inbox {
                AlertBar(notice: notice, open: { monitor.open?(notice) }, dismiss: { monitor.dismiss() })
                    .padding(.horizontal, 14).padding(.bottom, 10)
            }
            if !model.settings && !model.feedback && !model.inbox {
                ChoiceBar(options: Provider.allCases, selection: Binding(get: { model.provider }, set: { model.reviewing = false; model.provider = $0 })) { $0.rawValue }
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
            HStack {
                Label("On this Mac", systemImage: "lock.fill").foregroundStyle(Ink.muted)
                Spacer()
                if !model.feedback && !model.inbox {
                    Button("Beta feedback") { NSApp.activate(); model.feedback = true }
                        .buttonStyle(.plain).fontWeight(.medium)
                }
                Spacer()
                Button("Quit menu") { NSApp.terminate(nil) }.buttonStyle(.plain)
                    .help("Quitting pauses alerts until you reopen wtftokens.")
            }.font(.callout).padding(.horizontal, 18).padding(.vertical, 11)
        }.frame(width: 374, height: 612)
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
                self.model.explaining = notice.dropTime != nil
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
        timer = Timer.scheduledTimer(timeInterval: 30, target: self, selector: #selector(refresh), userInfo: nil, repeats: true)
    }
    @objc func refresh() { if !model.settings && !model.feedback && !model.inbox { model.refresh() } }
    func applicationDidResignActive(_ notification: Notification) {
        if popover.isShown { popover.performClose(nil) }
    }
    func popoverDidClose(_ notification: Notification) {
        if let outsideClicks { NSEvent.removeMonitor(outsideClicks) }
        outsideClicks = nil
        timer?.invalidate()
        timer = nil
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
