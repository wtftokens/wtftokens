#if PREVIEW
import SwiftUI

@main @MainActor struct Preview {
    static func main() throws {
        if CommandLine.arguments.contains("--verify-quota") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let q = ClaudeQuota(settings: root.appendingPathComponent("settings.json"), folder: root.appendingPathComponent("cache"), executable: "/tmp/it's a test")
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let custom = Data(#"{"statusLine":{"command":"custom"}}"#.utf8)
            try custom.write(to: q.settings)
            precondition(q.state == .custom && (try? q.setConnected(true)) == nil)
            let kept = try Data(contentsOf: q.settings)
            precondition(kept == custom)
            try Data(#"{"other":true}"#.utf8).write(to: q.settings)
            try q.setConnected(true)
            precondition(q.state == .connected)
            let payload = Data(#"{"secret":"private","rate_limits":{"five_hour":{"used_percentage":0,"resets_at":1001000},"seven_day":{"used_percentage":24,"resets_at":1200000}}}"#.utf8)
            for t in 1000000...1000001 {
                let output = try q.capture(payload, now: Int64(t))
                precondition(output.contains("100%") && output.contains("76%"))
            }
            let invalid = try q.capture(Data(#"{"rate_limits":{"five_hour":{"used_percentage":101,"resets_at":1001000},"seven_day":{"used_percentage":20,"resets_at":900000}}}"#.utf8), now: 1000002)
            precondition(invalid.isEmpty)
            let rows = try JSONSerialization.jsonObject(with: Data(contentsOf: q.history)) as! [[String: NSNumber]]
            precondition(rows.count == 2 && rows.allSatisfy { Set($0.keys) == ["at","minutes","reset","used"] })
            try q.setConnected(false)
            let restored = try JSONSerialization.jsonObject(with: Data(contentsOf: q.settings)) as! [String: Bool]
            precondition(restored == ["other":true] && !FileManager.default.fileExists(atPath: q.history.path))
            print("Claude connection and quota checks passed")
            return
        }
        if CommandLine.arguments.contains("--verify-monitor") {
            setenv("CLAUDE_CONFIG_DIR", Monitor.folder.path, 1)
            defer {
                if Monitor.loaded() { _ = Monitor.launch("bootout", Monitor.domain + "/" + Monitor.label) }
                try? FileManager.default.removeItem(at: Monitor.folder)
            }
            for args in [["--notify", "--quota-only", "--warn-at", "80"],
                         ["--notify", "--sessions-only", "--session-tokens", "25000", "--with-claude"],
                         ["--notify"], []] {
                let options = AlertOptions(arguments: args)
                try Monitor.apply(options)
                let saved = try Monitor.read().1
                guard saved == options && Monitor.loaded() == options.enabled else { throw CocoaError(.fileWriteUnknown) }
                if options.enabled {
                    Thread.sleep(forTimeInterval: 0.5)
                    let result = Process()
                    let pipe = Pipe()
                    result.executableURL = URL(fileURLWithPath: "/bin/launchctl")
                    result.arguments = ["print", Monitor.domain + "/" + Monitor.label]
                    result.standardOutput = pipe
                    try result.run()
                    let output = pipe.fileHandleForReading.readDataToEndOfFile()
                    result.waitUntilExit()
                    guard String(decoding: output, as: UTF8.self).contains("state = running") else { throw CocoaError(.fileReadUnknown) }
                }
            }
            print("Temporary watcher checks passed")
            return
        }
        if CommandLine.arguments.contains("--verify-first-run") {
            let suite = "local.wtftokens.test." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            func needs(_ existing: Bool = false) -> Bool {
                FirstRun.needsSetup(defaults: defaults, existingMonitor: existing, loginEnabled: false)
            }
            precondition(needs() && needs())
            FirstRun.finish(defaults: defaults, titles: false)
            precondition(!needs() && defaults.bool(forKey: "hideTitles"))
            defaults.removePersistentDomain(forName: suite)
            precondition(!needs(true) && !needs())
            precondition(FirstRun.onInstaller(URL(fileURLWithPath: "/tmp/AppTranslocation/test.app")))
            print("Fresh setup, returning user, migration and translocation checks passed")
            return
        }
        _ = NSApplication.shared
        let dark = CommandLine.arguments.contains("--dark")
        NSApp.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let model = Model()
        model.provider = CommandLine.arguments.contains("--claude") ? .claude : .codex
        model.feedback = CommandLine.arguments.contains("--feedback")
        let t = Date().timeIntervalSince1970
        model.settings = CommandLine.arguments.contains("--settings")
        model.reviewing = CommandLine.arguments.contains("--review")
        model.snapshot = Snapshot(forecast: .init(daily_budget: 19.7, daily_rate: 24, runs_out: t+262800), windows: CommandLine.arguments.contains("--connect") ? [] : [.init(reading: .init(minutes: 300, used: 61, reset: t+9000, at: t-48), expired: false), .init(reading: .init(minutes: 10080, used: 27, reset: t+320000, at: t-48), expired: false)],
            chats: [.init(project: "Garden planner", started: t-3770, work: 73000, reused: 740000, helpers: 21500, active: true, retries: 1, peak: 65000, peak_at: t-124, helper_peak: false),
                    .init(project: "Summer trip", started: t-9100, work: 27000, reused: 100000, helpers: 0, active: false, retries: 0, peak: 10000, peak_at: t-8100, helper_peak: false)],
            alerts: [], active: 1, partial: true)
        let welcome = CommandLine.arguments.contains("--welcome")
        let missing = CommandLine.arguments.contains("--missing")
        let content = welcome ? AnyView(Welcome(found: !missing, complete: {})) : AnyView(Panel(model: model))
        let view = NSHostingView(rootView: content)
        view.appearance = NSApp.appearance
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let name = model.feedback ? "feedback" : model.provider == .claude ? "claude" : welcome ? (missing ? "waiting" : "welcome") : model.settings ? "settings" : model.reviewing ? "review" : "menu-preview"
        let suffix = dark ? "-dark" : ""
        let path = "target/\(name)\(suffix).png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}
#endif
