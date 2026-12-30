#import <AppKit/AppKit.h>

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        if (argc != 2) return EXIT_FAILURE;
        NSString *path = [[NSString stringWithUTF8String:argv[1]] precomposedStringWithCanonicalMapping];
        for (NSRunningApplication *app in NSWorkspace.sharedWorkspace.runningApplications) {
            if ([app.bundleURL.path.precomposedStringWithCanonicalMapping isEqualToString:path]) {
                [app terminate];
            }
        }
    }
    return EXIT_SUCCESS;
}
