// Test-only Sparkle user driver. This executable only runs inside the
// disposable fixture, with its own key and loopback server.
@import AppKit;
@import Sparkle;
@interface TestDriver : NSObject <NSApplicationDelegate, SPUUserDriver>
@property(strong) SPUUpdater *updater;
@end

@implementation TestDriver
- (void)applicationDidFinishLaunching:(NSNotification *)note {
    NSBundle *bundle = NSBundle.mainBundle;
    if (![bundle.bundleIdentifier isEqual:@"local.wtftokens.synthetic-test"] ||
        ![bundle.infoDictionary[@"SUFeedURL"] hasPrefix:@"http://127.0.0.1:"]) exit(2);
    if ([bundle.infoDictionary[@"CFBundleVersion"] isEqual:@"2"]) {
        NSURL *marker = [bundle.bundleURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"updated"];
        [NSData.data writeToURL:marker atomically:YES];
        [NSApp terminate:nil];
        return;
    }
    self.updater = [[SPUUpdater alloc] initWithHostBundle:bundle applicationBundle:bundle userDriver:self delegate:nil];
    NSError *error = nil;
    if (![self.updater startUpdater:&error]) {
        NSLog(@"Test startup failed: %@", error.localizedDescription);
        exit(3);
    }
    [self.updater checkForUpdates];
}
- (void)showUpdatePermissionRequest:(SPUUpdatePermissionRequest *)request reply:(void (^)(SUUpdatePermissionResponse *))reply { exit(4); }
- (void)showUserInitiatedUpdateCheckWithCancellation:(void (^)(void))cancel {}
- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem *)item state:(SPUUserUpdateState *)state reply:(void (^)(SPUUserUpdateChoice))reply {
    if (![item.versionString isEqual:@"2"] || ![item.fileURL.host isEqual:@"127.0.0.1"]) exit(5);
    reply(SPUUserUpdateChoiceInstall);
}
- (void)showUpdateReleaseNotesWithDownloadData:(SPUDownloadData *)data {}
- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError *)error { exit(6); }
- (void)showUpdateNotFoundWithError:(NSError *)error acknowledgement:(void (^)(void))ack { exit(7); }
- (void)showUpdaterError:(NSError *)error acknowledgement:(void (^)(void))ack {
    NSLog(@"Test update failed: %@", error);
    exit(8);
}
- (void)showDownloadInitiatedWithCancellation:(void (^)(void))cancel {}
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)len {}
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)len {}
- (void)showDownloadDidStartExtractingUpdate {}
- (void)showExtractionReceivedProgress:(double)progress {}
- (void)showReadyToInstallAndRelaunch:(void (^)(SPUUserUpdateChoice))reply { reply(SPUUserUpdateChoiceInstall); }
- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)terminated retryTerminatingApplication:(void (^)(void))retry {}
- (void)showUpdateInstalledAndRelaunched:(BOOL)relaunched acknowledgement:(void (^)(void))ack { ack(); }
- (void)dismissUpdateInstallation {}
@end
int main(void) {
    @autoreleasepool {
        TestDriver *driver = [TestDriver new];
        NSApplication.sharedApplication.delegate = driver;
        [NSApp run];
        return 0;
    }
}
