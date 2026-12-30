#ifndef R6_RELEASE
#import "InputView.h"

#ifdef R6_DESKTOP_BACKEND
extern bool r6_example_local(const uint8_t *, size_t);

bool dp_find_example_active(void) {
    return [NSProcessInfo.processInfo.arguments containsObject:@"--blood-find-example"];
}

bool dp_find_example_available(void) {
    NSData *bundle = [NSBundle.mainBundle.bundleIdentifier dataUsingEncoding:NSUTF8StringEncoding];
    return !dp_find_example_active() && r6_example_local(bundle.bytes, bundle.length);
}
#endif

@implementation HGInputView (SearchExample)
- (void)openFindExample:(id)sender {
    if (!dp_find_example_available() || !hg_query(self.handle, HGReady)) return;
    NSWorkspaceOpenConfiguration *config = NSWorkspaceOpenConfiguration.configuration;
    config.createsNewApplicationInstance = YES;
    config.arguments = @[@"--blood-find-example"];
    [NSWorkspace.sharedWorkspace openApplicationAtURL:NSBundle.mainBundle.bundleURL configuration:config
        completionHandler:^(NSRunningApplication *instance, NSError *error) {
            if (!instance && error) dispatch_async(dispatch_get_main_queue(), ^{ [NSApp presentError:error]; });
        }];
}
@end
#endif
