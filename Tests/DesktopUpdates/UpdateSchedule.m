#import <Foundation/Foundation.h>
#include <assert.h>

// Exercise the production scheduler without linking Sparkle or opening a window.
@interface SPUUpdater : NSObject
@property(nonatomic) BOOL automaticallyChecksForUpdates;
@property(nonatomic) BOOL sessionInProgress;
@property(nonatomic) NSUInteger checks;
@end

@implementation SPUUpdater
- (void)checkForUpdatesInBackground {
    assert(!self.sessionInProgress);
    self.sessionInProgress = YES;
    self.checks++;
}
@end

#import "UpdateSchedule.h"

int main(void) {
    @autoreleasepool {
        SPUUpdater *updater = [SPUUpdater new];
        updater.automaticallyChecksForUpdates = YES;
        __block BOOL pending = NO;
        NSTimer *timer = HGStartUpdateChecks(updater, 60, ^BOOL{ return !pending; });
        assert(timer.valid && timer.timeInterval == 60 && updater.checks == 1);
        [timer fire];
        assert(updater.checks == 1);
        updater.sessionInProgress = NO;
        pending = YES;
        [timer fire];
        assert(updater.checks == 1);
        pending = NO;
        [timer fire];
        assert(updater.checks == 2);
        updater.sessionInProgress = NO;
        updater.automaticallyChecksForUpdates = NO;
        [timer fire];
        assert(updater.checks == 2);
        [timer invalidate];

        NSTimer *disabled = HGStartUpdateChecks(updater, 0, ^BOOL{ return YES; });
        assert(disabled.timeInterval == 60 && updater.checks == 2);
        updater.automaticallyChecksForUpdates = YES;
        [disabled fire];
        assert(updater.checks == 3);
        updater.sessionInProgress = NO;
        [disabled invalidate];
        [disabled fire];
        assert(updater.checks == 3);
    }
    return 0;
}
