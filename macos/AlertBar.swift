import SwiftUI

struct BarNotice {
    let provider: Provider
    var title: String
    let detail: String
    var review = false
    var preview = false

    var destination: String?
    var summary: String?
    var dropTime: String?
    var warning: String?
    var budget = false

    var bannerDetail: AttributedString {
        var line = AttributedString(detail)
        if let warning, let range = line.range(of: warning) {
            line[range].foregroundColor = Color(red: 1, green: 0.42, blue: 0.42)
            line[range].inlinePresentationIntent = .stronglyEmphasized
        }
        return line
    }

    static func drop(_ provider: Provider, title: String, time: String) -> Self {
        let warning = "No matching work"
        return Self(provider: provider, title: title, detail: warning + " on this Mac · Review usage",
                    dropTime: time, warning: warning)
    }

    static func chat(_ provider: Provider, burst: ChatBurst, sustained: Bool) -> Self {
        let count = burst.tokens.formatted(.number.notation(.compactName).precision(.significantDigits(1...3)))
        let fallback = sustained ? "Sustained chat activity" : "Heavy chat activity"
        let reason = ["unusual": "Above usual", "runaway": "Still busy", "retry": "Repeated failures", "sustained": "Sustained use"][burst.reason ?? ""]
        let usage = reason.map { "\($0) · \(count) in 5 min" } ?? "\(count) fresh tokens in 5 min"
        let summary = (burst.helper ? "Helper · " : "") + usage
        let action = burst.destination == nil ? "Review usage" : "Open chat ↗"
        return Self(provider: provider, title: burst.title ?? fallback,
                    detail: summary + " · " + action, review: true, destination: burst.destination, summary: summary,
                    warning: reason)
    }
}

struct AlertBar: View {
    let notice: BarNotice
    let open, dismiss: () -> Void
    var body: some View {
        HStack(spacing: 8) {
            Button(action: open) {
                HStack(spacing: 12) {
                    Image(nsImage: Brand.menuIcon()).renderingMode(.template).resizable()
                        .frame(width: 20, height: 16).foregroundStyle(.black)
                        .frame(width: 34, height: 34).background(Ink.silver, in: RoundedRectangle(cornerRadius: 10))
                    VStack(alignment: .leading, spacing: 4) {
                        Text((notice.preview ? "Preview" : notice.provider.rawValue) + " · " + notice.title)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                        Text(notice.bannerDetail).font(.system(size: 12)).foregroundStyle(.white.opacity(0.82))
                    }.lineLimit(1).minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                }.contentShape(Rectangle())
            }.accessibilityHint(notice.destination == nil ? "Open usage in wtftokens" : "Open this chat in " + notice.provider.rawValue)
            Button(action: dismiss) {
                Image(systemName: "xmark").font(.system(size: 10, weight: .bold))
                    .frame(width: 24, height: 24).background(.white.opacity(0.14), in: Circle())
            }.accessibilityLabel("Dismiss")
        }.buttonStyle(.plain).foregroundStyle(.white).padding(.horizontal, 14)
            .frame(height: 68).background(AllowanceSurface())
    }
}

struct BarFrame: Decodable {
    let away: AwayFrame?
    let activity: ActivityFrame?
    let windows: [Snapshot.Window]
    let codex, claude: [ChatBurst]?
}

