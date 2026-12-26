import SwiftUI
import ServiceManagement

struct AlertOptions: Equatable, Codable {
    var codexShort = 0, codexWeek = 0, claudeShort = 0, claudeWeek = 0
    var bursts = false
    var claude = false
    var sustained = false
    var smart, drops, away: Bool?
    var awayEnabled: Bool { away == true }
    var smartEnabled: Bool { smart ?? true }
    var dropsEnabled: Bool { drops ?? true }
    var tokens = 50000
    var codexLimits: Bool { codexShort > 0 || codexWeek > 0 }
    var claudeLimits: Bool { claudeShort > 0 || claudeWeek > 0 }
    var enabled: Bool { codexLimits || claudeLimits || bursts || awayEnabled }

    init(arguments: [String] = []) {
        guard arguments.contains("--notify") else { return }
        claude = arguments.contains("--with-claude")

        bursts = !arguments.contains("--quota-only")
        func value(_ flag: String) -> Int? {
            guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
            return Int(arguments[i + 1])
        }
        if !arguments.contains("--sessions-only") {
            codexShort = 100 - min(100, max(0, value("--warn-at") ?? 90))
            codexWeek = codexShort
        }
        if let count = value("--session-tokens"), count > 0 { tokens = count }
    }

    func threshold(for provider: Provider, minutes: Int) -> Int {
        switch (provider, minutes) {
        case (.codex, 300): return codexShort
        case (.codex, 10080): return codexWeek
        case (.claude, 300): return claudeShort
        case (.claude, 10080): return claudeWeek
        default: return 0
        }
    }

    var arguments: [String] {
        var args = ["menu-watch"]
        if awayEnabled { args += ["--away", String(tokens)] }
        if codexLimits { args.append("--codex-limits") }
        if bursts {
            args += ["--tokens", String(tokens)]
            if claude { args.append("--claude-chats") }
            if smartEnabled { args.append("--smart") }
            else if sustained { args.append("--sustained") }
        }
        return args
    }
}

enum Monitor {
    #if PREVIEW
    static let label = "local.wtftokens.test." + UUID().uuidString
    static let folder = FileManager.default.temporaryDirectory.appendingPathComponent(label)
    static let file = folder.appendingPathComponent("test.plist")
    #else
    static let label = "local.wtftokens.monitor"
    static let file = FileManager.default.homeDirectoryForCurrentUser
        .appendingPathComponent("Library/LaunchAgents/\(label).plist")
    #endif
    static let domain = "gui/\(getuid())"
    static let engine = Bundle.main.executableURL!.deletingLastPathComponent().appendingPathComponent("engine").path

    static func run(_ path: String, _ args: [String]) -> Bool {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: path)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice
        p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return false }
        p.waitUntilExit()
        return p.terminationStatus == 0
    }

    static func launch(_ args: String...) -> Bool { run("/bin/launchctl", args) }
    static func loaded() -> Bool { launch("print", domain + "/" + label) }

    static func read() throws -> (Data?, AlertOptions) {
        guard FileManager.default.fileExists(atPath: file.path) else { return (nil, AlertOptions()) }
        let info = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
        guard info.isRegularFile == true, info.isSymbolicLink != true, (info.fileSize ?? 0) < 65536 else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let data = try Data(contentsOf: file)
        let legacy = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/wtftokens/wtftokens").path
        guard let dict = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              dict["Label"] as? String == label, let args = dict["ProgramArguments"] as? [String],
              args.first == engine || args.first == legacy, args.contains("--notify") else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return (data, AlertOptions(arguments: args))
    }

    static func migrate() throws -> AlertOptions {
        let (data, legacy) = try read()
        let defaults = UserDefaults.standard
        let saved = defaults.data(forKey: "barOptions").flatMap { try? JSONDecoder().decode(AlertOptions.self, from: $0) }
        guard let data else { return saved ?? AlertOptions() }
        let active = loaded()
        let options = saved ?? (active ? legacy : AlertOptions())
        guard try Data(contentsOf: file) == data else { throw CocoaError(.fileReadUnknown) }
        defaults.set(try JSONEncoder().encode(options), forKey: "barOptions")
        if active && !launch("bootout", domain + "/" + label) { throw CocoaError(.fileWriteUnknown) }
        do { try FileManager.default.removeItem(at: file) }
        catch {
            if active { _ = launch("bootstrap", domain, file.path) }
            throw error
        }
        return options
    }
}

struct SettingsPanel: View {
    @ObservedObject var model: Model
    @State private var options = AlertOptions()
    @ObservedObject private var monitor = BarMonitor.shared
    @State private var login = SMAppService.mainApp.status
    @State private var loginError = false
    @AppStorage("hideTitles") private var hideTitles = false

