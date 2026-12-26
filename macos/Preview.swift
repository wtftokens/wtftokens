#if PREVIEW
import SwiftUI

@main @MainActor struct Preview {
    static func main() throws {
        if CommandLine.arguments.contains("--verify-links") {
            let data = Data(#"{"windows":[],"codex":[{"id":"12345678-1234-4321-8123-000000000001","tokens":71000,"title":"Trip planner","helper":true}],"claude":null}"#.utf8)
            let frame = try JSONDecoder().decode(BarFrame.self, from: data)
            let bar = BarNotice.chat(.codex, burst: frame.codex![0], sustained: true)
            precondition(bar.title == "Trip planner" && bar.detail.contains("Helper"))
            precondition(ChatLink.codex(bar.destination!)?.absoluteString == "codex://threads/12345678-1234-4321-8123-000000000001")
            precondition(ChatLink.codex("new?prompt=x") == nil)
            let hidden = ChatBurst(tokens: 72000, id: "not-a-session", title: nil, helper: false)
            precondition(hidden.destination == nil && BarNotice.chat(.claude, burst: hidden, sustained: false).detail.contains("Review usage"))
            print("Chat links passed. Local Claude launcher detected:", ChatLink.claudeBinary() != nil)
            return
        }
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
            let suite = "test.wtftokens." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let gate = LimitGate(defaults: defaults)
            var options = AlertOptions(arguments: ["--notify","--with-claude","--warn-at","80"])
            precondition(options.codexWeek == 20 && options.codexShort == 20 && options.claude)
            options.codexShort = 5
            options.claudeShort = 10
            options.claudeWeek = 30
            func fires(_ provider: Provider, _ minutes: Int, _ used: Double, at: Double = 1000, reset: Double = 3000, now: Double = 1000) -> Bool {
                gate.notice(.init(minutes: minutes, used: used, reset: reset, at: at),
                            provider: provider, options: options, now: now) != nil
            }
            precondition(!fires(.codex, 300, 90) && fires(.claude, 300, 90))
            precondition(!fires(.claude, 300, 95, reset: 3002))
            precondition(fires(.codex, 300, 96) && fires(.codex, 10080, 80))
            precondition(!fires(.claude, 10080, 80, at: 800) && !fires(.claude, 10080, 75, reset: 999))
            precondition(fires(.claude, 10080, 70))
            precondition(fires(.claude, 300, 91, at: 3010, reset: 4000, now: 3010))
            options.claudeShort = 0
            precondition(!fires(.claude, 300, 99, reset: 9000))
            print("Per-window, provider, expiry, reset, cooldown and migration checks passed")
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
        if CommandLine.arguments.contains("--bar") { BarMonitor.shared.preview(model.provider) }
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