struct LimitGate {
    let defaults: UserDefaults
    func notice(_ r: Snapshot.Window.Reading, provider: Provider, options: AlertOptions, now: Double) -> BarNotice? {
        let short = r.minutes == 300
        let level = options.threshold(for: provider, minutes: r.minutes)
        guard level > 0, short || r.minutes == 10080, (0...120).contains(now-r.at),
              r.reset > now, (0...100).contains(r.used), 100-r.used <= Double(level) else { return nil }
        let key = "bar.reset.\(provider.rawValue).\(r.minutes).\(level)"
        let previous = defaults.double(forKey: key)
        guard previous <= r.at || abs(previous-r.reset) > 60 else { return nil }
        defaults.set(r.reset, forKey: key)
        let left = (100-r.used).formatted(.number.precision(.fractionLength(0...1)))
        let date = Date(timeIntervalSince1970: r.reset)
        let reset = date.formatted(date: short && Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
        return BarNotice(provider: provider, title: (short ? "5 hours" : "Weekly") + " · \(left)% left",
                         detail: "Resets \(reset) · View allowance")
    }
}

@MainActor final class BarMonitor: ObservableObject {
    static let shared = BarMonitor()
    @Published private(set) var options = AlertOptions()
    @Published private(set) var failure: String?
    @Published private(set) var current: BarNotice?
    @Published var history = AlertHistory() {
        didSet { if history.unread != oldValue.unread { badge?(unread) } }
    }
    var viewingHistory = false
    var badge: ((Int) -> Void)?
    private var expiry: Timer?
    var present: ((BarNotice?) -> Void)?
    var open: ((BarNotice) -> Void)?
    private var process: Process?
    private var queue = [BarNotice]()
    private var timeout: Task<Void, Never>?
    var unread: Int { history.unread + (away.unread ? 1 : 0) }
    @Published private(set) var away = AwayMode() {
        didSet { if away.unread != oldValue.unread { badge?(unread) } }
    }
    @Published private(set) var activity: ActivityFrame?
    private var detector = DropDetector()
    private var lastBar = [Provider: Double]()
    private let gate = LimitGate(defaults: .standard)

    func start() {
        expiry = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.history.prune(Date())
                self?.away.prune(Date().timeIntervalSince1970)
            }
        }
        do { try run(Monitor.migrate()) }
        catch { failure = "Couldn’t start W alerts. Check Login Items and retry in Settings." }
    }

    func save(_ choice: AlertOptions) {
        do {
            if Monitor.loaded() || FileManager.default.fileExists(atPath: Monitor.file.path) { _ = try Monitor.migrate() }
            try run(choice)
            UserDefaults.standard.set(try JSONEncoder().encode(choice), forKey: "barOptions")
        } catch { failure = "Couldn’t save alerts. Check Login Items and try again." }
    }

    func stop() {
        away.finish(gap: true)
        activity = nil
        detector = DropDetector()
        let old = process
        process = nil
        if old?.isRunning == true { old?.terminate() }
        queue.removeAll()
        dismiss()
    }

    func namesChanged() {
        history.hideNames()
        away.hideNames()
        guard options.bursts || options.awayEnabled else { dismiss(); return }
        do { try run(options, restart: true) }
        catch { failure = "Alerts paused. Retry in Settings." }
    }

    private func run(_ choice: AlertOptions, restart: Bool = false) throws {
        failure = nil
        if !restart, let process, process.isRunning, choice.enabled && options.arguments == choice.arguments {
            options = choice
            return
        }
        stop()
        if !choice.awayEnabled { away = AwayMode() }
        guard choice.enabled else { options = choice; return }
        let child = Process()
        let pipe = Pipe()
        child.executableURL = URL(fileURLWithPath: Monitor.engine)
        child.arguments = choice.arguments
        if choice.bursts || choice.awayEnabled {
            child.arguments?.append("--chat-links")
            if !UserDefaults.standard.bool(forKey: "hideTitles") { child.arguments?.append("--titles") }
        }
        child.standardOutput = pipe
        child.standardError = FileHandle.nullDevice
        child.standardInput = FileHandle.nullDevice
        try child.run()
        process = child
        options = choice
        Task.detached(priority: .utility) { [weak self] in
            do {
                for try await line in pipe.fileHandleForReading.bytes.lines {
                    let frame = try JSONDecoder().decode(BarFrame.self, from: Data(line.utf8))
                    let limits = await self?.options.claudeLimits == true ? ClaudeQuota.live.latestReadings() : []
                    let idle = frame.away == nil ? nil : AwayMode.idleSeconds()
                    await self?.receive(frame, limits, child, idle)
                }
            } catch {}
            await self?.lost(child)
        }
    }

    private func lost(_ child: Process) {
        guard process === child else { return }
        stop()
        failure = "Alerts paused. Retry in Settings."
    }

    private func receive(_ frame: BarFrame, _ limits: [Snapshot.Window.Reading], _ child: Process, _ idleSeconds: Double?) {
        guard process === child else { return }
        let now = Date().timeIntervalSince1970
        if options.awayEnabled, let sample = frame.away {
            away.observe(sample, now: now, idle: idleSeconds)
            if viewingHistory { away.markRead() }
        }
        if activity != frame.activity { activity = frame.activity }
        for provider in Provider.allCases {
            var limitAlert = false
            let rows = provider == .claude ? limits : frame.windows.map(\.reading)
            for row in rows {
                if let notice = gate.notice(row, provider: provider, options: options, now: now) {
                    limitAlert = true
                    enqueue(notice)
                }
            }
            let idle = provider == .claude ? activity?.claudeIdle : activity?.codexIdle
            if let drop = detector.check(provider, rows: rows, idle: idle == true, now: now,
                                         options: options, limitAlert: limitAlert) {
                enqueue(drop)
            }
            let bursts = (provider == .claude ? frame.claude : frame.codex) ?? []
            var leading: BarNotice?
            for burst in bursts {
                let notice = BarNotice.chat(provider, burst: burst, sustained: options.sustained && !options.smartEnabled)
                guard options.smartEnabled else { enqueue(notice); continue }
                guard !history.isMuted(notice, at: Date()) else { continue }
                if leading == nil { leading = notice }
                else { _ = history.record(notice, at: Date(), seen: viewingHistory) }
            }
            if let leading, history.record(leading, at: Date(), seen: viewingHistory),
               !limitAlert, now - (lastBar[provider] ?? 0) >= 900 {
                lastBar[provider] = now
                queue.append(leading)
            }
        }
        if current == nil { advance() }
    }

    func enqueue(_ notice: BarNotice) {
        if history.record(notice, at: Date(), seen: viewingHistory) {
            queue.append(notice)
            if notice.budget && current == nil { advance() }
        }
    }

    func markHistoryRead() {
        history.markRead()
        away.markRead()
    }

    func clearHistory() {
        history.clear()
        away.clearReport()
    }

    func toggleMute(_ notice: BarNotice) {
        history.toggleMute(notice, at: Date())
        queue.removeAll { history.isMuted($0, at: Date()) }
        if let current, history.isMuted(current, at: Date()) { dismiss() }
    }

    func preview(_ provider: Provider) {
        let title = UserDefaults.standard.bool(forKey: "hideTitles") ? nil : "Plan a weekend in Kyoto"
        let sample = ChatBurst(tokens: 72000, id: "00000000-0000-4000-8000-000000000001", title: title, helper: false, reason: "unusual")
        var example = BarNotice.chat(provider, burst: sample, sustained: true)
        example.preview = true
        queue.insert(example, at: 0)
        dismiss()
    }

    func dismiss() {
        timeout?.cancel()
        current = nil
        present?(nil)
        advance()
    }

    private func advance() {
        guard !queue.isEmpty else { return }
        let next = queue.removeFirst()
        current = next
        present?(next)
        if next.budget { NSSound(named: "Glass")?.play() }
        timeout = Task {
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { dismiss() }
        }
    }
}

