#import "UpdateEvents.h"
#import "DevUpdateCandidate.h"
#import "DevUpdateArchive.h"

static BOOL HGPreviewAssetURL(NSURL *url) {
    return [url.scheme isEqualToString:@"https"] && !url.port && !url.user && !url.password &&
           [url.host isEqualToString:@"release-assets.githubusercontent.com"] &&
           [url.path hasPrefix:@"/github-production-release-asset/"];
}

// All state belongs to the main queue. Task identity rejects late callbacks after
// a cancellation. The private archive object identifies the verification job.
@interface HGDevUpdatePreview : NSObject <NSURLSessionDataDelegate>
@property(nonatomic, strong) NSURLSession *session;
@property(nonatomic, strong) NSURLSession *downloads;
@property(nonatomic, strong) NSURLSessionDataTask *task;
@property(nonatomic, strong) NSURLSessionDataTask *transfer;
@property(nonatomic, strong) NSMutableData *body;
@property(nonatomic, strong) NSTimer *timer;
@property(nonatomic, strong) NSURL *feed;
@property(nonatomic, strong) NSURL *cache;
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSDictionary *candidate;
@property(nonatomic, strong) HGPreviewArchive *archive;
@property(nonatomic) BOOL confirming;
@property(nonatomic) BOOL verifying;
@property(nonatomic) NSUInteger received;
@property(nonatomic) NSUInteger redirects;
@property(nonatomic, copy) BOOL (^hold)(void);
@property(nonatomic, copy) void (^publish)(UpdateEvent, uint64_t, NSData *);
@end

@implementation HGDevUpdatePreview
- (void)check {
    if (self.task || self.transfer || self.verifying || !self.session || (!self.confirming && self.hold())) return;
    self.body = [NSMutableData data];
    self.task = [self.session dataTaskWithURL:self.feed];
    [self.task resume];
}

- (void)start:(NSURL *)feed configuration:(NSURLSessionConfiguration *)configuration {
    if (self.session || ![feed.scheme isEqualToString:@"https"]) return;
    self.feed = feed;
    configuration.requestCachePolicy = NSURLRequestReloadIgnoringLocalAndRemoteCacheData;
    configuration.URLCache = nil;
    configuration.HTTPCookieStorage = nil;
    configuration.URLCredentialStorage = nil;
    configuration.timeoutIntervalForResource = 10;
    self.session = [NSURLSession sessionWithConfiguration:configuration delegate:self
                                           delegateQueue:NSOperationQueue.mainQueue];
    configuration.timeoutIntervalForResource = 600;
    self.downloads = [NSURLSession sessionWithConfiguration:configuration delegate:self
                                             delegateQueue:NSOperationQueue.mainQueue];
    self.timer = [NSTimer scheduledTimerWithTimeInterval:5 repeats:YES block:^(NSTimer *timer) {
        (void)timer;
        [self check];
    }];
    [self check];
}

- (void)cancel {
    [self.transfer cancel];
    self.transfer = nil;
    self.verifying = NO;
    self.archive = nil;
}

- (void)stop {
    [self.timer invalidate];
    self.timer = nil;
    [self cancel];
    [self.session invalidateAndCancel];
    [self.downloads invalidateAndCancel];
    self.downloads = self.session = nil;
    self.task = nil;
    self.body = nil;
    self.publish = nil;
}

- (void)fail:(NSString *)message {
    [self cancel];
    self.publish(Failed, 0, [message dataUsingEncoding:NSUTF8StringEncoding]);
}

- (NSURL *)fileForRestart {
    NSURL *file = self.archive.verifiedURL;
    if (!file) [self fail:@"저장한 ZIP이 없거나 변경되었습니다. 다시 받아 주세요."];
    return file;
}

- (void)download {
    if (self.transfer || self.confirming || self.verifying) return;
    [self.task cancel]; // A check already in flight may predate this approval.
    self.task = nil;
    self.confirming = YES;
    [self check];
}

- (NSUInteger)expected { return [self.candidate[@"length"] unsignedIntegerValue]; }

