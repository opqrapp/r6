#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN
BOOL R6ImportPages(NSURL *source, NSURL *destination, NSError **error);
// One serialized owner. All row numbers here are one-based.
@interface R6Pages : NSObject
@property(nonatomic, readonly) uint64_t total;
@property(nonatomic, readonly) uint64_t first;
@property(nonatomic, readonly) uint64_t count;
@property(nonatomic, readonly, copy) NSString *text;
- (nullable instancetype)initWithURL:(NSURL *)url error:(NSError **)error;
- (BOOL)loadRow:(uint64_t)row error:(NSError **)error;
- (BOOL)saveText:(NSString *)text error:(NSError **)error;
- (BOOL)copyToURL:(NSURL *)url error:(NSError **)error;
- (BOOL)syncWithURL:(NSURL *)url error:(NSError **)error;
- (void)endRead;
- (void)close;
@end
NS_ASSUME_NONNULL_END
