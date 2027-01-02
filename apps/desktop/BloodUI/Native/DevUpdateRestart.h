#pragma once
#import <Foundation/Foundation.h>
#include <errno.h>
#include <fcntl.h>
#include <sys/stat.h>
#include <unistd.h>

static NSString *const HGWaitForDevExit = @"--wait-for-dev-exit";

// Start only the current executable. The old editor still owns the workspace
// lock, so its replacement must wait until the writing process has exited.
static NSTask *HGLaunchNextDev(NSPipe *gate) {
    NSURL *executable = NSBundle.mainBundle.executableURL;
    if (!executable || !gate || fcntl(gate.fileHandleForWriting.fileDescriptor, F_SETFD, FD_CLOEXEC) < 0)
        return nil;
    NSTask *next = [NSTask new];
    next.executableURL = executable;
    BOOL example = [NSProcessInfo.processInfo.arguments containsObject:@"--blood-find-example"];
    next.arguments = example ? @[HGWaitForDevExit, @"--blood-find-example"] : @[HGWaitForDevExit];
    next.standardInput = gate;
    return [next launchAndReturnError:NULL] ? next : nil;
}

static BOOL HGWaitForPreviousDev(void) {
    if (![NSProcessInfo.processInfo.arguments containsObject:HGWaitForDevExit]) return YES;
    struct stat input;
    if (fstat(STDIN_FILENO, &input) || !S_ISFIFO(input.st_mode)) return NO;
    char byte;
    ssize_t count;
    do { count = read(STDIN_FILENO, &byte, 1); } while (count < 0 && errno == EINTR);
    return count == 0;
}
