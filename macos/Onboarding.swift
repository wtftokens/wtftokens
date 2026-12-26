import SwiftUI
import ServiceManagement

enum FirstRun {
    static let key = "completedWelcome"
    static func needsSetup(defaults: UserDefaults, existingMonitor: Bool, loginEnabled: Bool) -> Bool {
        if defaults.bool(forKey: key) { return false }
        // Existing installations already made these choices before the welcome screen existed.
        if existingMonitor || loginEnabled || defaults.object(forKey: "hideTitles") != nil {
            defaults.set(true, forKey: key)
            return false
        }
        return true
    }

    static func finish(defaults: UserDefaults, titles: Bool) {
        defaults.set(!titles, forKey: "hideTitles")
        defaults.set(true, forKey: key)
    }

    static func onInstaller(_ url: URL) -> Bool {
        url.pathComponents.contains("AppTranslocation") ||
            (try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey]).volumeIsReadOnly) == true
    }

    static func hasSessionsFolder() -> Bool {
        let fm = FileManager.default
        let home = ProcessInfo.processInfo.environment["CODEX_HOME"].map { URL(fileURLWithPath: $0) }
            ?? fm.homeDirectoryForCurrentUser.appendingPathComponent(".codex")
        let folder = home.appendingPathComponent("sessions")
        return (try? folder.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            && fm.isReadableFile(atPath: folder.path)
    }
}

struct Welcome: View {
    @State var found: Bool
    let complete: () -> Void
    @State private var login = false
    @State private var alerts = false
    @State private var names = false
    @State private var saving = false
    @State private var note: String?

    private func choice(_ title: String, _ hint: String, _ value: Binding<Bool>) -> some View {
        Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).fontWeight(.semibold)
                Text(hint).font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
            }.frame(maxWidth: .infinity, alignment: .leading)
        }.toggleStyle(.switch)
    }

    private func start() {
        if note != nil { complete(); return }
        saving = true
        Task { @MainActor in
            var messages = [String]()
            if login {
                do {
                    try SMAppService.mainApp.register()
                    if SMAppService.mainApp.status != .enabled {
                        messages.append("Approve wtftokens in System Settings → Login Items.")
                    }
                } catch { messages.append("Open at login couldn’t be enabled. Retry in Settings.") }
            }
            if alerts && found {
                do {
                    try await Task.detached { try Monitor.apply(AlertOptions(arguments: ["--notify"])) }.value
                } catch { messages.append("Alerts couldn’t start. Retry in Settings.") }
            }
            FirstRun.finish(defaults: .standard, titles: names)
            saving = false
            if messages.isEmpty { complete() }
            else { note = messages.joined(separator: " ") }
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 8) {
                    Image(nsImage: Brand.menuIcon()).renderingMode(.template)
                    Text("wtftokens").font(.system(size: 16, weight: .bold, design: .rounded))
                }
                Text("Where did my tokens go?").font(.system(size: 28, weight: .bold, design: .rounded))
                Text("See which Codex chats use the most and get a heads-up before your allowance runs low.")
                    .font(.body).foregroundStyle(.white.opacity(0.85)).fixedSize(horizontal: false, vertical: true)
            }.padding(22).frame(maxWidth: .infinity, alignment: .leading)
                .foregroundStyle(.white).background(AllowanceSurface())

            HStack(spacing: 12) {
                Image(systemName: found ? "checkmark.circle.fill" : "clock").font(.title2)
                VStack(alignment: .leading, spacing: 3) {
                    Text(found ? "Codex folder found" : "Waiting for Codex").fontWeight(.semibold)
                    Text(found ? "Usage stays on this Mac. No account needed." : "Start a chat in Codex, then check again. You can also finish setup now.")
                        .font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }
                if !found {
                    Spacer()
                    Button("Check again") { found = FirstRun.hasSessionsFolder() }
                }
            }
            VStack(spacing: 13) {
                choice("Open at login", "Keep the W in your menu bar.", $login)
                Divider()
                choice("Show chat names", "Use saved Codex titles instead of project names.", $names)
                Divider()
                choice("Send background alerts", found
                       ? "Warn me at 10% left or during heavy use, even after I quit. Alerts start at login."
                       : "Available in Settings after your first Codex chat.", $alerts).disabled(!found)
            }.insetSurface().disabled(saving || note != nil)
            if let note { Text(note).font(.callout).fixedSize(horizontal: false, vertical: true) }
            else {
                HStack(spacing: 7) {
                    Image(nsImage: Brand.menuIcon()).renderingMode(.template)
                    Text("Click the W in the menu bar to see usage or change settings.")
                        .font(.callout).foregroundStyle(Ink.muted).fixedSize(horizontal: false, vertical: true)
                }
            }
            Button(action: start) {
                HStack {
                    Text(saving ? "Setting up…" : "Open my menu").fontWeight(.semibold)
                    Image(systemName: "arrow.up.right")
                }.frame(maxWidth: .infinity).padding(.vertical, 12)
                    .foregroundStyle(Ink.inverse).background(Ink.text.gradient, in: RoundedRectangle(cornerRadius: 12))
            }.buttonStyle(.plain).keyboardShortcut(.defaultAction).disabled(saving)
        }.padding(24).frame(width: 466).fixedSize(horizontal: false, vertical: true)
            .foregroundStyle(Ink.text).tint(Ink.text).background(Ink.page).grayscale(1)
    }
}
