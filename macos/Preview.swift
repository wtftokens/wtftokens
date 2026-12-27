#if PREVIEW
import SwiftUI

@main @MainActor struct Preview {
    static var exampleSpike: BarNotice {
        let burst = ChatBurst(tokens: 186000, id: "12345678-1234-4321-8123-000000000001",
                              title: "Plan a weekend in Kyoto", helper: false, reason: "unusual")
        return .chat(.codex, burst: burst, sustained: false)
    }

    static func verifyReminders(_ quota: ClaudeQuota) throws {
        let now = 1000000
        let plan = ChatBudget(id: UUID().uuidString.lowercased(), start: 999999000, limit: 5, reset: now + 60, started: 0)
        for provider in Provider.allCases {
            let files = provider == .claude ? quota : ClaudeQuota(settings: quota.folder.appendingPathComponent("hooks.json"),
                                                                  folder: quota.folder, executable: quota.executable)
            let service = Reminders(source: provider, files: files)
            func reply(_ event: String, _ id: String, at: Int = 1000000) throws -> Data? {
                let input = try JSONSerialization.data(withJSONObject: ["session_id": id, "hook_event_name": event, "prompt": "private-value"])
                return try service.respond(input, now: at)
            }
            try service.sync([plan], reached: plan)
            precondition(!service.enabled)
            try service.set(true)
            precondition(service.enabled && quota.state == .connected)
            for event in ["PostToolUse", "UserPromptSubmit"] {
                let rapid = event == "PostToolUse"
                try service.sync([plan], reached: plan, rapid: rapid)
                try service.sync([plan])
                let wrong = try reply(event, UUID().uuidString)
                let unsupported = try reply("Stop", plan.id)
                let output = try reply(event, plan.id)!
                let result = try JSONSerialization.jsonObject(with: output) as! [String: [String: String]]
                let repeated = try reply(event, plan.id)
                precondition(wrong == nil && unsupported == nil && repeated == nil)
                precondition(result.count == 1 && result["hookSpecificOutput"]?["hookEventName"] == event)
                precondition(result["hookSpecificOutput"]?["additionalContext"]?.contains("5%") == true)
                let advice = result["hookSpecificOutput"]!["additionalContext"]!
                precondition(advice.contains("half this budget") == rapid)
                precondition(advice.contains("avoid unnecessary retries") != rapid)
                precondition(!String(decoding: output, as: UTF8.self).contains("private-value"))
            }
            try service.sync([plan], reached: plan)
            let expired = try reply("PostToolUse", plan.id, at: plan.reset)
            try service.sync([plan], reached: plan)
            try service.sync([])
            let removed = try reply("PostToolUse", plan.id)
            try service.sync([plan], reached: plan)
            try service.set(false)
            let disabled = try reply("PostToolUse", plan.id)
            precondition(expired == nil && removed == nil && disabled == nil && !service.enabled && quota.state == .connected)
            if provider == .codex {
                let custom = Data(#"{"hooks":{"Stop":[]}}"#.utf8)
                try custom.write(to: files.settings)
                precondition((try? service.set(true)) == nil && !service.enabled)
                let after = try Data(contentsOf: files.settings)
                precondition(after == custom)
            }
        }
        print("Shadow default, one-time context, removal, expiry, opt-out and hook isolation passed")
    }

    static func main() throws {
        if CommandLine.arguments.contains("--verify-budgets") {
            let id = "12345678-1234-4321-8123-000000000001"
            let now = Int(Date().timeIntervalSince1970)
            let suite = "local.wtftokens.check." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let plan = ChatBudget(id: id, start: (now - 1340) * 1000, limit: 5, reset: now + 3600, started: 0)
            for provider in Provider.allCases {
                var gate = BudgetGate()
                var options = AlertOptions()
                options.bursts = true
                options.claude = true
                let hit = BudgetReading(used: 5, shared: 2, crossed: now * 1000, partial: true, ended: false, updated: now)
                let overlap = BudgetReading(used: 4, shared: 5, crossed: nil, partial: false, ended: false, updated: now)
                func send(_ reading: BudgetReading?, names: Bool = true) -> BarNotice? {
                    gate.accept(plan, reading, provider: provider, title: "Test trip", options: options, names: names)
                }
                precondition(send(nil) == nil && send(overlap) == nil)
                let key = BudgetGate.key(provider)
                gate.save([plan, plan], for: provider, in: defaults)
                var restored = BudgetGate()
                precondition(restored.restore(provider, from: defaults, now: now) == [plan])
                precondition(restored.pending(plan))
                let notice = send(hit)!
                gate.save([plan], for: provider, in: defaults)
                precondition(restored.restore(provider, from: defaults, now: now) == [plan])
                precondition(!restored.pending(plan))
                precondition(restored.restore(provider, from: defaults, now: plan.reset).isEmpty)
                precondition(defaults.object(forKey: key) == nil)
                defaults.set(Data("bad".utf8), forKey: key)
                precondition(restored.restore(provider, from: defaults, now: now).isEmpty)
                gate.save([plan], for: provider, in: defaults)
                precondition(notice.budget && notice.warning == "5% budget reached" && notice.destination == id)
                precondition(notice.title == "Test trip" && send(hit) == nil)
                var history = AlertHistory()
                precondition(history.record(notice, at: Date()))
                history.hideNames()
                precondition(history.entries.first?.notice.title == "Chat budget")
                history.toggleMute(notice, at: Date())
                precondition(!history.record(notice, at: Date()))
                gate.remove(plan)
                precondition(send(hit, names: false)?.title == "Chat budget")
                gate.remove(plan)
                options.bursts = false
                precondition(send(hit) == nil)
                gate.remove(plan)
                options.bursts = true
                precondition(send(.init(used: 5, shared: 0, crossed: now * 1000, partial: false, ended: true, updated: now)) == nil)
                precondition(gate.pending(plan))
                gate.save([plan], for: provider, in: defaults)
                var recovered = BudgetGate()
                precondition(recovered.restore(provider, from: defaults, now: now) == [plan])
                precondition(recovered.pending(plan))
                precondition(send(hit) != nil && send(hit) == nil)
                let result = try readSnapshot(.all, provider: provider, plans: [plan])
                precondition(result.budgets?.count == 1)
                if provider == .codex {
                    precondition(result.budgets?[0]?.used == 8 && result.budgets?[0]?.crossed != nil)
                } else {
                    precondition(result.budgets?[0]?.updated == nil)
                }
            }
            let restart = Model()
            restart.restoreBudgets(from: defaults)
            let changedWeek = Snapshot.Window(reading: .init(minutes: 10080, used: 0,
                reset: Double(plan.reset + 3600), at: Double(now)), expired: false)
            let stale = BudgetReading(used: 1, shared: 0, crossed: nil, partial: true, ended: true, updated: now)
            for source in Provider.allCases {
                restart.provider = source
                for reading in [nil, stale] {
                    let report = Snapshot(budgets: [reading], forecast: nil, windows: [changedWeek],
                                          chats: [], alerts: [], active: 0, partial: true)
                    restart.check(report, source, [plan])
                    precondition(restart.plans == [plan])
                }
            }
            restart.provider = .codex
            precondition(restart.plans == [plan])
            restart.removeBudget(id)
            let update = Model()
            update.restoreBudgets(from: defaults)
            update.provider = .codex
            precondition(update.plans.isEmpty)
            update.provider = .claude
            precondition(update.plans == [plan])
            update.expireBudgets(at: plan.reset)
            precondition(!update.hasBudgets && defaults.data(forKey: BudgetGate.key(.claude)) == nil)
            print("Budget pipes, storage, deduplication, removal and expiry passed")
            return
        }
        if CommandLine.arguments.contains("--verify-away") {
            var options = AlertOptions()
            precondition(!options.awayEnabled && !options.enabled)
            options.away = true
            precondition(options.enabled && options.arguments == ["menu-watch", "--away", "50000"])
            var mode = AwayMode()
            func poll(_ now: Double, _ at: Double, idle: Double? = 700, reason: String? = "unusual") {
                let work = AwayFrame.Work(root: 1, thread: 2, at: at, tokens: 200000, reason: reason, title: "Example")
                mode.observe(.init(sampled: now, codex: [work], claude: [work]), now: now, idle: idle)
            }
            poll(900, 900, idle: 599)
            precondition(mode.current == nil)
            poll(1000, 999)
            precondition(mode.current?.chats.count == 0)
            poll(1005, 1005)
            poll(1020, 1005)
            poll(1035, 1005)
            precondition(mode.current?.flagged.isEmpty == true)
            poll(1040, 1040)
            poll(1045, 1045)
            precondition(mode.current?.flagged.count == 2 && mode.current?.findings.count == 2)
            poll(1050, 1050, idle: 0)
            precondition(mode.current == nil && mode.latest?.findings.first?.helper == true)
            mode.hideNames()
            precondition(mode.latest?.findings.first?.title == nil)
            precondition(mode.unread)
            mode.markRead()
            precondition(!mode.unread)
            mode.prune(1045 + 86400)
            precondition(mode.latest == nil)
            poll(2000, 2000)
            poll(2040, 2040)
            precondition(mode.latest?.interrupted == true && mode.current?.flagged.isEmpty == true)
            poll(2050, 2050, reason: nil)
            poll(2060, 2060, reason: "retry")
            poll(2070, 2070, idle: nil)
            precondition(mode.unavailable && mode.current == nil && mode.latest?.flagged.isEmpty == true)
            print("Away opt-in, boundary, fresh evidence, helper grouping, provider isolation, privacy, return and gaps passed")
            return
        }
        if CommandLine.arguments.contains("--verify-smart") {
            func checkWarning(_ notice: BarNotice, _ label: String) {
                let line = notice.bannerDetail
                precondition(String(line.characters) == notice.detail)
                let highlighted = line.runs.filter { $0.foregroundColor != nil }
                precondition(highlighted.count == 1 && String(line[highlighted[0].range].characters) == label)
            }
            checkWarning(exampleSpike, "Above usual")
            let legacy = AlertOptions(arguments: ["--notify", "--with-claude"])
            var options = try JSONDecoder().decode(AlertOptions.self, from: JSONEncoder().encode(legacy))
            precondition(options.arguments.contains("--smart") && options.dropsEnabled)
            options.claudeWeek = 10
            func simulate(_ provider: Provider, interruption: String = "") -> [BarNotice] {
                var detector = DropDetector()
                var notices = [BarNotice]()
                for tick in stride(from: 0, through: 200, by: 5) {
                    let now = Double(tick + 10000)
                    if interruption == "sleep" && (25...60).contains(tick) { continue }
                    let at = tick < 10 ? 10000.0 : tick < 20 ? 10010 : tick < 105 ? 10020 : 10105
                    let reset = interruption == "reset" && tick >= 20 ? 13000.0 : 12000
                    let reading = Snapshot.Window.Reading(minutes: provider == .claude ? 10080 : 300,
                        used: tick < 10 ? 20 : tick < 20 ? 23 : tick < 105 ? 26 : 32,
                        reset: interruption == "expired" ? now : reset,
                        at: interruption == "stale" ? at - 200 : at)
                    if let notice = detector.check(provider, rows: tick == 40 && interruption == "missing" ? [] : [reading],
                        idle: tick != 45 || interruption != "busy", now: now, options: options,
                        limitAlert: tick == 45 && interruption == "limit") {
                        precondition(tick == 80 && notice.dropTime != nil)
                        checkWarning(notice, "No matching work")
                        notices.append(notice)
                    }
                    if !interruption.isEmpty && tick == 100 { break }
                }
                return notices
            }
            for provider in Provider.allCases {
                precondition(simulate(provider).count == 1)
                for reason in ["reset", "sleep", "expired", "busy", "missing", "stale", "limit"] {
                    precondition(simulate(provider, interruption: reason).isEmpty)
                }
            }
            options.claudeWeek = 0
            precondition(simulate(.claude).isEmpty)
            options.drops = false
            precondition(simulate(.codex).isEmpty)
            options.smart = false
            options.sustained = true
            precondition(!options.arguments.contains("--smart") && options.arguments.contains("--sustained"))
            print("Smart defaults, grace, quiet coverage, cooldown, invalid readings and opt-outs passed")
            return
        }
        if CommandLine.arguments.contains("--verify-history") {
            let now = Date()
            var history = AlertHistory()
            let burst = ChatBurst(tokens: 75000, id: "12345678-1234-4321-8123-000000000001", title: "Trip planner", helper: true)
            let a = BarNotice.chat(.codex, burst: burst, sustained: false)
            let b = BarNotice.chat(.claude, burst: burst, sustained: false)
            var preview = a
            preview.preview = true
            precondition(!history.record(preview, at: now))
            for n in [a, b, a] { precondition(history.record(n, at: now)) }
            precondition(history.entries.count == 2 && history.unread == 2)
            history.markRead()
            precondition(history.unread == 0)
            history.toggleMute(a, at: now)
            precondition(!history.record(a, at: now) && history.record(b, at: now))
            history.hideNames()
            precondition(history.entries.allSatisfy { $0.notice.title != "Trip planner" && $0.notice.destination == a.destination })
            for _ in 0..<6 {
                let quota = BarNotice(provider: .codex, title: "Weekly", detail: "10% left")
                precondition(history.record(quota, at: now))
            }
            precondition(history.entries.count == 5)
            history.clear()
            precondition(history.entries.isEmpty && history.isMuted(a, at: now))
            precondition(history.record(a, at: now.addingTimeInterval(1800)))
            history.prune(now.addingTimeInterval(88200))
            precondition(history.entries.isEmpty)
            let monitor = BarMonitor()
            var counts = [Int]()
            monitor.badge = { counts.append($0) }
            monitor.enqueue(a)
            monitor.enqueue(b)
            precondition(monitor.unread == 2 && counts == [1, 2])
            monitor.dismiss()
            precondition(monitor.current?.provider == .codex)
            monitor.toggleMute(a)
            precondition(monitor.current?.provider == .claude)
            monitor.markHistoryRead()
            precondition(monitor.unread == 0 && counts.last == 0)
            monitor.preview(.codex)
            precondition(monitor.current?.preview == true && monitor.history.entries.count == 2)
            monitor.namesChanged()
            precondition(monitor.history.entries.allSatisfy { $0.notice.title == "Heavy chat activity" })
            monitor.clearHistory()
            monitor.stop()
            precondition(monitor.current == nil && monitor.history.entries.isEmpty)
            print("History, deduplication, privacy, mute, read state, cap and expiry passed")
            return
        }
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
            precondition(rows.count == 3 && rows.allSatisfy { Set($0.keys) == ["at","minutes","reset","used"] })
            let rise = Data(#"{"rate_limits":{"seven_day":{"used_percentage":29,"resets_at":1200000}}}"#.utf8)
            for at in 1000002...1000004 { _ = try q.capture(rise, now: Int64(at)) }
            let readings = try JSONDecoder().decode([Snapshot.Window.Reading].self, from: Data(contentsOf: q.history))
            precondition(readings.filter { $0.minutes == 10080 }.map { $0.at } == [1000000, 1000001, 1000002, 1000004])
            try verifyReminders(q)
            try q.setConnected(false)
            let restored = try JSONSerialization.jsonObject(with: Data(contentsOf: q.settings)) as! [String: Bool]
            precondition(restored == ["other":true] && !FileManager.default.fileExists(atPath: q.history.path))
            // Never follow redirects through local files or recursively remove a directory.
            let fm = FileManager.default
            try fm.createDirectory(at: q.history, withIntermediateDirectories: true)
            let marker = q.history.appendingPathComponent("keep")
            try custom.write(to: marker)
            precondition((try? q.setConnected(true)) == nil && fm.fileExists(atPath: marker.path))
            try fm.removeItem(at: q.history)
            try fm.createSymbolicLink(at: q.history, withDestinationURL: q.settings)
            precondition((try? q.setConnected(true)) == nil)
            try fm.removeItem(at: q.history)
            try q.setConnected(true)
            try fm.createSymbolicLink(at: q.history, withDestinationURL: q.settings)
            precondition(q.input() == nil && (try? q.capture(payload, now: 1000000)) == nil)
            try fm.removeItem(at: q.history)
            _ = try q.capture(payload, now: 1000000)
            precondition(q.latestReadings().count == 2)
            let permissions = try fm.attributesOfItem(atPath: q.history.path)
            precondition(permissions[.posixPermissions] as? Int == 0o600)
            try q.setConnected(false)
            try fm.removeItem(at: q.settings)
            try fm.createSymbolicLink(at: q.settings, withDestinationURL: q.history)
            precondition(q.state == .unavailable)
            try fm.removeItem(at: q.settings)
            try Data(repeating: 32, count: 1_048_577).write(to: q.settings)
            precondition(q.state == .unavailable)
            try Data("[]".utf8).write(to: q.settings)
            precondition(q.state == .unavailable)
            try fm.removeItem(at: q.settings)
            try q.setConnected(true)
            precondition(q.state == .connected)
            try q.setConnected(false)
            print("Claude connection and quota checks passed")
            return
        }
        if CommandLine.arguments.contains("--verify-monitor") {
            let profile = ActivityFrame.Profile(periods: 24, days: 3, high: 90000, median: 60000)
            precondition(profile.label(50000) == profile.label(120000))
            let cold = ActivityFrame.Profile(periods: 1, days: 1, high: 0, median: 0)
            precondition(cold.label(50000).contains("Learning"))
            let day = Date(timeIntervalSince1970: 172800)
            var utc = Calendar(identifier: .gregorian)
            utc.timeZone = TimeZone(secondsFromGMT: 0)!
            precondition(Period.yesterday.bounds(at: day, calendar: utc) == (86400,172800))
            let navigation = Model()
            navigation.openUsage(.week)
            precondition(navigation.explaining && navigation.period == .week)
            navigation.explaining = false
            precondition(navigation.period == .today)
            navigation.openUsage(.recent)
            precondition(navigation.explaining && navigation.period == .recent)
            let weeklyJSON = #"{"previous":80000,"previous_helpers":5000,"headline":"25% more tokens","detail":"Example"}"#
            let weekly = try JSONDecoder().decode(Snapshot.Weekly.self, from: Data(weeklyJSON.utf8))
            precondition(weekly.previous == 80000 && weekly.previous_helpers == 5000)
            precondition(Period.week.bounds(at: day, calendar: utc) == (172801 - 604800,172801))
            precondition(Period.today.bounds(at: day, calendar: utc) == (172800,172801))
            precondition(Period.recent.bounds(at: day, calendar: utc) == (169201,172801))
            precondition(Period.all.bounds(at: day, calendar: utc) == (0,172801))
            let suite = "test.wtftokens." + UUID().uuidString
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }
            let boundary = AlertOptions(arguments: ["--notify","--warn-at",String(Int.min),"--session-tokens","-1"])
            precondition(boundary.codexShort == 100 && boundary.tokens == 50000)
            precondition(boundary.threshold(for: .claude, minutes: 60) == 0)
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
        let weekly = CommandLine.arguments.contains("--weekly")
        let t = Date().timeIntervalSince1970
        model.settings = CommandLine.arguments.contains("--settings")
        model.reviewing = CommandLine.arguments.contains("--review")
        let budgets = CommandLine.arguments.contains("--budgets")
        model.snapshot = Snapshot(forecast: .init(daily_budget: 19.7, daily_rate: 24, runs_out: t+262800), windows: CommandLine.arguments.contains("--connect") ? [] : [.init(reading: .init(minutes: 300, used: 61, reset: t+9000, at: t-48), expired: false), .init(reading: .init(minutes: 10080, used: 27, reset: t+320000, at: t-48), expired: false)],
            chats: [.init(previous_work: weekly ? 53000 : nil, destination: budgets ? "12345678-1234-4321-8123-000000000001" : nil, project: "Garden planner", started: t-3770, work: 73000, reused: 740000, helpers: 21500, active: true, retries: 1, peak: 65000, peak_at: t-124, helper_peak: false),
                    .init(previous_work: weekly ? 27000 : nil, project: "Summer trip", started: t-9100, work: 27000, reused: 100000, helpers: 0, active: false, retries: 0, peak: 10000, peak_at: t-8100, helper_peak: false)],
            alerts: [], active: 1, partial: !weekly)
        if budgets, let data = model.snapshot {
            model.previewBudget(data.chats[0])
        }
        let usage = weekly || budgets || CommandLine.arguments.contains("--usage")
        if usage {
            model.openUsage(weekly ? .week : .recent)
            if weekly {
                model.snapshot?.weekly = .init(previous: 80000, previous_helpers: 5000, headline: "25% more tokens",
                                               detail: "Most of the increase came from work chats handed off to helpers.")
            } else if model.provider == .codex {
                model.snapshot?.comparison = [.init(minutes: 10080, used: 19, reset: t+320000, at: t-1848), .init(minutes: 10080, used: 27, reset: t+320000, at: t-48)]
            }
        }
        if CommandLine.arguments.contains("--history") {
            model.inbox = true
            let monitor = BarMonitor.shared
            let burst = ChatBurst(tokens: 72000, id: "12345678-1234-4321-8123-000000000001", title: "Plan a weekend in Kyoto", helper: false)
            monitor.enqueue(.chat(.claude, burst: burst, sustained: false))
            monitor.enqueue(BarNotice(provider: .codex, title: "Weekly · 10% left", detail: "Resets Friday at 9:00 AM · View allowance"))
        }
        let welcome = CommandLine.arguments.contains("--welcome")
        let missing = CommandLine.arguments.contains("--missing")
        if CommandLine.arguments.contains("--bar") { BarMonitor.shared.preview(model.provider) }
        let alerts = CommandLine.arguments.contains("--alerts")
        let pair = VStack(spacing: 14) {
            AlertBar(notice: exampleSpike, open: {}, dismiss: {})
            AlertBar(notice: .drop(.codex, title: "5-hour allowance fell 7 points", time: "Now"), open: {}, dismiss: {})
        }.frame(width: 374).padding(14)
        let away = CommandLine.arguments.contains("--away")
        var report = AwayMode.Report(start: t - 2100)
        report.chats = [.init(provider: .codex, label: 1), .init(provider: .claude, label: 1)]
        report.flagged = [.init(provider: .codex, label: 1)]
        report.findings = [.init(provider: .codex, reason: "retry", tokens: 122000, helper: false, title: "Plan a weekend in Kyoto")]
        let card = AwaySummary(report: report).padding(18).frame(width: 374).background(Ink.page)
        let content = away ? AnyView(card) : alerts ? AnyView(pair) : welcome ? AnyView(Welcome(found: !missing, complete: {})) : AnyView(Panel(model: model))
        let view = NSHostingView(rootView: content)
        view.appearance = NSApp.appearance
        view.frame.size = view.fittingSize
        view.layoutSubtreeIfNeeded()
        let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds)!
        view.cacheDisplay(in: view.bounds, to: bitmap)
        let name = budgets ? "budgets" : weekly ? "week-preview" : away ? "away-preview" : alerts ? "alert-pair" : model.inbox ? "history" : usage ? (model.provider == .claude ? "claude-usage" : "usage") : model.feedback ? "feedback" : model.provider == .claude ? "claude" : welcome ? (missing ? "waiting" : "welcome") : model.settings ? "settings" : model.reviewing ? "review" : "menu-preview"
        let suffix = dark ? "-dark" : ""
        let path = "target/\(name)\(suffix).png"
        try bitmap.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: path))
    }
}
#endif
