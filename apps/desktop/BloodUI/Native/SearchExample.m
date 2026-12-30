#ifndef R6_RELEASE
#import "InputView.h"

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
