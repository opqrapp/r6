#import <Foundation/Foundation.h>
#import "Diagnostics.h"
#include <poll.h>
#include <unistd.h>

static NSTask *helper;
static NSPipe *input;
static NSData *credential;
static NSString *origin;
static dispatch_group_t finished;

static BOOL hasSyncDiagnostics(void) {
#ifdef R6_RELEASE
    return NO;
#else
    NSString *bundle = NSBundle.mainBundle.bundleIdentifier;
    NSString *prefix = @"com.opqrapp.r6.dev.";
    NSString *suffix = @".sync";
    if (![bundle hasPrefix:prefix] || ![bundle hasSuffix:suffix] ||
        bundle.length != prefix.length + 36 + suffix.length) return NO;
    NSString *key = [bundle substringWithRange:NSMakeRange(prefix.length, 36)];
    return [[NSUUID alloc] initWithUUIDString:key] != nil &&
           [NSBundle.mainBundle objectForInfoDictionaryKey:@"CFBundleURLTypes"] != nil;
#endif
}

static NSObject *helperMonitor(void) {
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSObject new]; });
    return lock;
}

#if defined(R6_BLOOD_DEMO) && !defined(R6_RELEASE)
extern NSDictionary *dp_demo_peer(void);
extern bool dp_demo_connected(void);

NSDictionary *dp_demo_connection(void) {
    @synchronized (helperMonitor()) {
        if (!helper.running || !origin.length || !credential.length) return nil;
        NSString *token = [[NSString alloc] initWithData:credential encoding:NSUTF8StringEncoding];
        return @{@"token":token, @"address":origin, @"owner":@(getpid()), @"helper":@(helper.processIdentifier)};
    }
}
#endif

bool dp_worktree_active(const uint8_t *token, size_t count, const uint8_t *url, size_t length) {
    @synchronized (helperMonitor()) {
        BOOL running = helper.running;
#if defined(R6_BLOOD_DEMO) && !defined(R6_RELEASE)
        if (!running && dp_demo_peer()) running = dp_demo_connected();
#endif
        if (!running || !origin.length || !credential.length) return false;
        if (credential.length != count || memcmp(token, credential.bytes, count)) return false;
        NSString *target = [[NSString alloc] initWithBytes:url length:length encoding:NSUTF8StringEncoding];
        return [target isEqualToString:origin] || [target hasPrefix:[origin stringByAppendingString:@"/"]];
    }
}

void dp_helper_stop(void) {
    @synchronized (helperMonitor()) {
        [input.fileHandleForWriting closeAndReturnError:nil];
        if (helper.running && dispatch_group_wait(finished, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC))
            && helper.running) {
            [helper terminate];
            dispatch_group_wait(finished, dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC));
        }
        helper = nil;
        input = nil;
        origin = nil;
        credential = nil;
        finished = nil;
    }
}

// Only the parent keeps the write side of stdin. A crash closes the pipe,
// releasing the child's lock on its server directory.
uint64_t dp_helper_start(const uint8_t *dir, size_t n, const uint8_t *key, size_t len,
                         bool local, uint8_t *out, size_t cap) {
    @synchronized (helperMonitor()) {
        NSString *path = [[NSString alloc] initWithBytes:dir length:n encoding:NSUTF8StringEncoding];
        NSString *token = [[NSString alloc] initWithBytes:key length:len encoding:NSUTF8StringEncoding];
        if (helper || !path.length || !token.length || cap < 32) return 0;
#if defined(R6_BLOOD_DEMO) && !defined(R6_RELEASE)
        NSDictionary *peer = dp_demo_peer();
        if (peer) {
            if (local || !dp_demo_connected()) return 0;
            NSData *address = [peer[@"address"] dataUsingEncoding:NSUTF8StringEncoding];
            if (!address.length || address.length > cap) return 0;
            origin = peer[@"address"];
            credential = [peer[@"token"] dataUsingEncoding:NSUTF8StringEncoding];
            memcpy(out, address.bytes, address.length);
            return address.length;
        }
#endif
        NSPipe *output = [NSPipe pipe];
        input = [NSPipe pipe];
        helper = [NSTask new];
#if defined(R6_BLOOD_UNIT) && !defined(R6_RELEASE)
        NSString *bin = NSProcessInfo.processInfo.environment[@"R6_TEST_BIN_DIR"];
        if (!bin.isAbsolutePath) { helper = nil; return 0; }
        helper.executableURL = [NSURL fileURLWithPath:[bin stringByAppendingPathComponent:@"r6-sync-server"]];
#else
        helper.executableURL = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:@"Contents/Helpers/r6-sync-server"];
#endif
        helper.arguments = local ? @[@"-worktree", @"-data", path, @"-local-only"] : @[@"-worktree", @"-data", path];
#if !defined(R6_RELEASE) && !defined(R6_BLOOD_UNIT) && !defined(R6_BLOOD_DEMO) && !defined(R6_NATIVE_CHECKS)
        if ([[NSBundle.mainBundle objectForInfoDictionaryKey:@"R6DevFeedback"] boolValue]) {
            helper.arguments = [helper.arguments arrayByAddingObject:@"-dev-feedback"];
        }
#endif
        NSMutableDictionary *environment = [@{@"R6_SYNC_TOKEN":token,
            @"HOME":NSFileManager.defaultManager.homeDirectoryForCurrentUser.path} mutableCopy];
        NSPipe *diagnostics = nil;
        if (!local && hasSyncDiagnostics()) {
            diagnostics = [NSPipe pipe];
            helper.standardError = diagnostics;
            environment[@"R6_DEV_LOGS"] = @"1";
            // Keep the allowlist outside the backed-up Server directory and
            // scoped to this Dev Sync installation, even when opened in Finder.
            NSString *file = [path.stringByDeletingLastPathComponent stringByAppendingPathComponent:@"AdminEmails"];
            NSString *admins = [NSString stringWithContentsOfFile:file encoding:NSUTF8StringEncoding error:nil];
            if (admins.length && admins.length <= 32768 && ![admins containsString:@"\0"]) {
                environment[@"R6_ADMIN_EMAILS"] = admins;
            }
        }
        helper.environment = environment;
        helper.standardInput = input;
        helper.standardOutput = output;
        dispatch_group_t group = dispatch_group_create();
        finished = group;
        dispatch_group_enter(group);
        helper.terminationHandler = ^(NSTask *task) { (void)task; dispatch_group_leave(group); };
        if (![helper launchAndReturnError:nil]) {
            dispatch_group_leave(group);
            dp_helper_stop();
            return 0;
        }
        if (diagnostics) {
            // Drain even when the log window is closed. EOF belongs to this
            // particular helper, independent of the next startup or shutdown.
            NSFileHandle *reader = diagnostics.fileHandleForReading;
            dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{ HGReadServerLogs(reader); });
        }
        struct pollfd info = { .fd = output.fileHandleForReading.fileDescriptor, .events = POLLIN };
        ssize_t count = poll(&info, 1, 5000) > 0 && (info.revents & POLLIN) ? read(info.fd, out, 32) : 0;
        if (count < 2 || out[count - 1] != '\n' || !helper.running) {
            dp_helper_stop();
            return 0;
        }
        credential = [NSData dataWithBytes:key length:len];
        origin = [[NSString alloc] initWithBytes:out length:count - 1 encoding:NSUTF8StringEncoding];
        return count - 1;
    }
}
