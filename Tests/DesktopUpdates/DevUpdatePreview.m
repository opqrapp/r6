#import "DevUpdatePreview.h"
#include <assert.h>

static BOOL validFeed = YES, validArchive = YES, pauseTransfer;
static NSInteger feedStatus = 200;
static NSData *feedData, *payload;
static NSString *signature;
static unsigned downloads;

BOOL HGVerifyPreviewFeed(NSData *xml) {
    assert(NSThread.isMainThread && xml.length);
    return validFeed;
}

BOOL HGVerifyPreviewArchive(NSURL *file, NSString *encoded) {
    assert(!NSThread.isMainThread && [encoded isEqual:signature]);
    assert([file.pathExtension isEqual:@"part"]);
    assert([[NSData dataWithContentsOfURL:file] isEqual:payload]);
    return validArchive;
}

static NSData *feed(NSString *items) {
    NSString *xml = [NSString stringWithFormat:
        @"<rss xmlns:sparkle='http://www.andymatuschak.org/xml-namespaces/sparkle'><channel>"
         "<sparkle:bundleIdentifier>com.opqrapp.r6.prod</sparkle:bundleIdentifier>"
         "%@</channel></rss>", items];
    return [xml dataUsingEncoding:NSUTF8StringEncoding];
}

static NSString *item(NSString *channel, NSString *build, NSString *number) {
    return [NSString stringWithFormat:
        @"<item><sparkle:channel>%@</sparkle:channel><sparkle:version>%@</sparkle:version>"
         "<sparkle:shortVersionString>%@</sparkle:shortVersionString>"
         "<enclosure url='https://github.com/opqrapp/r6/releases/download/desktop-v%@-beta.9/"
         "r6-%@-beta.9-macos-arm64.zip' length='4' sparkle:edSignature='%@'/></item>",
        channel, build, number, number, number, signature];
}

@interface PreviewProtocol : NSURLProtocol
@end
@implementation PreviewProtocol
+ (BOOL)canInitWithRequest:(NSURLRequest *)request { return YES; }
+ (NSURLRequest *)canonicalRequestForRequest:(NSURLRequest *)request { return request; }
- (void)startLoading {
    BOOL zip = [self.request.URL.pathExtension isEqual:@"zip"];
    if (zip) downloads++;
    if (zip && pauseTransfer) return;
    NSHTTPURLResponse *response = [[NSHTTPURLResponse alloc] initWithURL:self.request.URL
        statusCode:zip ? 200 : feedStatus HTTPVersion:nil headerFields:nil];
    [self.client URLProtocol:self didReceiveResponse:response cacheStoragePolicy:NSURLCacheStorageNotAllowed];
    [self.client URLProtocol:self didLoadData:zip ? payload : feedData];
    [self.client URLProtocolDidFinishLoading:self];
}
- (void)stopLoading {}
@end

static void waitUntil(BOOL (^condition)(void)) {
    NSDate *timeout = [NSDate dateWithTimeIntervalSinceNow:3];
    while (!condition() && timeout.timeIntervalSinceNow > 0) {
        [NSRunLoop.mainRunLoop runUntilDate:[NSDate dateWithTimeIntervalSinceNow:0.005]];
    }
    assert(condition());
}

static void settle(HGDevUpdatePreview *preview) {
    waitUntil(^BOOL{ return !preview.task && !preview.transfer && !preview.verifying; });
}

static void testFeed(void) {
    NSString *good = item(@"beta", @"29", @"0.1.2");
    NSString *items = [@[item(@"stable", @"101", @"1.0.0"), good, item(@"beta", @"9", @"0.1.0")]
                          componentsJoinedByString:@""];
    assert([HGPreviewCandidate(feed(items))[@"version"][@"build"] isEqual:@"29"]);
    assert(HGPreviewCandidate(feed(@"")).count == 0);
    assert(!HGPreviewCandidate([@"<rss/>" dataUsingEncoding:NSUTF8StringEncoding]));
    assert(!HGPreviewCandidate([NSMutableData dataWithLength:HGPreviewLimit + 1]));
    for (NSString *bad in @[item(@"beta", @"29.0", @"0.1.2"), item(@"beta", @"29", @"0.1.2\n"),
                            item(@"beta", @"29", @"&lt;script&gt;"),
                            [good stringByReplacingOccurrencesOfString:@"github.com" withString:@"example.org"],
                            [good stringByReplacingOccurrencesOfString:@"r6-0.1.2" withString:@"r6-0.1.3"],
                            [good stringByReplacingOccurrencesOfString:@"length='4'" withString:@"length='134217729'"],
                            [good stringByReplacingOccurrencesOfString:signature withString:@"bad"]]) {
        assert(!HGPreviewCandidate(feed(bad)));
    }
    validFeed = NO;
    assert(!HGPreviewCandidate(feed(good)));
    validFeed = YES;
    assert(HGPreviewAssetURL([NSURL URLWithString:@"https://release-assets.githubusercontent.com/github-production-release-asset/1/file"]));
    assert(!HGPreviewAssetURL([NSURL URLWithString:@"https://release-assets.githubusercontent.com.example.org/github-production-release-asset/1/file"]));
    assert(!HGPreviewAssetURL([NSURL URLWithString:@"http://release-assets.githubusercontent.com/github-production-release-asset/1/file"]));
}

