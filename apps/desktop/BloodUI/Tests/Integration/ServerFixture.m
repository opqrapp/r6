#import <Foundation/Foundation.h>
#import "ProfilerCounters.h"

uint64_t dp_test_traffic_sent(void) { return HGReadProfilerCounters().sent; }
uint64_t dp_test_traffic_received(void) { return HGReadProfilerCounters().received; }

// Only linked into the headless test executable. Every process is scoped
// to a fresh test directory and an OS-assigned loopback port.
@interface DPServerFixture : NSObject
@property(nonatomic) NSURL *root;
@property(nonatomic) NSTask *server;
@property(nonatomic) NSString *address;
@property(nonatomic) NSString *agentKey;
@end
@implementation DPServerFixture
@end

static NSMutableDictionary<NSString *, DPServerFixture *> *fixtures(void) {
    static NSMutableDictionary *table;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ table = [NSMutableDictionary new]; });
    return table;
}

static NSTask *spawnFixture(DPServerFixture *fixture, NSString *name, NSArray *arguments) {
    NSString *bin = NSProcessInfo.processInfo.environment[@"R6_TEST_BIN_DIR"];
    if (!bin.isAbsolutePath) return nil;
    NSTask *task = [[NSTask alloc] init];
    task.executableURL = [NSURL fileURLWithPath:[bin stringByAppendingPathComponent:name]];
    task.environment = @{@"HOME": fixture.root.path, @"R6_AGENT_ENCRYPTION_KEY": fixture.agentKey,
                         @"R6_ADMIN_EMAILS": @"fixture-operator@example.invalid"};
    task.arguments = arguments;
    task.standardOutput = [NSPipe pipe];
    if (![task launchAndReturnError:NULL]) return nil;
    return task;
}

static void stopFixture(DPServerFixture *fixture) {
    if (fixture.server.running) [fixture.server terminate];
    [fixture.server waitUntilExit];
    fixture.server = nil;
}

static NSData *startFixture(DPServerFixture *fixture, NSString *path) {
    if (fixture.server) return nil;
    fixture.server = spawnFixture(fixture, @"r6-sync-server", @[@"-data", path, @"-addr", fixture.address]);
    if (!fixture.server) return nil;
    NSPipe *output = fixture.server.standardOutput;
    NSData *line = output.fileHandleForReading.availableData;
    NSString *url = [[NSString alloc] initWithData:line encoding:NSUTF8StringEncoding];
    url = [url stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    NSInteger port = [NSURL URLWithString:url].port.integerValue;
    if (port < 1 || port > 65535 || ![url isEqualToString:[NSString stringWithFormat:@"http://127.0.0.1:%ld", (long)port]]) {
        stopFixture(fixture);
        return nil;
    }
    fixture.address = [url substringFromIndex:7];
    return [url dataUsingEncoding:NSUTF8StringEncoding];
}

static NSData *createFixture(void) {
    NSString *token = NSUUID.UUID.UUIDString;
    NSString *name = [@"r6-test-" stringByAppendingString:token];
    NSURL *root = [NSURL fileURLWithPath:[NSTemporaryDirectory() stringByAppendingPathComponent:name]];
    if (![NSFileManager.defaultManager createDirectoryAtURL:root withIntermediateDirectories:NO
                                                 attributes:nil error:NULL]) return nil;
    DPServerFixture *fixture = [DPServerFixture new];
    fixture.root = root.URLByResolvingSymlinksInPath;
    fixture.address = @"127.0.0.1:0";
    // Keep this disposable key across restarts of the same isolated test server.
    uint8_t bytes[32];
    arc4random_buf(bytes, sizeof bytes);
    fixture.agentKey = [[NSData dataWithBytes:bytes length:sizeof bytes] base64EncodedStringWithOptions:0];
    @synchronized (fixtures()) { fixtures()[token] = fixture; }
    NSDictionary *info = @{@"directory": fixture.root.path, @"token": token};
    return [NSJSONSerialization dataWithJSONObject:info options:0 error:NULL];
}

static NSData *runFixture(uint64_t op, NSArray<NSString *> *args) {
    if (op == 0) return createFixture();
    if (args.count == 0) return nil;
    DPServerFixture *fixture;
    @synchronized (fixtures()) { fixture = fixtures()[args[0]]; }
    if (!fixture) return nil;
    NSString *path = [fixture.root URLByAppendingPathComponent:@"server"].path;
    if (op == 1 && args.count == 4) {
        NSMutableArray *input = [@[@"-data", path, @"-token", args[1], @"-account", args[3]] mutableCopy];
        if (args[2].length) [input addObjectsFromArray:@[@"-workspace", args[2]]];
        NSTask *task = spawnFixture(fixture, @"r6-test-fixture", input);
        if (!task) return nil;
        NSPipe *output = task.standardOutput;
        NSData *data = output.fileHandleForReading.readDataToEndOfFile;
        [task waitUntilExit];
        return !task.terminationStatus ? data : nil;
    }
    if (op == 2) return startFixture(fixture, path);
    if (op != 3 && op != 4) return nil;
    stopFixture(fixture);
    if (op == 4) {
        @synchronized (fixtures()) { [fixtures() removeObjectForKey:args[0]]; }
        if (![NSFileManager.defaultManager removeItemAtURL:fixture.root error:NULL]) return nil;
    }
    return [NSData data];
}

int64_t dp_test_fixture(uint64_t op, const uint8_t *input, size_t count, uint8_t *out, size_t capacity) {
    @autoreleasepool {
        NSData *data = [NSData dataWithBytes:input length:count];
        NSArray *args = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        if (![args isKindOfClass:NSArray.class]) return -1;
        for (id arg in args) if (![arg isKindOfClass:NSString.class]) return -1;
        NSData *result = runFixture(op, args);
        if (!result || result.length > capacity) return -1;
        if (result.length) memcpy(out, result.bytes, result.length);
        return (int64_t)result.length;
    }
}
