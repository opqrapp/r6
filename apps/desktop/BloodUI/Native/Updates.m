#import <Foundation/Foundation.h>

uint64_t dp_update_bytes(uint64_t amount, uint8_t *out, size_t capacity) {
    NSString *label = [NSByteCountFormatter stringFromByteCount:(int64_t)MIN(amount, (uint64_t)INT64_MAX)
                                                    countStyle:NSByteCountFormatterCountStyleFile];
    NSData *data = [label dataUsingEncoding:NSUTF8StringEncoding];
    if (data.length <= capacity) [data getBytes:out length:data.length];
    return data.length;
}

#if defined(R6_RELEASE) || defined(R6_DEV_UPDATE_PREVIEW)
#import "UpdateEvents.h"

typedef NS_ENUM(uint64_t, UpdateReply) {
    NoAction, Check, Install, Dismiss, Skip, Cancel, Channel, Automatic, Hold, Alert, RetryQuit,
    DownloadPreview, RestartPreview
};
#endif

#if defined(R6_BLOOD_UNIT)
// Drive the real poll and pointer paths without a live updater or a window.
static _Thread_local uint64_t fixtureSession, fixtureCommand;

uint64_t dp_update_fixture(uint64_t session) {
    uint64_t last = fixtureCommand;
    fixtureSession = session;
    fixtureCommand = 0;
    return last;
}

uint64_t dp_update_session(uint64_t op, bool dirty) {
    (void)dirty;
    if (fixtureSession && op) fixtureCommand = op;
    return fixtureSession;
}
#elif !defined(R6_RELEASE)
#if defined(R6_DEV_UPDATE_PREVIEW)
#import "outline.h"
#import "CommandCodes.h"
#import "DevUpdatePreview.h"

extern void requestPreviewRestart(void);

static HGDevUpdatePreview *preview;
static uint64_t previewSession;
static const uint64_t previewFlag = 1 << 5;

bool canRestartPreview(void) {
    return previewSession && hg_update_flag(previewSession, 7) && [preview fileForRestart] != nil;
}

void previewRestartFailed(NSString *reason) {
    if (!previewSession || !hg_update_flag(previewSession, 7)) return;
    NSData *data = [reason dataUsingEncoding:NSUTF8StringEncoding];
    hg_update_event(previewSession, PreviewRestartFailed, 0, data.bytes, data.length, previewFlag);
}

