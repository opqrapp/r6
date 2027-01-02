#pragma once

#import <Foundation/Foundation.h>
#import "StoreCodes.h"

// Only bounded, sanitized events are retained in this process.
int64_t HGRecordRequest(NSDictionary *request, NSInteger status);
void HGRecordStoreFailure(HGStoreOp operation);
void HGReadServerLogs(NSFileHandle *input);
NSData *HGLogSnapshot(uint64_t *revision, BOOL force);
