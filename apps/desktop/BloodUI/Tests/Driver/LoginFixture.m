#ifdef R6_NATIVE_CHECKS
#import "Services.h"

// Pump the main queue outside any Blood call. Network.framework callbacks
// must enter the real main-thread runtime, just as after a browser redirect.
static bool untilReply(bool (^finished)(void)) {
    NSTimeInterval deadline = NSProcessInfo.processInfo.systemUptime + 5;
    while (!finished() && NSProcessInfo.processInfo.systemUptime < deadline) {
        CFRunLoopRunInMode(kCFRunLoopDefaultMode, 0.01, true);
    }
    return finished();
}

static NSString *startLoopback(R6LoginListener *listener) {
    __block NSString *uri;
    __block uint64_t status = 0;
    [listener start:^(NSString *value, uint64_t received) {
        uri = value;
        status = received;
    }];
    if (!untilReply(^bool{ return status != 0; }) || status != 1) return nil;
    if (![uri hasPrefix:@"http://127.0.0.1:"] || ![uri hasSuffix:@"/callback"]) return nil;
    return uri;
}

static bool simulatedRedirect(NSURLSession *client, NSString *uri, NSString *state, NSInteger expected) {
    NSString *location = [NSString stringWithFormat:@"%@?state=%@&code=4%%2Ftest", uri, state];
    NSURL *url = [NSURL URLWithString:location encodingInvalidCharacters:NO];
    if (!url || ![url.host isEqualToString:@"127.0.0.1"]) return false;
    __block NSInteger status = 0;
    NSURLSessionDataTask *task = [client dataTaskWithURL:url completionHandler:
        ^(NSData *data, NSURLResponse *response, NSError *error) {
            (void)data;
            dispatch_async(dispatch_get_main_queue(), ^{
                status = error ? -1 : ((NSHTTPURLResponse *)response).statusCode;
            });
        }];
    [task resume];
    return untilReply(^bool{ return status != 0; }) && status == expected;
}

bool dp_profile_callback(void) {
    if (!NSThread.isMainThread) return false;
    NSString *state = NSUUID.UUID.UUIDString;
    NSString *other = NSUUID.UUID.UUIDString;
    R6LoginListener *listener = [[R6LoginListener alloc] initWithState:state product:@"스페이서"];
    NSString *uri = startLoopback(listener);
    if (!uri) { [listener close]; return false; }
    __block uint64_t status = 0;
    __block NSString *code;
    [listener receive:^(NSString *value, uint64_t received) {
        code = value;
        status = received;
    }];
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.URLCredentialStorage = nil;
    config.HTTPCookieStorage = nil;
    config.connectionProxyDictionary = @{};
    NSURLSession *client = [NSURLSession sessionWithConfiguration:config];
    bool accepted = simulatedRedirect(client, uri, other, 400) && !status &&
                    simulatedRedirect(client, uri, state, 200) && status == 1 && [code isEqualToString:@"4/test"];
    [client invalidateAndCancel];
    [listener close];
    if (!accepted) return false;

    R6LoginListener *cancelled = [[R6LoginListener alloc] initWithState:other product:@"스페이서"];
    if (!startLoopback(cancelled)) { [cancelled close]; return false; }
    status = 0;
    [cancelled receive:^(NSString *value, uint64_t received) {
        code = value;
        status = received;
    }];
    [cancelled close];
    return status == 2 && !code;
}
#endif