static void testArchive(NSURL *root) {
    NSFileManager *files = NSFileManager.defaultManager;
    NSString *identifier = @"com.opqrapp.r6.dev.archive";
    NSURL *cache = [root URLByAppendingPathComponent:identifier];
    NSURL *outside = [root URLByAppendingPathComponent:@"other"];
    assert([files createDirectoryAtURL:outside withIntermediateDirectories:NO attributes:nil error:NULL]);
    assert([files createSymbolicLinkAtURL:cache withDestinationURL:outside error:NULL]);
    assert(![[HGPreviewArchive alloc] initWithCache:root identifier:identifier build:@"29"]);
    assert(![files contentsOfDirectoryAtPath:outside.path error:NULL].count);
    assert([files removeItemAtURL:cache error:NULL]);

    NSData *original = [@"test" dataUsingEncoding:NSUTF8StringEncoding];
    NSData *other = [@"user" dataUsingEncoding:NSUTF8StringEncoding];
    HGPreviewArchive *archive = [[HGPreviewArchive alloc] initWithCache:root identifier:identifier build:@"29"];
    assert([archive append:original]);
    NSURL *partial = [archive seal:4];
    assert(partial && [other writeToURL:partial atomically:YES]);
    assert(![archive publish]);
    archive = nil;
    assert([[NSData dataWithContentsOfURL:partial] isEqual:other]);

    archive = [[HGPreviewArchive alloc] initWithCache:root identifier:identifier build:@"29"];
    assert([archive append:original] && [archive seal:4] && [archive publish]);
    NSURL *file = archive.verifiedURL;
    NSURL *moved = [outside URLByAppendingPathComponent:@"moved.zip"];
    assert([files moveItemAtURL:file toURL:moved error:NULL]);
    assert([files createSymbolicLinkAtURL:file withDestinationURL:moved error:NULL]);
    assert(!archive.verifiedURL);
    archive = nil;
    assert([[NSData dataWithContentsOfURL:moved] isEqual:original]);

    archive = [[HGPreviewArchive alloc] initWithCache:root identifier:identifier build:@"29"];
    assert([archive append:original] && [archive seal:4] && [archive publish]);
    file = archive.verifiedURL;
    assert([other writeToURL:file atomically:NO]);
    assert(!archive.verifiedURL);
    archive = nil;
    assert([[NSData dataWithContentsOfURL:file] isEqual:other]);

    HGPreviewArchive *second = [[HGPreviewArchive alloc] initWithCache:root identifier:identifier build:@"29"];
    assert([second append:original] && [second seal:4] && [second publish]);
    NSURL *secondFile = second.verifiedURL;
    archive = [[HGPreviewArchive alloc] initWithCache:root identifier:identifier build:@"29"];
    assert([archive append:original] && [archive seal:4] && [archive publish]);
    file = archive.verifiedURL;
    assert(file && ![file isEqual:secondFile]);
    archive = nil;
    assert(![files fileExistsAtPath:file.path]);
    assert([second.verifiedURL isEqual:secondFile]);
    HGDevUpdatePreview *session = [HGDevUpdatePreview new];
    session.archive = second;
    second = nil;
    assert([files fileExistsAtPath:secondFile.path]);
    [session stop];
    assert(![files fileExistsAtPath:secondFile.path]);
}

