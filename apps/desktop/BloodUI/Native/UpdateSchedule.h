#pragma once
#import <Foundation/Foundation.h>

// Sparkle's own scheduler clamps shorter intervals to one hour.
static inline NSTimer *HGStartUpdateChecks(SPUUpdater *updater, NSTimeInterval interval, BOOL (^ready)(void)) {
    NSCAssert(NSThread.isMainThread, @"Sparkle requires the main thread");
    if (!isfinite(interval) || interval < 1) interval = 60;
    NSTimer *timer = [NSTimer timerWithTimeInterval:interval repeats:YES block:^(__unused NSTimer *tick) {
        if (updater.automaticallyChecksForUpdates && !updater.sessionInProgress && ready()) {
            [updater checkForUpdatesInBackground];
        }
    }];
    [NSRunLoop.mainRunLoop addTimer:timer forMode:NSRunLoopCommonModes];
    [timer fire];
    return timer;
}
