#import "InputView.h"
#import "Profiler.h"
#import "Diagnostics.h"

// The auxiliary windows use the same native host. Each owns
// an isolated Blood handle with no database, sync worker or autosave timer.
static BOOL HGPresentProfile(uint64_t handle, HGProfilerRange range, NSData *data, NSTimeInterval end) {
    NSUInteger n = data.length / sizeof(HGProfilerBucket);
    if (n == 0 || n > HGProfilerMaxBuckets)
        return hg_profile_failed(handle);
    const HGProfilerBucket *buckets = data.bytes;
    // Process gauges and transfer totals, then an independent count, mean and peak per frame metric.
    enum { fields = 22 };
    double values[HGProfilerMaxBuckets][fields];
    NSDateFormatter *formatter = [NSDateFormatter new];
    formatter.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
    formatter.dateFormat = @"MM/dd HH:mm:ss";
    NSTimeInterval duration = HGProfilerDuration(range);
    NSMutableArray<NSString *> *labels = [NSMutableArray arrayWithCapacity:n + 1];
    for (NSUInteger i = 0; i <= n; i++) {
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:end - duration * (n - i) / n];
        [labels addObject:[formatter stringFromDate:date]];
        if (i == n) break;
        HGProfilerBucket b = buckets[i];
        double row[] = {b.count, b.cpu, b.cpuMax, b.footprint, b.footprintMax, b.resident, b.residentMax,
                        b.heap, b.heapMax, b.editor, b.editorMax, b.sent, b.received,
                        b.fpsCount, b.fps, b.fpsMax, b.renderCount, b.render, b.renderMax,
                        b.gpuCount, b.gpu, b.gpuMax};
        static_assert(sizeof(row) == sizeof(values[i]));
        memcpy(values[i], row, sizeof(row));
    }
    NSData *text = [[labels componentsJoinedByString:@"\n"] dataUsingEncoding:NSUTF8StringEncoding];
    return hg_profile_data(handle, end, NSDate.date.timeIntervalSince1970, &values[0][0], n * fields,
                           text.bytes, text.length);
}

@interface HGComponentWindow : NSObject <NSWindowDelegate>
@property(nonatomic, strong) NSWindow *window;
@property(nonatomic, strong) HGInputView *view;
@property(nonatomic) NSUInteger request;
@property(nonatomic, strong) NSTimer *logRefresh;
@property(nonatomic) uint64_t logRevision;
- (void)loadProfile:(BOOL)automatic;
- (void)loadLogs:(uint64_t)target;
@end

static HGComponentWindow *gallery, *profiler, *logs;

@implementation HGComponentWindow
- (void)windowDidBecomeKey:(NSNotification *)note { [_view refreshFocus]; }
- (void)windowDidResignKey:(NSNotification *)note { [_view refreshFocus]; }
- (void)windowDidChangeOcclusionState:(NSNotification *)note { [_view paint]; }
- (void)windowDidMove:(NSNotification *)note { [_view.inputContext invalidateCharacterCoordinates]; }

- (void)windowWillClose:(NSNotification *)note {
    _window.delegate = nil;
    [_view stop];
    _window.contentView = nil;
    uint64_t handle = _view.sessionHandle;
    if (!hg_gallery_close(handle)) NSLog(@"Could not release component gallery");
    if (self == profiler) {
        HGSetProfilerRefresh(0, nil);
        profiler = nil;
    } else if (self == logs) {
        [_logRefresh invalidate];
        logs = nil;
    } else gallery = nil;
}

- (void)loadLogs:(uint64_t)target {
    uint64_t revision = _logRevision;
    NSData *snapshot = HGLogSnapshot(&revision, target != 0);
    if (snapshot && hg_logs_update(_view.handle, snapshot.bytes, snapshot.length, target)) {
        _logRevision = revision;
        [_view paint];
    }
}

