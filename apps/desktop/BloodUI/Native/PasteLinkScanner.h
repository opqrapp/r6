#pragma once
#import <Foundation/Foundation.h>

typedef struct {
    NSRange range;
    NSRange label;
    NSRange rawTarget;
    BOOL escaped;
    BOOL image;
} HGPasteLink;

void HGScanPasteLinks(NSString *source, void (^visit)(HGPasteLink token, NSString *target));
NSIndexSet *HGPasteCodeSpans(NSString *source);
