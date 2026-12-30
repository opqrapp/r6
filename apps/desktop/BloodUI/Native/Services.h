#pragma once

#import <Foundation/Foundation.h>
#include "outline.h"

NS_ASSUME_NONNULL_BEGIN

bool R6LoginRandom(uint8_t *output, size_t count);
bool R6LoginOpen(NSURL *url);
NSData *_Nullable R6LoginRead(NSString *service, NSString *account, int32_t *status);
int32_t R6LoginSave(NSString *service, NSString *account, NSString *label, NSData *data);
int32_t R6LoginRemove(NSString *service, NSString *account);

typedef void (^R6LoginReply)(NSString *_Nullable value, uint64_t status);

@interface R6LoginListener : NSObject
- (nullable instancetype)initWithState:(NSString *)state product:(NSString *)product;
- (void)start:(R6LoginReply)reply;
- (void)receive:(R6LoginReply)reply;
- (void)timeout;
- (void)close;
@end

NS_ASSUME_NONNULL_END
