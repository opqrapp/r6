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
    if (view.inspecting || !view.window.visible || view.window.attachedSheet || !self.accessibilityEnabled ||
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
    NSData *json = [[self textForKey:HGTextControls] dataUsingEncoding:NSUTF8StringEncoding];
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
        BOOL menuItem = [part[@"op"] unsignedLongLongValue] == HGPaneItem;
        element.accessibilityRole = menuItem ? NSAccessibilityMenuItemRole : nativeRole(role);
        if (role == 5 && ![part[@"op"] unsignedLongLongValue]) element.accessibilityRole = NSAccessibilityStaticTextRole;
        element.accessibilityLabel = part[@"label"];
        element.accessibilityEnabled = [part[@"enabled"] boolValue];
        element.accessibilityFocused = [part[@"focused"] boolValue];
        if (role == 2 || role == 3 || role == 4) element.accessibilityValue = part[@"selected"];
        element.accessibilitySelected = [part[@"selected"] boolValue];
        if (menuItem && [part[@"checked"] boolValue]) element.accessibilityValue = @"✓";
        NSRect rect = NSMakeRect([part[@"x"] doubleValue], [part[@"y"] doubleValue],
                                 [part[@"w"] doubleValue], [part[@"h"] doubleValue]);
        element.accessibilityFrame = [self.window convertRectToScreen:[self convertRect:rect toView:nil]];
        element.activation = (HGEvent){.op = HGActivateControl, .a = index++, .b = [part[@"op"] unsignedLongLongValue],
            .c = [part[@"a"] unsignedLongLongValue], .d = [part[@"b"] unsignedLongLongValue]};
        [children addObject:element];
    }
    return children;
}

- (void)updateNameError {
    NSString *message = [self textForKey:HGTextNameError];
    if (!message.length && !self.accessibilityHelp.length) return;
    if ([self.accessibilityHelp isEqualToString:message]) return;
    self.accessibilityHelp = message.length ? message : nil;
    if (!message.length || !self.window.keyWindow || self.hasMarkedText) return;
    NSAccessibilityPostNotificationWithUserInfo(self, NSAccessibilityAnnouncementRequestedNotification, @{
        NSAccessibilityAnnouncementKey: message,
        NSAccessibilityPriorityKey: @(NSAccessibilityPriorityMedium)
    });
}

- (NSArray *)accessibilityChildren { return [self controlElements]; }

- (id)accessibilityHitTest:(NSPoint)point {
    for (NSAccessibilityElement *child in [self.controlElements reverseObjectEnumerator]) {
        if (NSPointInRect(point, child.accessibilityFrame)) return child;
    }
    return self;
}

- (id)accessibilityFocusedUIElement {
    if (hg_query(self.handle, HGControlsActive) == 1 || hg_pane_menu_state(self.handle)) {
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
        (hg_query(self.handle, HGControlsActive) == 1 || hg_query(self.handle, HGExplorerScope) != 0 ||
         inlineNameInput(hg_query(self.handle, HGField)))) {
        return [self send:(HGEvent){.op = HGControlKey, .a = HGControlMenu} text:nil];
    }
    if (event.modifierFlags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption))
        return NO;
    BOOL active = hg_query(self.handle, HGControlsActive) == 1;
    if ((event.keyCode == 115 || event.keyCode == 119) && hg_pane_menu_state(self.handle)) {
        [self send:(HGEvent){.op = HGControlKey, .a = event.keyCode == 115 ? HGControlFirst : HGControlLast} text:nil];
        NSAccessibilityPostNotification(self, NSAccessibilityFocusedUIElementChangedNotification);
        return YES;
    }
    if (event.keyCode != 97 && !active) return NO;
    HGControlNavigation key;
    switch (event.keyCode) {
        case 97: case 48: key = event.modifierFlags & NSEventModifierFlagShift ? HGControlPreviousGroup : HGControlNextGroup; break;
        case 124: case 125: key = HGControlNext; break;
        case 123: case 126: key = HGControlPrevious; break;
        case 115: key = HGControlFirst; break;
        case 119: key = HGControlLast; break;
        case 36: case 76: case 49: key = HGControlActivate; break;
        case 53: key = HGControlCancel; break;
        default:
            if (!hg_query(self.handle, HGReady)) return NO;
            [self send:(HGEvent){.op = HGControlKey, .a = HGControlCancel, .b = HGReleaseFocus} text:nil];
            return NO;
    }
    if (key == HGControlActivate && event.isARepeat) return YES;
    BOOL moved = [self send:(HGEvent){.op = HGControlKey, .a = key} text:nil];
    if (moved) NSAccessibilityPostNotification(self, NSAccessibilityFocusedUIElementChangedNotification);
    return active || moved;
}
@end