@MainActor final class BarWindow {
    private let panel = NSPanel(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel],
                                backing: .buffered, defer: true)
    init() {
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    func hide() { panel.orderOut(nil) }
    func show(_ notice: BarNotice, below button: NSStatusBarButton) {
        guard let window = button.window, let screen = window.screen else { return }
        let anchor = window.convertToScreen(button.convert(button.bounds, to: nil))
        let width: CGFloat = 374
        let x = min(max(anchor.midX-width/2, screen.frame.minX+8), screen.frame.maxX-width-8)
        let y = min(anchor.minY, screen.visibleFrame.maxY)
        let monitor = BarMonitor.shared
        let view = VStack(spacing: 0) {
            Path { p in
                let center = anchor.midX-x
                p.move(to: CGPoint(x: center-8, y: 9))
                p.addLine(to: CGPoint(x: center, y: 1))
                p.addLine(to: CGPoint(x: center+8, y: 9))
                p.closeSubpath()
            }.fill(Color(white: 0.16)).frame(height: 8)
            AlertBar(notice: notice, open: { monitor.open?(notice) }, dismiss: { monitor.dismiss() })
        }.frame(width: width)
        panel.contentView = NSHostingView(rootView: view)
        panel.setFrame(NSRect(x: x, y: y-76, width: width, height: 76), display: true)
        panel.orderFrontRegardless()
    }
}
