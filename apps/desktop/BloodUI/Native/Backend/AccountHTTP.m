#import <Foundation/Foundation.h>
#import "ProfilerCounters.h"
#import "Diagnostics.h"

extern bool dp_worktree_active(const uint8_t *, size_t, const uint8_t *, size_t);

// A worker owns this delegate for one transfer. Data is bounded while it
// arrives, including when a proxy strips or rewrites the length header.
@interface DPHTTPTransfer : NSObject <NSURLSessionDataDelegate>
@property(nonatomic) dispatch_semaphore_t done;
@property(nonatomic) NSMutableData *data;
@property(nonatomic) NSUInteger maximum;
@property(nonatomic) NSInteger status;
@property(nonatomic) BOOL head;
@property(nonatomic, copy) NSString *mime;
@property(nonatomic) uint64_t sent, received;
@end

@implementation DPHTTPTransfer
// Count long transfers as data moves. Final task metrics supply the headers
// and any body bytes missed by progress callbacks, including on cancellation.
- (void)recordSent:(uint64_t)sent received:(uint64_t)received {
    HGRecordProfilerTraffic(sent > _sent ? sent - _sent : 0, received > _received ? received - _received : 0);
    _sent = MAX(_sent, sent);
    _received = MAX(_received, received);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        didSendBodyData:(int64_t)bytesSent totalBytesSent:(int64_t)totalBytesSent
        totalBytesExpectedToSend:(int64_t)expected {
    if (totalBytesSent > 0) [self recordSent:(uint64_t)totalBytesSent received:0];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        didFinishCollectingMetrics:(NSURLSessionTaskMetrics *)metrics {
    uint64_t sent = 0, received = 0;
    for (NSURLSessionTaskTransactionMetrics *item in metrics.transactionMetrics) {
        if (item.resourceFetchType == NSURLSessionTaskMetricsResourceFetchTypeLocalCache) continue;
        HGRecordProfilerTraffic(MAX(item.countOfRequestHeaderBytesSent, 0), MAX(item.countOfResponseHeaderBytesReceived, 0));
        sent = HGSumProfilerBytes(sent, MAX(item.countOfRequestBodyBytesSent, 0));
        received = HGSumProfilerBytes(received, MAX(item.countOfResponseBodyBytesReceived, 0));
    }
    [self recordSent:sent received:received];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
        completionHandler:(void (^)(NSURLRequest *))completion {
    completion(nil);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
        didReceiveResponse:(NSURLResponse *)response
        completionHandler:(void (^)(NSURLSessionResponseDisposition))completion {
    if (![response isKindOfClass:NSHTTPURLResponse.class]) {
        completion(NSURLSessionResponseCancel);
        return;
    }
    NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
    self.mime = [http valueForHTTPHeaderField:@"Content-Type"] ?: @"";
    self.status = http.statusCode;
    if (!self.head && response.expectedContentLength > (int64_t)self.maximum) {
        self.status = NSURLErrorDataLengthExceedsMaximum;
        completion(NSURLSessionResponseCancel);
        return;
    }
    completion(NSURLSessionResponseAllow);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    [self recordSent:0 received:HGSumProfilerBytes(_received, data.length)];
    if (self.head || self.status < 0) return;
    if (data.length > self.maximum - self.data.length) {
        self.status = NSURLErrorDataLengthExceedsMaximum;
        [task cancel];
        return;
    }
    [self.data appendData:data];
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    [self recordSent:MAX(task.countOfBytesSent, 0) received:MAX(task.countOfBytesReceived, 0)];
    if (error && self.status >= 0) self.status = error.code < 0 ? error.code : NSURLErrorUnknown;
    dispatch_semaphore_signal(self.done);
}
@end

static const NSTimeInterval resourceTimeout = 300;

double dp_http_resource_deadline(void) {
    return NSProcessInfo.processInfo.systemUptime + resourceTimeout;
}

double dp_http_remaining(double deadline) {
    return deadline - NSProcessInfo.processInfo.systemUptime;
}

// Polls must not exhaust the connection pool used for saves or authentication.
static NSURLSession *httpSession(BOOL poll) {
    static NSURLSession *normal, *waiting;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
#if defined(R6_BLOOD_TESTS) && defined(R6_BLOOD_UNIT)
        config.protocolClasses = [@[NSClassFromString(@"DPAssetRetryFixture")] arrayByAddingObjectsFromArray:config.protocolClasses];
#endif
        config.URLCache = nil;
        config.HTTPShouldSetCookies = NO;
        config.HTTPCookieStorage = nil;
        config.URLCredentialStorage = nil;
        config.HTTPMaximumConnectionsPerHost = 16;
        config.timeoutIntervalForResource = resourceTimeout;
        normal = [NSURLSession sessionWithConfiguration:config];
        waiting = [NSURLSession sessionWithConfiguration:config];
    });
    return poll ? waiting : normal;
}

static NSMutableURLRequest *httpRequest(NSDictionary *fields, const uint8_t *body, size_t length, int64_t *status) {
    NSString *address = fields[@"url"];
    NSURL *url = [NSURL URLWithString:address encodingInvalidCharacters:NO];
    if (!url.host.length || url.user || url.password || url.fragment) return nil;
    BOOL loopback = [url.scheme isEqualToString:@"http"] &&
        [@[@"127.0.0.1", @"localhost", @"[::1]", @"::1"] containsObject:url.host.lowercaseString];
#if defined(R6_BLOOD_UNIT) && !defined(R6_RELEASE)
    // Headless Blood tests run on the process main thread. Only their
    // loopback fixture server can be contacted by this build.
    if (!loopback || ![url.host isEqualToString:@"127.0.0.1"] || !url.port) return nil;
#else
    if (NSThread.isMainThread || (!loopback && ![url.scheme isEqualToString:@"https"])) return nil;
#endif
    NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
    request.HTTPMethod = fields[@"method"];
    request.timeoutInterval = [fields[@"timeout"] doubleValue];
    [request setValue:@"identity" forHTTPHeaderField:@"Accept-Encoding"];
    NSString *worktree = fields[@"worktree"];
    if (worktree.length) {
        NSData *key = [worktree dataUsingEncoding:NSUTF8StringEncoding];
        NSData *target = [address dataUsingEncoding:NSUTF8StringEncoding];
        if (!dp_worktree_active(key.bytes, key.length, target.bytes, target.length)) {
            *status = 503;
            return nil;
        }
        [request setValue:worktree forHTTPHeaderField:@"X-R6-Worktree"];
    }
    NSString *token = fields[@"token"];
    if (token.length) {
        [request setValue:[@"Bearer " stringByAppendingString:token] forHTTPHeaderField:@"Authorization"];
    }
    NSString *organization = fields[@"organization"];
    if (organization.length) [request setValue:organization forHTTPHeaderField:@"X-R6-Workspace-Organization"];
    NSString *view = fields[@"view"];
    if (view.length) [request setValue:view forHTTPHeaderField:@"X-R6-View"];
    if ([fields[@"roles"] boolValue]) [request setValue:@"1" forHTTPHeaderField:@"X-R6-Organization-Roles"];
    if ([fields[@"private_assets"] boolValue]) [request setValue:@"1" forHTTPHeaderField:@"X-Private-Assets"];
    if (length || [request.HTTPMethod isEqualToString:@"PUT"]) {
        [request setValue:fields[@"content_type"] forHTTPHeaderField:@"Content-Type"];
        request.HTTPBody = [NSData dataWithBytes:body length:length];
    }
    return request;
}

// The worker keeps no Blood pointers across callbacks. A retained response
// is consumed exactly once by dp_http_read even when its body is empty.
uint64_t dp_http_send(const uint8_t *header, size_t size, const uint8_t *body, size_t length,
                      int64_t *info, size_t fields, uint8_t *mime, size_t capacity) {
    @autoreleasepool {
        if (fields != 4) return 0;
        NSData *metadata = [NSData dataWithBytes:header length:size];
        NSDictionary *spec = [NSJSONSerialization JSONObjectWithData:metadata options:0 error:nil];
        if (![spec isKindOfClass:NSDictionary.class]) return 0;
        NSMutableURLRequest *request = httpRequest(spec, body, length, info);
        if (!request) {
            info[3] = HGRecordRequest(spec, info[0]);
            return 0;
        }
        DPHTTPTransfer *transfer = [DPHTTPTransfer new];
        transfer.data = [NSMutableData data];
        transfer.done = dispatch_semaphore_create(0);
        transfer.maximum = [spec[@"max_bytes"] unsignedIntegerValue];
        transfer.head = [request.HTTPMethod isEqualToString:@"HEAD"];
        NSURLSession *session = httpSession([spec[@"poll"] boolValue]);
        NSURLSessionDataTask *task = [session dataTaskWithRequest:request];
        task.delegate = transfer;
        // Attachment retries share one resource budget, including backoff.
        dispatch_time_t end = DISPATCH_TIME_FOREVER;
        double deadline = [spec[@"deadline"] doubleValue];
        if (deadline > 0) {
            double remaining = dp_http_remaining(deadline);
            if (remaining <= 0) {
                [task cancel];
                info[0] = NSURLErrorTimedOut;
                info[3] = HGRecordRequest(spec, info[0]);
                return 0;
            }
            end = dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MIN(remaining, resourceTimeout) * NSEC_PER_SEC));
        }
        [task resume];
        if (dispatch_semaphore_wait(transfer.done, end)) {
            [task cancel];
            info[0] = NSURLErrorTimedOut;
            info[3] = HGRecordRequest(spec, info[0]);
            return 0;
        }
        info[0] = transfer.status;
        if (transfer.status == NSURLErrorDataLengthExceedsMaximum) info[0] = 413;
        info[3] = HGRecordRequest(spec, info[0]);
        if (transfer.status <= 0) return 0;
        NSData *type = [transfer.mime dataUsingEncoding:NSUTF8StringEncoding];
        if (type.length > capacity) return 0;
        if (type.length) memcpy(mime, type.bytes, type.length);
        info[1] = (int64_t)transfer.data.length;
        info[2] = (int64_t)type.length;
        return (uint64_t)CFBridgingRetain(transfer.data);
    }
}

bool dp_http_read(uint64_t handle, uint8_t *bytes, size_t count) {
    NSData *data = CFBridgingRelease((CFTypeRef)handle);
    if (!data || data.length != count) return false;
    if (count) memcpy(bytes, data.bytes, count);
    return true;
}