    private func limit(_ title: String, _ selection: Binding<Int>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Picker(title, selection: selection) {
                Text("Off").tag(0)
                ForEach([5, 10, 15, 20, 25, 30, 50], id: \.self) { Text("\($0)% left").tag($0) }
            }.labelsHidden().frame(width: 116)
        }
    }

    private func setting(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle(title, isOn: isOn).labelsHidden()
                .accessibilityLabel(title)
                .overlay(alignment: .leading) {
                    if isOn.wrappedValue {
                        Image(systemName: "checkmark").font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white).padding(.leading, 5)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                }
        }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    Text("Settings").font(.title2.bold())
                    Spacer()
                    UpdateButton()
                }
                VStack(alignment: .leading, spacing: 10) {
                    setting("Open the menu at login", isOn: Binding(get: { login == .enabled }, set: { on in
                        loginError = false
                        do {
                            if on { try SMAppService.mainApp.register() }
                            else { try SMAppService.mainApp.unregister() }
                        } catch { loginError = true }
                        login = SMAppService.mainApp.status
                    }))
                    if login == .requiresApproval || loginError {
                        Button("Review Login Items in System Settings") { SMAppService.openSystemSettingsLoginItems() }
                    }
                    setting("Show chat names", isOn: Binding(get: { !hideTitles }, set: { show in
                        hideTitles = !show
                        model.focusedAlert = nil
                        monitor.namesChanged()
                        model.snapshot = nil
                        model.refresh()
                    })).disabled(model.busy)
                    Text("Shows saved names in the menu and W alerts. Turn off for screen sharing.").font(.caption).foregroundStyle(Ink.muted)
                }.insetSurface()
                VStack(alignment: .leading, spacing: 7) {
                    setting("Away Mode", isOn: Binding(get: { options.awayEnabled }, set: { options.away = $0 }))
                    Text("After 10 minutes without input, check Codex and Claude Code for sustained high use or repeated failures. Test only. Nothing gets paused.")
                        .font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                    if options.awayEnabled {
                        Text(monitor.away.unavailable ? "Waiting for the Mac idle timer." :
                             monitor.away.current != nil ? "Checking activity while you’re away." :
                             "Look in Recent alerts after you return.")
                            .font(.caption.weight(.medium))
                    }
                }.insetSurface()
                HStack {
                    Text("Alerts under the W").font(.headline)
                    Spacer()
                    Button("Preview bar") { monitor.preview(model.provider) }
                }
                Text("Changes save automatically. Keep the W running to see alerts, even with this menu closed.")
                    .font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                VStack(alignment: .leading, spacing: 8) {
                    Text("Codex").bold()
                    limit("5 hours", $options.codexShort)
                    limit("Weekly", $options.codexWeek)
                    Divider()
                    Text("Claude Code").bold()
                    limit("5 hours", $options.claudeShort)
                    limit("Weekly", $options.claudeWeek)
                    if ClaudeQuota.live.state != .connected {
                        Text("Claude limits need Connect below. Chat alerts work independently.").font(.caption).foregroundStyle(Ink.muted)
                    }
                }.insetSurface()
                VStack(alignment: .leading, spacing: 10) {
                    setting("Heavy chat or helper use", isOn: $options.bursts)
                    if options.bursts {
                        setting("Include Claude Code", isOn: $options.claude)
                        setting("Smart alerts", isOn: Binding(get: { options.smartEnabled }, set: { options.smart = $0 }))
                        Picker(options.smartEnabled ? "Minimum in 5 min" : "In five minutes", selection: $options.tokens) {
                            ForEach([25000, 50000, 100000], id: \.self) { Text("\($0 / 1000)K fresh tokens").tag($0) }
                        }
                        if options.smartEnabled {
                            Text("Learns your pace over 30 days. Looks for sustained spikes or repeated failures.")
                                .font(.caption).foregroundStyle(Ink.muted)
                            ForEach(Provider.allCases, id: \.self) { provider in
                                if provider == .codex || options.claude {
                                    let profile = provider == .codex ? monitor.activity?.codex : monitor.activity?.claude
                                    HStack {
                                        Text(provider.rawValue)
                                        Spacer()
                                        Text(profile?.label(options.tokens) ?? "Checking…").foregroundStyle(Ink.muted)
                                    }.font(.callout)
                                }
                            }
                            setting("Unexplained drops", isOn: Binding(get: { options.dropsEnabled }, set: { options.drops = $0 }))
                            Text("For enabled limits, flag a loss of 5 points in 15 minutes with no matching work on this Mac.")
                                .font(.caption).foregroundStyle(Ink.muted)
                        } else {
                            setting("Only sustained use", isOn: $options.sustained)
                        }
                        if !options.smartEnabled && options.sustained {
                            Text("Requires repeated use over at least two minutes. A single large reply won’t trigger it.").font(.caption).foregroundStyle(Ink.muted)
                        }
                    }
                }.insetSurface()
                if let failure = monitor.failure {
                    Text(failure).font(.callout)
                    Button("Retry") { monitor.save(options) }
                }
                ClaudeConnection(model: model, settings: true).insetSurface()
            }.toggleStyle(.switch).tint(Ink.gray(0.06, 0.32)).padding(.horizontal, 18).padding(.vertical, 8)
        }
        .onAppear { options = monitor.options }
        .onChange(of: options) { _, new in
            if new != monitor.options { monitor.save(new) }
        }
    }
}
