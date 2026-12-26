import SwiftUI
import ServiceManagement

struct AlertOptions: Equatable {
    var allowance = false
    var bursts = false
    var claude = false
    var remaining = 10
    var tokens = 50000
    var enabled: Bool { allowance || bursts }

    init(arguments: [String] = []) {
        guard arguments.contains("--notify") else { return }
        claude = arguments.contains("--with-claude")
        allowance = !arguments.contains("--sessions-only")
        bursts = !arguments.contains("--quota-only")
        func value(_ flag: String) -> Int? {
            guard let i = arguments.firstIndex(of: flag), i + 1 < arguments.count else { return nil }
            return Int(arguments[i + 1])
        }
        remaining = 100 - (value("--warn-at") ?? 90)
        tokens = value("--session-tokens") ?? 50000
    }

    func arguments(engine: String) -> [String] {
        guard enabled else { return [] }
        var args = [engine, "watch", "--plain", "--notify"]
        if bursts && claude { args.append("--with-claude") }
        if !allowance { args.append("--sessions-only") }
        if !bursts { args.append("--quota-only") }
        if allowance { args += ["--warn-at", String(100 - remaining)] }
        if bursts { args += ["--session-tokens", String(tokens)] }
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

    static func apply(_ options: AlertOptions) throws {
        let (previous, _) = try read()
        let fm = FileManager.default
        let wasLoaded = loaded()
        guard previous != nil || !wasLoaded else { throw CocoaError(.fileWriteUnknown) }
        var args = options.arguments(engine: engine)
        #if PREVIEW
        args += ["--sessions", folder.path]
        #endif
        var plist: [String: Any] = [
            "Label": label, "ProgramArguments": args,
            "RunAtLoad": true, "KeepAlive": true, "ThrottleInterval": 30,
            "StandardOutPath": "/dev/null", "StandardErrorPath": "/dev/null"
        ]
        #if PREVIEW
        plist["EnvironmentVariables"] = ["CLAUDE_CONFIG_DIR": folder.path]
        #endif
        let data = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        if wasLoaded && !launch("bootout", domain + "/" + label) { throw CocoaError(.fileWriteUnknown) }
        do {
            if options.enabled {
                try data.write(to: file, options: .atomic)
                guard launch("bootstrap", domain, file.path), loaded() else { throw CocoaError(.fileWriteUnknown) }
            } else if previous != nil {
                try fm.removeItem(at: file)
            }
        } catch {
            if loaded() { _ = launch("bootout", domain + "/" + label) }
            if let previous {
                try previous.write(to: file, options: .atomic)
                if wasLoaded { _ = launch("bootstrap", domain, file.path) }
            } else { try? fm.removeItem(at: file) }
            throw error
        }
    }

    static func test() -> Bool {
        run("/usr/bin/osascript", ["-e", #"display notification "You’ll get a heads-up when usage rises." with title "wtftokens · Test notification""#])
    }
}

struct SettingsPanel: View {
    @ObservedObject var model: Model
    @State private var options = AlertOptions()
    @State private var saved = AlertOptions()
    @State private var loaded = false
    @State private var working = false
    @State private var status = ""
    @State private var login = SMAppService.mainApp.status
    @State private var loginError = false
    @AppStorage("hideTitles") private var hideTitles = false

    private func load() {
        do {
            saved = try Monitor.read().1
            options = saved
            loaded = Monitor.loaded()
        } catch { status = "Couldn't read the alert settings." }
    }

    private func apply() {
        working = true
        let choice = options
        Task {
            do {
                try await Task.detached { try Monitor.apply(choice) }.value
                status = choice.enabled ? "Alerts saved." : "Background alerts stopped."
            } catch {
                status = "Couldn’t save. Check Login Items in System Settings."
            }
            load()
            working = false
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
                Text("Settings").font(.title2.bold())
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
                        model.snapshot = nil
                        model.refresh()
                    })).disabled(model.busy)
                    Text("Names stay on this Mac and never appear in alerts.").font(.caption).foregroundStyle(Ink.muted)
                }.insetSurface()
                ClaudeConnection(model: model, settings: true).insetSurface()
                HStack {
                    Text("Notifications").font(.headline)
                    Spacer()
                    Text(loaded ? "Enabled" : "Off").font(.caption.bold()).foregroundStyle(Ink.inverse).padding(.horizontal, 9).padding(.vertical, 4).background(Ink.text.gradient, in: Capsule())
                }
                Text("When enabled, alerts start at login and keep working after you quit the menu.").font(.callout).foregroundStyle(Ink.muted)
                VStack(alignment: .leading, spacing: 10) {
                    setting("Codex allowance warnings", isOn: $options.allowance)
                    if options.allowance {
                        Picker("Warn me at", selection: $options.remaining) {
                            ForEach([10, 20, 30], id: \.self) { Text("\($0)% left").tag($0) }
                        }
                    }
                    setting("One chat or helper gets busy", isOn: $options.bursts)
                    if options.bursts {
                        setting("Include Claude Code", isOn: $options.claude)
                        Picker("In five minutes", selection: $options.tokens) {
                            ForEach([25000, 50000, 100000], id: \.self) { Text("\($0 / 1000)K fresh tokens").tag($0) }
                        }
                    }
                }.insetSurface()
                HStack {
                    Button("Save alerts") { apply() }.buttonStyle(.borderedProminent)
                        .disabled(working || (options == saved && loaded == options.enabled))
                    Button("Send test") {
                        working = true
                        Task {
                            let sent = await Task.detached { Monitor.test() }.value
                            status = sent ? "Test sent. If it’s missing, allow Script Editor notifications and check Focus." : "Test failed. Check notification permissions."
                            working = false
                        }
                    }.disabled(working)
                }
                if !status.isEmpty { Text(status).font(.callout).fixedSize(horizontal: false, vertical: true) }
                Button("Mac notification settings ↗") {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension")!)
                }.buttonStyle(.link)
            }.toggleStyle(.switch).tint(Ink.gray(0.06, 0.32)).padding(.horizontal, 18).padding(.vertical, 8)
        }
        .onAppear {
            #if PREVIEW
            options = AlertOptions(arguments: ["--notify"])
            saved = options
            loaded = true
            #else
            load()
            #endif
        }
    }
}
