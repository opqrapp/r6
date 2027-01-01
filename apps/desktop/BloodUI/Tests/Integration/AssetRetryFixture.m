#import <Foundation/Foundation.h>

// Intercept only the reserved loopback origin used by the attachment retry test.
@interface DPAssetRetryFixture : NSURLProtocol
@end

extern void dp_worker_cancel(uint64_t key);
static NSUInteger attempts;

uint64_t dp_test_asset_attempts(void) {
    @synchronized (DPAssetRetryFixture.class) {
        NSUInteger count = attempts;
        attempts = 0;
        return count;
    }
}

@implementation DPAssetRetryFixture
+ (BOOL)canInitWithRequest:(NSURLRequest *)request {
    return [request.URL.absoluteString hasPrefix:@"http://127.0.0.1:1/retry/"];
}
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)stopLoading {}
- (void)startLoading {
    NSUInteger attempt;
    @synchronized (DPAssetRetryFixture.class) { attempt = ++attempts; }
    NSString *scenario = [self.request valueForHTTPHeaderField:@"Authorization"];
    if ([scenario hasPrefix:@"Bearer cancel-"]) {
        NSString *key = [scenario componentsSeparatedByString:@"-"].lastObject;
        dp_worker_cancel(strtoull(key.UTF8String, NULL, 10));
    }
    NSInteger status = 503;
    if ([scenario isEqualToString:@"Bearer legacy"]) status = 405;
    if ([scenario isEqualToString:@"Bearer denied"]) status = 403;
    if ([scenario isEqualToString:@"Bearer success"] ||
        ([scenario isEqualToString:@"Bearer transient"] && attempt == 2)) status = 200;
    if ([scenario isEqualToString:@"Bearer missing"] && attempt == 2) status = 404;
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL statusCode:status
                                                            HTTPVersion:@"HTTP/1.1" headerFields:nil];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    if (status == 200 && [self.request.HTTPMethod isEqualToString:@"GET"]) {
        [self.client URLProtocol:self didLoadData:[@"abc" dataUsingEncoding:NSUTF8StringEncoding]];
    }
    [self.client URLProtocolDidFinishLoading:self];
}
@end
