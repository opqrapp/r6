#pragma once
#import <Foundation/Foundation.h>

// Lossless UTF-8 for a page. Invalid UTF-16 has no representation.
NSData *_Nullable R6PageUTF8(NSString *_Nonnull text);

// Expand a validated ASCII suffix block by inserting prefix after every LF.
NSString *_Nullable R6ExpandASCII(NSString *_Nonnull prefix, const uint8_t *_Nonnull body,
                                 size_t length, size_t count);