static void testDriver(NSURL *root) {
    HGDevUpdatePreview *preview = [HGDevUpdatePreview new];
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.protocolClasses = @[PreviewProtocol.class];
    preview.cache = root;
    preview.identifier = @"com.opqrapp.r6.dev.test";
    NSURL *folder = [[root URLByAppendingPathComponent:preview.identifier] URLByAppendingPathComponent:@"Downloads"];
    __block BOOL hold = NO;
    __block NSDictionary *version;
    NSMutableArray *events = [NSMutableArray array];
    preview.hold = ^BOOL{ return hold; };
    preview.publish = ^(UpdateEvent event, uint64_t value, NSData *data) {
        assert(NSThread.isMainThread);
        [events addObject:@(event)];
        if (event == Available) version = [NSJSONSerialization JSONObjectWithData:data options:0 error:NULL];
        if (event == Expected) assert(value == 4);
        if (event == Received) assert(value == payload.length);
        if (event == Failed) assert(data.length);
    };
    feedStatus = 503;
    feedData = feed(item(@"beta", @"29", @"0.1.2"));
    [preview start:[NSURL URLWithString:@"https://example.invalid/appcast.xml"] configuration:configuration];
    assert(preview.timer.timeInterval == 5 && preview.task);
    NSURLSessionTask *first = preview.task;
    [preview.timer fire];
    assert(first == preview.task);
    settle(preview);
    assert(events.count == 0);
    feedStatus = 200;
    [preview.timer fire];
    settle(preview);
    assert([version[@"build"] isEqual:@"29"] && [version[@"file_id"] length]);
    feedData = feed(item(@"beta", @"30", @"0.1.3"));
    [preview download];
    settle(preview);
    assert([version[@"build"] isEqual:@"30"] && downloads == 0);
    NSString *sameBuild = item(@"beta", @"30", @"0.1.3");
    feedData = feed([sameBuild stringByReplacingOccurrencesOfString:@"beta.9" withString:@"beta.10"]);
    [preview download];
    settle(preview);
    assert([version[@"file_id"] containsString:@"beta.10"] && downloads == 0);
    validFeed = NO;
    [preview download];
    settle(preview);
    assert([events.lastObject isEqual:@(Failed)] && downloads == 0);
    validFeed = YES;
    payload = [@"test" dataUsingEncoding:NSUTF8StringEncoding];
    pauseTransfer = YES;
    [preview download];
    waitUntil(^BOOL{ return preview.transfer != nil; });
    [preview URLSession:preview.downloads dataTask:preview.transfer didReceiveData:payload];
    assert(preview.received == 4);
    [preview.timer fire];
    assert(!preview.task);
    NSURLSessionTask *old = preview.transfer;
    [preview cancel];
    [preview URLSession:preview.downloads task:old didCompleteWithError:nil];
    assert(!preview.transfer && !preview.verifying);
    assert(![NSFileManager.defaultManager contentsOfDirectoryAtPath:folder.path error:NULL].count);
    pauseTransfer = NO;
    validArchive = NO;
    [preview download];
    settle(preview);
    assert([events.lastObject isEqual:@(Failed)]);
    assert(![NSFileManager.defaultManager contentsOfDirectoryAtPath:folder.path error:NULL].count);
    validArchive = YES;
    [events removeAllObjects];
    [preview download];
    settle(preview);
    NSArray *success = @[@(Started), @(Expected), @(Received), @(PreviewVerifying), @(PreviewSaved)];
    assert([events isEqual:success]);
    NSURL *file = [preview fileForRestart];
    assert([file.pathExtension isEqual:@"zip"] && [[NSData dataWithContentsOfURL:file] isEqual:payload]);
    [preview.timer fire];
    settle(preview);
    assert([events isEqual:success]);
    hold = YES;
    feedData = feed(@"");
    [preview.timer fire];
    assert(!preview.task && [events isEqual:success]);
    assert([payload writeToURL:file atomically:YES]);
    assert(![preview fileForRestart] && [events.lastObject isEqual:@(Failed)]);
    assert([[NSData dataWithContentsOfURL:file] isEqual:payload]);
    hold = NO;
    [preview.timer fire];
    settle(preview);
    assert([events.lastObject isEqual:@(NotFound)]);
    feedData = feed(item(@"beta", @"30", @"0.1.3"));
    [preview.timer fire];
    settle(preview);
    [preview download];
    settle(preview);
    NSURL *previous = [preview fileForRestart];
    assert(previous && [NSFileManager.defaultManager fileExistsAtPath:previous.path]);
    feedData = feed(item(@"beta", @"31", @"0.1.4"));
    [preview.timer fire];
    settle(preview);
    assert(![NSFileManager.defaultManager fileExistsAtPath:previous.path]);
    payload = [NSMutableData dataWithLength:5];
    [preview download];
    settle(preview);
    assert([events.lastObject isEqual:@(Failed)]);
    payload = [NSMutableData dataWithLength:2];
    [preview download];
    settle(preview);
    assert([events.lastObject isEqual:@(Failed)]);
    pauseTransfer = YES;
    [preview download];
    waitUntil(^BOOL{ return preview.transfer != nil; });
    [preview URLSession:preview.downloads dataTask:preview.transfer didReceiveData:payload];
    assert(preview.received == 2);
    NSTimer *timer = preview.timer;
    [preview stop];
    assert(!timer.valid && !preview.task && !preview.session && !preview.transfer && !preview.downloads);
    assert([NSFileManager.defaultManager contentsOfDirectoryAtPath:folder.path error:NULL].count == 1);
}

int main(void) {
    @autoreleasepool {
        signature = [[NSMutableData dataWithLength:64] base64EncodedStringWithOptions:0];
        testFeed();
        NSURL *root = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        assert([NSFileManager.defaultManager createDirectoryAtURL:root withIntermediateDirectories:NO attributes:nil error:NULL]);
        char path[PATH_MAX];
        assert(realpath(root.fileSystemRepresentation, path));
        NSURL *resolved = [NSURL fileURLWithFileSystemRepresentation:path isDirectory:YES relativeToURL:nil];
        testArchive(resolved);
        testDriver(resolved);
        assert([NSFileManager.defaultManager removeItemAtURL:root error:NULL]);
    }
    return 0;
}
