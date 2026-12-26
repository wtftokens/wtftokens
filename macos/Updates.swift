import SwiftUI
#if !PREVIEW
import Sparkle
#endif

enum FeedStatus: Equatable {
    case available, unpublished, unreachable

    // Availability only. Sparkle still downloads and verifies the signed feed.
    static func probe(_ url: URL?, session: URLSession) async -> FeedStatus {
        guard let url, url.scheme == "https" else { return .unreachable }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.httpMethod = "HEAD"
        do {
            let (_, response) = try await session.data(for: request)
            switch (response as? HTTPURLResponse)?.statusCode {
            case 200: return .available
            case 404: return .unpublished
            default: return .unreachable
            }
        } catch {
            return .unreachable
        }
    }

    func message(version: String) -> String? {
        switch self {
        case .available: return nil
        case .unpublished:
            let label = version.components(separatedBy: "-beta.")
            let name = label.count == 2 ? "Beta " + label[1] : "wtftokens " + version
            return "You’re running \(name). Updates aren’t available yet. There’s nothing you need to do."
        case .unreachable:
            return "We couldn’t check for updates right now. Please try again later."
        }
    }
}

// Retain the controller across popover dismissals. No network request at launch.
@MainActor enum Updates {
    #if !PREVIEW
    private static let controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    #endif

    static func check() async -> String? {
        let info = Bundle.main.infoDictionary
        let url = (info?["SUFeedURL"] as? String).flatMap(URL.init(string:))
        let config = URLSessionConfiguration.ephemeral
        config.urlCredentialStorage = nil
        config.httpCookieStorage = nil
        let session = URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        let status = await FeedStatus.probe(url, session: session)
        #if !PREVIEW
        if status == .available {
            NSApp.activate(ignoringOtherApps: true)
            controller.checkForUpdates(nil)
        }
        #endif
        return status.message(version: info?["CFBundleShortVersionString"] as? String ?? "")
    }
}

struct SettingsHeader: View {
    @State private var checking = false
    @State private var message: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Settings").font(.title2.bold())
                Spacer()
                Button {
                    checking = true
                    message = nil
                    Task {
                        message = await Updates.check()
                        checking = false
                    }
                } label: {
                    Label(checking ? "Checking…" : "Check for Updates…", systemImage: "arrow.down.circle")
                        .font(.callout.weight(.medium))
                }
                .disabled(checking)
                .help("Check GitHub for a signed wtftokens release")
            }
            if let message {
                Label(message, systemImage: "info.circle")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}