- (void)beginTransfer {
    self.archive = [[HGPreviewArchive alloc] initWithCache:self.cache identifier:self.identifier
                                                    build:self.candidate[@"version"][@"build"]];
    if (!self.archive) { [self fail:@"개발 앱 캐시에 파일을 만들 수 없습니다."]; return; }
    self.received = self.redirects = 0;
    self.transfer = [self.downloads dataTaskWithURL:[NSURL URLWithString:self.candidate[@"url"]]];
    self.publish(Started, 0, nil);
    self.publish(Expected, self.expected, nil);
    [self.transfer resume];
}

- (void)receivedFeed:(NSData *)data {
    BOOL approved = self.confirming;
    self.confirming = NO;
    if (!approved && self.hold()) return;
    NSDictionary *next = HGPreviewCandidate(data);
    if (!next) {
        if (approved) [self fail:@"서명된 베타 업데이트 정보를 확인하지 못했습니다."];
        return;
    }
    if ([self.candidate isEqual:next]) {
        if (approved && next.count) [self beginTransfer];
        return;
    }
    self.archive = nil;
    self.candidate = next;
    NSData *version = next.count ? [NSJSONSerialization dataWithJSONObject:next[@"version"] options:0 error:NULL] : nil;
    self.publish(version ? Available : NotFound, 0, version);
}

- (void)verify {
    NSURL *file = [self.archive seal:self.expected];
    if (!file) { [self fail:@"받은 ZIP을 확인할 수 없습니다."]; return; }
    self.verifying = YES;
    self.publish(PreviewVerifying, 0, nil);
    NSString *signature = self.candidate[@"signature"];
    __weak HGPreviewArchive *job = self.archive;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        BOOL valid = HGVerifyPreviewArchive(file, signature);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!self.verifying || !self.archive || self.archive != job) return;
            self.verifying = NO;
            if (!valid) { [self fail:@"ZIP 서명을 확인할 수 없습니다. 다시 받아 주세요."]; return; }
            if (![self.archive publish]) { [self fail:@"검증한 ZIP을 저장하지 못했습니다."]; return; }
            self.publish(PreviewSaved, 0, nil);
        });
    });
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task
        willPerformHTTPRedirection:(NSHTTPURLResponse *)response newRequest:(NSURLRequest *)request
        completionHandler:(void (^)(NSURLRequest *))completionHandler {
    BOOL allowed = task == self.transfer && self.redirects == 0 && HGPreviewAssetURL(request.URL);
    if (allowed) self.redirects++;
    completionHandler(allowed ? request : nil);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task
        didReceiveResponse:(NSURLResponse *)response completionHandler:(void (^)(NSURLSessionResponseDisposition))reply {
    BOOL ok = [(NSHTTPURLResponse *)response statusCode] == 200;
    int64_t size = response.expectedContentLength;
    if (task == self.task) {
        ok = ok && [response.URL isEqual:self.feed] && size <= (int64_t)HGPreviewLimit;
    } else if (task == self.transfer) {
        BOOL validURL = [response.URL.absoluteString isEqual:self.candidate[@"url"]] || HGPreviewAssetURL(response.URL);
        ok = ok && validURL && (size < 0 || size == (int64_t)self.expected);
    } else ok = NO;
    reply(ok ? NSURLSessionResponseAllow : NSURLSessionResponseCancel);
}

- (void)URLSession:(NSURLSession *)session dataTask:(NSURLSessionDataTask *)task didReceiveData:(NSData *)data {
    if (task == self.task) {
        if (data.length > HGPreviewLimit - self.body.length) {
            self.body = nil;
            [task cancel];
        } else [self.body appendData:data];
        return;
    }
    if (task != self.transfer) return;
    if (data.length > self.expected - self.received) { [self fail:@"ZIP 크기가 업데이트 정보와 다릅니다."]; return; }
    if (![self.archive append:data]) { [self fail:@"ZIP을 저장할 수 없습니다. 여유 공간을 확인하세요."]; return; }
    self.received += data.length;
    self.publish(Received, data.length, nil);
}

- (void)URLSession:(NSURLSession *)session task:(NSURLSessionTask *)task didCompleteWithError:(NSError *)error {
    if (task == self.task) {
        self.task = nil;
        [self receivedFeed:error ? nil : self.body];
        self.body = nil;
    } else if (task == self.transfer) {
        self.transfer = nil;
        if (error || self.received != self.expected) { [self fail:@"베타 ZIP을 끝까지 받지 못했습니다."]; return; }
        [self verify];
    }
}
@end