void dp_updates_start(uint64_t editor) {
    (void)editor;
    NSBundle *bundle = NSBundle.mainBundle;
    if (previewSession || ![[bundle objectForInfoDictionaryKey:@"R6TestBetaUpdates"] boolValue]) return;
    NSDictionary *settings = @{
        @"product": @"dotbeam Dev", @"beta": @YES, @"server": @0, @"address": @"",
        @"version": [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"",
        @"build": [bundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @""
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:settings options:0 error:NULL];
    previewSession = hg_update_open(data.bytes, data.length);
    if (!previewSession) return;
    hg_update_event(previewSession, Refresh, 0, NULL, 0, previewFlag);
    uint8_t bytes[128];
    size_t length = hg_update_feed(previewSession, bytes, sizeof(bytes));
    if (!length || length > sizeof(bytes)) return;
    NSString *feed = [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
    preview = [HGDevUpdatePreview new];
    preview.cache = [NSFileManager.defaultManager URLsForDirectory:NSCachesDirectory inDomains:NSUserDomainMask].firstObject;
    preview.identifier = bundle.bundleIdentifier;
    preview.hold = ^BOOL{ return hg_update_flag(previewSession, 6); };
    preview.publish = ^(UpdateEvent event, uint64_t value, NSData *data) {
        hg_update_event(previewSession, event, value, data.bytes, data.length, previewFlag);
    };
    [preview start:[NSURL URLWithString:feed] configuration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
}

void dp_updates_stop(void) {
    [preview stop];
    preview = nil;
    if (previewSession) hg_update_close(previewSession);
    previewSession = 0;
}

uint64_t dp_update_session(uint64_t op, bool dirty) {
    if (op == Refresh) return previewSession;
    if (!previewSession || (op != HGDownloadPreview && op != HGRestartPreview && op != HGCancelDownload)) return 0;
    UpdateReply action = hg_update_event(previewSession, op, 0, NULL, 0, previewFlag | (dirty << 4));
    switch (action) {
        case DownloadPreview: [preview download]; break;
        case Cancel: [preview cancel]; break;
        case RestartPreview: if (canRestartPreview()) requestPreviewRestart(); break;
        default: break;
    }
    return previewSession;
}
#else
uint64_t dp_update_session(uint64_t op, bool dirty) {
    (void)op;
    (void)dirty;
    return 0;
}
#endif
#else
#import "InputView.h"
#import "ProfilerCounters.h"
#import <Sparkle/Sparkle.h>
#import "UpdateSchedule.h"

extern uint64_t dp_update_server(uint8_t *address, size_t capacity);
static NSString *const betaKey = @"r6.updates.includesBeta";

@interface HGUpdateDriver : NSObject <SPUUserDriver, SPUUpdaterDelegate>
@property(nonatomic) uint64_t session;
@property(nonatomic) uint64_t editor;
@property(nonatomic) BOOL dispatching;
@property(nonatomic) BOOL dirty;
@property(nonatomic, strong) SPUUpdater *updater;
@property(nonatomic, strong) NSTimer *checkTimer;
@property(nonatomic, copy) void (^reply)(SPUUserUpdateChoice);
@property(nonatomic, copy) void (^cancel)(void);
@property(nonatomic, copy) void (^retryQuit)(void);
@end

static HGUpdateDriver *driver;

@implementation HGUpdateDriver
- (UpdateReply)event:(uint64_t)event value:(uint64_t)value data:(NSData *)data {
    BOOL dirty = self.dispatching ? self.dirty : hg_query(self.editor, HGDirty) != 0;
    uint64_t flags = self.updater.sessionInProgress | (self.updater.canCheckForUpdates << 1) |
        (self.updater.allowsAutomaticUpdates << 2) | (self.updater.automaticallyDownloadsUpdates << 3) |
        (dirty << 4);
    return hg_update_event(self.session, event, value, data.bytes, data.length, flags);
}

- (UpdateReply)event:(uint64_t)event {
    return [self event:event value:0 data:nil];
}

- (void)sendChoice:(UpdateReply)action {
    void (^reply)(SPUUserUpdateChoice) = self.reply;
    void (^cancel)(void) = self.cancel;
    if (!hg_update_flag(self.session, 3)) self.reply = nil;
    if (!hg_update_flag(self.session, 4)) self.cancel = nil;
    switch (action) {
        case Check: [self.updater checkForUpdates]; break;
        case Install: if (reply) reply(SPUUserUpdateChoiceInstall); break;
        case Dismiss: if (reply) reply(SPUUserUpdateChoiceDismiss); break;
        case Skip: if (reply) reply(SPUUserUpdateChoiceSkip); break;
        case Cancel: if (cancel) cancel(); break;
        case RetryQuit: if (self.retryQuit) self.retryQuit(); break;
        case Channel:
            [NSUserDefaults.standardUserDefaults setBool:hg_update_flag(self.session, 1) forKey:betaKey];
            [self.updater resetUpdateCycleAfterShortDelay];
            break;
        case Automatic: self.updater.automaticallyDownloadsUpdates = hg_update_flag(self.session, 5); break;
        default: break;
    }
}

- (NSString *)feedURLStringForUpdater:(SPUUpdater *)updater {
    uint8_t bytes[128];
    size_t n = hg_update_feed(self.session, bytes, sizeof(bytes));
    return n && n <= sizeof(bytes) ? [[NSString alloc] initWithBytes:bytes length:n encoding:NSUTF8StringEncoding] : nil;
}

- (NSSet<NSString *> *)allowedChannelsForUpdater:(SPUUpdater *)updater {
    return hg_update_flag(self.session, 1) ? [NSSet setWithObject:@"beta"] : [NSSet set];
}

- (BOOL)updater:(SPUUpdater *)updater shouldDownloadReleaseNotesForUpdate:(SUAppcastItem *)item { return NO; }

static NSData *versionData(SUAppcastItem *item) {
    return [NSJSONSerialization dataWithJSONObject:@{@"number":item.displayVersionString, @"build":item.versionString,
                                                       @"channel":item.channel ?: @""} options:0 error:nil];
}

// Automatic downloads bypass SPUUserDriver's progress and cancellation callbacks.
- (void)updater:(SPUUpdater *)updater willDownloadUpdate:(SUAppcastItem *)item withRequest:(NSMutableURLRequest *)request {
    if (!item.isInformationOnlyUpdate && item.signingValidationStatus != SPUAppcastSigningValidationStatusFailed) {
        [self event:Transfer value:0 data:versionData(item)];
    }
}

- (void)updater:(SPUUpdater *)updater didDownloadUpdate:(SUAppcastItem *)item {
    [self event:Recorded value:[item.channel isEqualToString:@"beta"] data:nil];
}

- (BOOL)updater:(SPUUpdater *)updater willInstallUpdateOnQuit:(SUAppcastItem *)item
        immediateInstallationBlock:(void (^)(void))immediate {
    [self sendChoice:[self event:Scheduled value:0 data:versionData(item)]];
    return NO;
}

- (void)updater:(SPUUpdater *)updater didAbortWithError:(NSError *)error {
    BOOL none = [error.domain isEqualToString:SUSparkleErrorDomain] && error.code == SUNoUpdateError;
    [self sendChoice:[self event:Aborted value:none data:[error.localizedDescription dataUsingEncoding:NSUTF8StringEncoding]]];
}

- (void)showUpdatePermissionRequest:(SPUUpdatePermissionRequest *)request reply:(void (^)(SUUpdatePermissionResponse *))reply {
    reply([[SUUpdatePermissionResponse alloc] initWithAutomaticUpdateChecks:YES sendSystemProfile:NO]);
}

- (void)showUserInitiatedUpdateCheckWithCancellation:(void (^)(void))cancel { [self event:Checking]; }

- (void)showUpdateFoundWithAppcastItem:(SUAppcastItem *)item state:(SPUUserUpdateState *)state
                                reply:(void (^)(SPUUserUpdateChoice))reply {
    UpdateEvent event = Rejected;
    if (!item.isInformationOnlyUpdate && item.signingValidationStatus != SPUAppcastSigningValidationStatusFailed) {
        switch (state.stage) {
            case SPUUserUpdateStageNotDownloaded: event = Available; break;
            case SPUUserUpdateStageDownloaded: event = Downloaded; break;
            case SPUUserUpdateStageInstalling: event = Installing; break;
            default: break;
        }
    }
    self.reply = reply;
    UpdateReply result = [self event:event value:0 data:versionData(item)];
    [self sendChoice:result == NoAction ? Dismiss : result];
}

- (void)showUpdateReleaseNotesWithDownloadData:(SPUDownloadData *)data {}
- (void)showUpdateReleaseNotesFailedToDownloadWithError:(NSError *)error {}

- (void)showUpdateNotFoundWithError:(NSError *)error acknowledgement:(void (^)(void))acknowledge {
    UpdateReply result = [self event:NotFound];
    [self sendChoice:result];
    if (result == Alert) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = error.localizedDescription;
        alert.informativeText = error.localizedRecoverySuggestion ?: @"";
        [alert runModal];
    }
    acknowledge();
}

- (void)showUpdaterError:(NSError *)error acknowledgement:(void (^)(void))acknowledge {
    [self sendChoice:[self event:Failed value:0 data:[error.localizedDescription dataUsingEncoding:NSUTF8StringEncoding]]];
    acknowledge();
}

- (void)showDownloadInitiatedWithCancellation:(void (^)(void))cancel {
    self.cancel = cancel;
    [self event:Started];
}
- (void)showDownloadDidReceiveExpectedContentLength:(uint64_t)bytes { [self event:Expected value:bytes data:nil]; }
- (void)showDownloadDidReceiveDataOfLength:(uint64_t)bytes {
    HGRecordProfilerTraffic(0, bytes);
    [self event:Received value:bytes data:nil];
}
- (void)showDownloadDidStartExtractingUpdate { [self sendChoice:[self event:Extracting]]; }
- (void)showExtractionReceivedProgress:(double)progress {}
- (void)showReadyToInstallAndRelaunch:(void (^)(SPUUserUpdateChoice))reply {
    if ([self event:Ready] == Hold) self.reply = reply;
}
- (void)showInstallingUpdateWithApplicationTerminated:(BOOL)terminated retryTerminatingApplication:(void (^)(void))retry {
    self.retryQuit = retry;
    if (terminated) self.retryQuit = nil;
    [self event:RetryTermination value:!terminated data:nil];
}
- (void)showUpdateInstalledAndRelaunched:(BOOL)relaunched acknowledgement:(void (^)(void))acknowledge {
    [self sendChoice:[self event:Installed]];
    acknowledge();
}
- (void)dismissUpdateInstallation {
    self.retryQuit = nil;
    [self sendChoice:[self event:Dismissed]];
}
@end

void dp_updates_start(uint64_t editor) {
    if (driver) return;
    NSBundle *bundle = NSBundle.mainBundle;
    uint8_t address[256] = {0};
    uint64_t server = dp_update_server(address, sizeof(address));
    NSDictionary *settings = @{
        @"product": [bundle objectForInfoDictionaryKey:@"R6ProductName"] ?: @"닷빔",
        @"version": [bundle objectForInfoDictionaryKey:@"CFBundleShortVersionString"] ?: @"",
        @"build": [bundle objectForInfoDictionaryKey:@"CFBundleVersion"] ?: @"",
        @"beta": @([NSUserDefaults.standardUserDefaults boolForKey:betaKey]),
        @"server": @(server), @"address": @((const char *)address)
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:settings options:0 error:nil];
    driver = [HGUpdateDriver new];
    driver.editor = editor;
    driver.session = hg_update_open(data.bytes, data.length);
    if (!driver.session) return;
    driver.updater = [[SPUUpdater alloc] initWithHostBundle:bundle applicationBundle:bundle userDriver:driver delegate:driver];
    NSError *error = nil;
    if (![driver.updater startUpdater:&error]) {
        [driver event:Failed value:0 data:[error.localizedDescription dataUsingEncoding:NSUTF8StringEncoding]];
    } else {
        NSTimeInterval interval = [[bundle objectForInfoDictionaryKey:@"R6UpdateCheckInterval"] doubleValue];
        driver.checkTimer = HGStartUpdateChecks(driver.updater, interval, ^BOOL{
            // Refresh the busy flag before checking for a pending installation.
            [driver event:Refresh];
            return hg_update_flag(driver.session, 2);
        });
    }
}

uint64_t dp_update_session(uint64_t op, bool dirty) {
    if (!driver.session) return 0;
    driver.dispatching = YES;
    driver.dirty = dirty;
    [driver sendChoice:[driver event:op]];
    driver.dispatching = NO;
    return driver.session;
}

bool canSwitchUpdateServer(void) {
    return driver.session && !driver.updater.sessionInProgress && hg_update_flag(driver.session, 2);
}

void dp_updates_stop(void) {
    [driver.checkTimer invalidate];
    if (driver.session) hg_update_close(driver.session);
    driver = nil;
}
#endif
