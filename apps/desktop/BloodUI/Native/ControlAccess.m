#import "InputView.h"

// AppKit never retains a pointer to a Blood object. The bridge rechecks the
// visible part, command arguments and label before accepting a delayed press.
@interface HGControlElement : NSAccessibilityElement
@property(nonatomic, weak) HGInputView *owner;
@property(nonatomic) HGEvent activation;
@end

@implementation HGControlElement
- (BOOL)accessibilityPerformPress {
    HGInputView *view = self.owner;
    if (!view.window.visible || view.window.attachedSheet || !self.accessibilityEnabled ||
        view.hasMarkedText) return NO;
    return [view send:self.activation text:self.accessibilityLabel];
}
@end

static NSAccessibilityRole nativeRole(uint64_t role) {
    switch (role) {
        case 2: return NSAccessibilityCheckBoxRole;
        case 3: case 4: return NSAccessibilityRadioButtonRole;
        default: return NSAccessibilityButtonRole;
    }
}

@implementation HGInputView (ControlAccess)
- (NSArray<HGControlElement *> *)controlElements {
    if (!self.window.visible || !self.sessionHandle) return @[];
    NSData *json = [[self textForKey:71] dataUsingEncoding:NSUTF8StringEncoding];
    if (!json || json.length > 4 * 1024 * 1024) return @[];
    NSArray *parts = [NSJSONSerialization JSONObjectWithData:json options:0 error:nil];
    if (![parts isKindOfClass:NSArray.class] || parts.count > 1024) return @[];
    NSMutableArray *children = [NSMutableArray arrayWithCapacity:parts.count];
    NSUInteger index = 0;
    for (NSDictionary *part in parts) {
        HGControlElement *element = [HGControlElement new];
        element.owner = self;
        element.accessibilityParent = self;
        uint64_t role = [part[@"role"] unsignedLongLongValue];
        BOOL menuItem = [part[@"op"] unsignedLongLongValue] == 611;
        element.accessibilityRole = menuItem ? NSAccessibilityMenuItemRole : nativeRole(role);
        if (role == 5 && ![part[@"op"] unsignedLongLongValue]) element.accessibilityRole = NSAccessibilityStaticTextRole;
        element.accessibilityLabel = part[@"label"];
        element.accessibilityEnabled = [part[@"enabled"] boolValue];
        element.accessibilityFocused = [part[@"focused"] boolValue];
        if (role == 2 || role == 3 || role == 4) element.accessibilityValue = part[@"selected"];
        element.accessibilitySelected = [part[@"selected"] boolValue];
        NSRect rect = NSMakeRect([part[@"x"] doubleValue], [part[@"y"] doubleValue],
                                 [part[@"w"] doubleValue], [part[@"h"] doubleValue]);
        element.accessibilityFrame = [self.window convertRectToScreen:[self convertRect:rect toView:nil]];
        element.activation = (HGEvent){.op = 661, .a = index++, .b = [part[@"op"] unsignedLongLongValue],
            .c = [part[@"a"] unsignedLongLongValue], .d = [part[@"b"] unsignedLongLongValue]};
        [children addObject:element];
    }
    return children;
}

- (NSArray *)accessibilityChildren { return [self controlElements]; }

- (id)accessibilityHitTest:(NSPoint)point {
    for (NSAccessibilityElement *child in [self.controlElements reverseObjectEnumerator]) {
        if (NSPointInRect(point, child.accessibilityFrame)) return child;
    }
    return self;
}

- (id)accessibilityFocusedUIElement {
    if (hg_query(self.handle, 73) == 1 || hg_pane_menu_state(self.handle)) {
        for (NSAccessibilityElement *child in self.controlElements) {
            if (child.accessibilityFocused) return child;
        }
    }
    return self;
}

- (BOOL)navigateControls:(NSEvent *)event {
    NSEventModifierFlags options = NSEventModifierFlagCommand | NSEventModifierFlagControl |
                                   NSEventModifierFlagShift | NSEventModifierFlagOption;
    if (event.keyCode == 125 && (event.modifierFlags & options) == NSEventModifierFlagOption &&
        (hg_query(self.handle, 73) == 1 || hg_query(self.handle, 28) != 0)) {
        return [self send:(HGEvent){.op = 660, .a = 9} text:nil];
    }
    if (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))
        return NO;
    BOOL active = hg_query(self.handle, 73) == 1;
    if ((event.keyCode == 115 || event.keyCode == 119) && hg_pane_menu_state(self.handle)) {
        [self send:(HGEvent){.op = 660, .a = event.keyCode == 115 ? 5 : 6} text:nil];
        NSAccessibilityPostNotification(self, NSAccessibilityFocusedUIElementChangedNotification);
        return YES;
    }
    if (event.keyCode != 97 && !active) return NO;
    uint64_t key;
    switch (event.keyCode) {
        case 97: case 48: key = event.modifierFlags & NSEventModifierFlagShift ? 2 : 1; break;
        case 124: case 125: key = 3; break;
        case 123: case 126: key = 4; break;
        case 115: key = 5; break;
        case 119: key = 6; break;
        case 36: case 76: case 49: key = 7; break;
        case 53: key = 8; break;
        default:
            [self send:(HGEvent){.op = 660, .a = 8} text:nil];
            return NO;
    }
    if (key == 7 && event.isARepeat) return YES;
    BOOL moved = [self send:(HGEvent){.op = 660, .a = key} text:nil];
    if (moved) NSAccessibilityPostNotification(self, NSAccessibilityFocusedUIElementChangedNotification);
    return active || moved;
}
@end
