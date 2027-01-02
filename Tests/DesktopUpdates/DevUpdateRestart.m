#import "DevUpdateRestart.h"
#include <assert.h>

// Relaunch this Foundation-only fixture, never the editor or a downloaded file.
int main(void) {
    @autoreleasepool {
        alarm(10);
        if ([NSProcessInfo.processInfo.arguments containsObject:HGWaitForDevExit]) {
            return HGWaitForPreviousDev() ? EXIT_SUCCESS : EXIT_FAILURE;
        }
        assert(HGWaitForPreviousDev());
        assert(!HGLaunchNextDev(nil));
        for (NSNumber *cleanExit in @[@NO, @YES]) {
            NSPipe *gate = [NSPipe pipe];
            if (!cleanExit.boolValue) [gate.fileHandleForWriting writeData:[NSData dataWithBytes:"x" length:1]];
            NSTask *next = HGLaunchNextDev(gate);
            assert(next && [next.executableURL isEqual:NSBundle.mainBundle.executableURL]);
            assert(next.arguments.count == 1 && [next.arguments.firstObject isEqual:HGWaitForDevExit]);
            [gate.fileHandleForWriting closeFile];
            [next waitUntilExit];
            assert(next.terminationReason == NSTaskTerminationReasonExit);
            assert(next.terminationStatus == (cleanExit.boolValue ? EXIT_SUCCESS : EXIT_FAILURE));
        }
    }
}