- (void)loadProfile:(BOOL)automatic {
    double end = 0;
    HGProfilerRange range = hg_profile_query(_view.handle, &end, 1);
    if (automatic && end != 0) return;
    NSUInteger request = ++_request;
    HGQueryProfiler(range, end, ^(NSData *data, NSTimeInterval until) {
        if (self != profiler || request != self.request) return;
        double requestedEnd = 0;
        if (range != (HGProfilerRange)hg_profile_query(self.view.handle, &requestedEnd, 1)) return;
        if (requestedEnd != end) {
            // A click can pin the old graph while its new interval is loading.
            if (requestedEnd != 0) [self loadProfile:NO];
            return;
        }
        if (HGPresentProfile(self.view.handle, range, data, until)) [self.view paint];
    });
}
@end

typedef NS_ENUM(NSUInteger, HGToolWindow) { HGComponentsWindow, HGProfileWindow, HGLogsWindow };

static HGComponentWindow *openTool(HGToolWindow kind) {
    NSCAssert(NSThread.isMainThread, @"Tools must run on the main thread");
    NSRect frame;
    uint64_t handle;
    NSString *title;
    switch (kind) {
        case HGComponentsWindow:
            frame = NSMakeRect(0, 0, 884, 638);
            title = @"UI 컴포넌트 둘러보기";
            handle = hg_gallery_open();
            break;
        case HGProfileWindow:
            frame = NSMakeRect(0, 0, 960, 638);
            title = @"성능 프로파일러";
            handle = hg_profile_open();
            break;
        case HGLogsWindow:
            frame = NSMakeRect(0, 0, 1020, 660);
            title = @"로그";
            handle = hg_logs_open();
            break;
    }
    HGInputView *view = handle ? [[HGInputView alloc] initWithFrame:frame handle:handle] : nil;
    if (!view) {
        if (handle) hg_gallery_close(handle);
        NSBeep();
        return nil;
    }
    NSWindowStyleMask style = NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
        NSWindowStyleMaskMiniaturizable | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView;
    NSWindow *window = [[NSWindow alloc] initWithContentRect:frame styleMask:style
                                                    backing:NSBackingStoreBuffered defer:NO];
    HGComponentWindow *tool = [HGComponentWindow new];
    tool.view = view;
    tool.window = window;
    window.title = title;
    window.delegate = tool;
    window.releasedWhenClosed = NO;
    window.contentMinSize = NSMakeSize(kind == HGLogsWindow ? 840 : 786, 584);
    window.acceptsMouseMovedEvents = YES;
    view.accessibilityLabel = kind == HGComponentsWindow ? @"컴포넌트 입력 예시" : title;
    installWorkspaceChrome(window, view);
    [view connectKeys];
    [window center];
    [window makeKeyAndOrderFront:nil];
    [window makeFirstResponder:view];
    [view send:(HGEvent){.op = HGResize, .x = view.bounds.size.width, .y = view.bounds.size.height} text:nil];
    [view refreshFocus];
    return tool;
}

void showComponentGallery(void) {
    if (gallery) [gallery.window makeKeyAndOrderFront:nil];
    else gallery = openTool(HGComponentsWindow);
}

void showProfiler(HGInputView *source) {
    if (!profiler) {
        profiler = openTool(HGProfileWindow);
        if (!profiler) return;
    } else if (source != profiler.view) {
        [profiler.window makeKeyAndOrderFront:nil];
    }
    __weak HGComponentWindow *owner = profiler;
    HGSetProfilerRefresh(hg_profile_interval(profiler.view.handle), ^{
        if (owner == profiler && (profiler.window.occlusionState & NSWindowOcclusionStateVisible)) {
            [profiler loadProfile:YES];
        }
    });
    [profiler loadProfile:NO];
}

void showLogs(uint64_t target) {
    if (!logs) {
        logs = openTool(HGLogsWindow);
        if (!logs) return;
        logs.logRefresh = [NSTimer scheduledTimerWithTimeInterval:1 repeats:YES block:^(NSTimer *timer) {
            if (timer == logs.logRefresh && (logs.window.occlusionState & NSWindowOcclusionStateVisible))
                [logs loadLogs:0];
        }];
    } else {
        [logs.window makeKeyAndOrderFront:nil];
    }
    [logs loadLogs:target];
}
