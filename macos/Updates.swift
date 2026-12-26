import SwiftUI
#if !PREVIEW
import Sparkle
#endif

// Retain the controller across popover dismissals. No network request at launch.
@MainActor enum Updates {
    #if !PREVIEW
    private static let controller = SPUStandardUpdaterController(
        startingUpdater: true, updaterDelegate: nil, userDriverDelegate: nil)
    #endif

    static func check() {
        #if !PREVIEW
        NSApp.activate(ignoringOtherApps: true)
        controller.checkForUpdates(nil)
        #endif
    }
}

struct UpdateButton: View {
    var body: some View {
        Button(action: Updates.check) {
            Label("Check for Updates…", systemImage: "arrow.down.circle")
                .font(.callout.weight(.medium))
        }
        .help("Check GitHub for a signed wtftokens release")
    }
}
