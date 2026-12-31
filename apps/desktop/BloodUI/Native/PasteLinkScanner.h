#pragma once
#import <Foundation/Foundation.h>

typedef struct {
    NSRange range;
    NSRange label;
    BOOL escaped;
    BOOL image;
} HGPasteLink;

void HGScanPasteLinks(NSString *source, void (^visit)(HGPasteLink token, NSString *target));
NSIndexSet *HGPasteCodeSpans(NSString *source);
