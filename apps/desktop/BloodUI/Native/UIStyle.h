#pragma once
#import <Foundation/Foundation.h>
#import "outline.h"
#import "CommandArguments.h"
#import "CommandQueries.h"

static NSString *const uiStyleKey = @"r6.uiStyle";

// Every window reads the same preference. Only a deliberate selection publishes it.
static inline BOOL syncUIStyle(uint64_t handle, NSUserDefaults *defaults, BOOL gallery) {
    static NSDictionary<NSString *, NSNumber *> *styles;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        styles = @{@"desk": @(HGSettingDeskStyle), @"macOS": @(HGSettingMacOSStyle),
                   @"figma": @(HGSettingFigmaStyle)};
    });
    if (hg_query(handle, HGUIStyleChanged)) {
        if (gallery) return NO;
        uint64_t chosen = hg_query(handle, HGUIStyle);
        NSString *name = [styles allKeysForObject:@(chosen)].firstObject;
        if (!name || !hg_apply_ui_style(handle, chosen)) return NO;
        [defaults setObject:name forKey:uiStyleKey];
        return YES;
    }
    NSNumber *style = styles[[defaults stringForKey:uiStyleKey] ?: @""] ?: @(HGSettingDeskStyle);
    if (hg_query(handle, HGUIStyle) != style.unsignedLongLongValue)
        hg_apply_ui_style(handle, style.unsignedLongLongValue);
    return NO;
}
