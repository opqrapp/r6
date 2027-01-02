#pragma once
#import <Foundation/Foundation.h>

// Shared with Services/update_events.blood. Blood keeps the version, approved
// action, progress and pending state. Only the native callbacks stay here.
typedef NS_ENUM(uint64_t, UpdateEvent) {
    Refresh = 0, Checking, Available, Downloaded, Installing, Scheduled, Recorded,
    Started, Expected, Received, Extracting, Ready, Failed, Aborted, NotFound, Rejected, Installed, Dismissed,
    Transfer, RetryTermination, PreviewVerifying, PreviewSaved, PreviewRestartFailed
};
