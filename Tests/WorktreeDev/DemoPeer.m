#if !defined(R6_BLOOD_DEMO) || defined(R6_RELEASE) || defined(R6_BLOOD_TESTS)
#error Worktree demos must only be linked into an isolated demo executable.
#endif

#import <AppKit/AppKit.h>
#include <libproc.h>
#include <unistd.h>

extern NSDictionary *dp_demo_connection(void);
static NSDictionary *peer;
static NSMutableDictionary<NSString *, NSTask *> *children;

NSDictionary *dp_demo_peer(void) { return peer; }

static bool processMatches(pid_t pid, NSString *relativePath) {
    char path[PROC_PIDPATHINFO_MAXSIZE] = {0};
    if (pid <= 1 || proc_pidpath(pid, path, sizeof(path)) <= 0) return false;
    NSURL *file = [NSBundle.mainBundle.bundleURL URLByAppendingPathComponent:relativePath];
    return [file.URLByResolvingSymlinksInPath.path isEqualToString:[NSString stringWithUTF8String:path]];
}

bool dp_demo_connected(void) {
    pid_t owner = [peer[@"owner"] intValue];
    return owner == getppid() && processMatches(owner, @"Contents/MacOS/r6") &&
        processMatches([peer[@"helper"] intValue], @"Contents/Helpers/r6-sync-server");
}

bool dp_demo_receive(void) {
    NSArray *arguments = NSProcessInfo.processInfo.arguments;
    if (arguments.count < 2 || ![arguments[1] isEqualToString:@"--demo-peer"]) return true;
    NSData *data = [NSFileHandle.fileHandleWithStandardInput readDataOfLength:1024];
    if (!data.length || data.length == 1024) return false;
    NSDictionary *value = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![value isKindOfClass:NSDictionary.class]) return false;
    for (NSString *key in @[@"address", @"token", @"account", @"workspace", @"document"]) {
        if (![value[key] isKindOfClass:NSString.class]) return false;
    }
    for (NSString *key in @[@"owner", @"helper"]) if (![value[key] isKindOfClass:NSNumber.class]) return false;
    peer = value;
    return dp_demo_connected();
}

bool dp_demo_open(NSDictionary *session, NSString *name, bool verify) {
    if (peer || ![session[@"accounts"] containsObject:name]) return false;
    if (!children) children = [NSMutableDictionary new];
    NSTask *existing = children[name];
    if (existing.running) {
        NSRunningApplication *app = [NSRunningApplication runningApplicationWithProcessIdentifier:existing.processIdentifier];
        return [app activateWithOptions:0];
    }
    NSMutableDictionary *connection = [dp_demo_connection() mutableCopy];
    if (!connection) return false;
    connection[@"account"] = name;
    connection[@"workspace"] = session[@"source"];
    connection[@"document"] = session[@"guide"];
    NSData *data = [NSJSONSerialization dataWithJSONObject:connection options:0 error:nil];
    if (!data.length || data.length >= 1024) return false;
    NSPipe *pipe = [NSPipe pipe];
    NSTask *child = [NSTask new];
    child.executableURL = NSBundle.mainBundle.executableURL;
    child.arguments = verify ? @[@"--demo-peer", @"--prepare"] : @[@"--demo-peer"];
    child.standardInput = pipe;
    if (![child launchAndReturnError:nil]) return false;
    children[name] = child;
    BOOL sent = [pipe.fileHandleForWriting writeData:data error:nil];
    [pipe.fileHandleForWriting closeAndReturnError:nil];
    if (!sent || !verify) return sent;
    [child waitUntilExit];
    return child.terminationStatus == 0;
}
