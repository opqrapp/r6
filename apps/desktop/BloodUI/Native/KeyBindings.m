#import "InputView.h"
#import "ShortcutInput.h"
#import <objc/runtime.h>

static char monitorKey, revisionKey, chordKey;

static NSEventModifierFlags flagsFor(uint64_t bits) {
    return (bits & 1 ? NSEventModifierFlagCommand : 0) |
           (bits & 2 ? NSEventModifierFlagShift : 0) |
           (bits & 4 ? NSEventModifierFlagOption : 0) |
           (bits & 8 ? NSEventModifierFlagControl : 0);
}

static void resetEquivalents(NSMenu *menu, uint64_t handle) {
    for (NSMenuItem *item in menu.itemArray) {
        if (item.submenu) resetEquivalents(item.submenu, handle);
        if (item.action != @selector(performCommand:) && item.action != @selector(chooseOutline:)) continue;
        if (item.tag == 140 || item.tag == 141 || (item.tag == 101 && !item.representedObject)) continue;
        uint64_t code = hg_binding(handle, item.tag, [item.representedObject unsignedLongLongValue]);
        unichar key = code >> 16 ? (unichar)(code >> 16) : code & 255;
        item.keyEquivalent = key ? [NSString stringWithCharacters:&key length:1] : @"";
        item.keyEquivalentModifierMask = flagsFor(code >> 8);
    }
}

// When a Korean input source is active, the command key uses the Latin side
// of the keyboard. Keep the current layout whenever it provides ASCII.
static NSString *keyName(NSEvent *event) {
    switch (event.keyCode) {
        case 36: case 76: return @"\r";
        case 48: return @"\t";
        case 51: return @"\x7f";
        case 53: return @"\x1b";
    }
    NSString *raw = event.charactersIgnoringModifiers;
    unichar special = raw.length == 1 ? [raw characterAtIndex:0] : 0;
    if (special >= 0xf700) return [NSString stringWithCharacters:&special length:1];
    NSEventModifierFlags layout = event.modifierFlags & NSEventModifierFlagCommand;
    NSString *key = [event charactersByApplyingModifiers:layout].lowercaseString;
    if (key.length == 1 && [key characterAtIndex:0] < 128) return key;
    static const char letters[] = "asdfhgzxcv bqwerty123465=97-80]ou[ip\rlj'k;\\,/nm.";
    if (event.keyCode >= sizeof(letters)-1) return key;
    unichar code = letters[event.keyCode];
    return [NSString stringWithCharacters:&code length:1];
}

static BOOL tableKey(HGInputView *view, NSEvent *event, NSEventModifierFlags flags) {
    if (flags & (NSEventModifierFlagCommand | NSEventModifierFlagControl | NSEventModifierFlagOption)) return NO;
    BOOL shift = (flags & NSEventModifierFlagShift) != 0;
    if (shift && event.keyCode != 36 && event.keyCode != 76) return NO;
    HGEvent key = {.op = HGMove};
    switch (event.keyCode) {
        case 36: case 49: case 76: key.op = HGNewline; key.a = shift; break;
        case 115: key.a = 2; break;
        case 119: key.a = 3; break;
        case 116: key.a = 6; break;
        case 121: key.a = 7; break;
        default: return NO;
    }
    if (!hg_shortcut_table(view.handle)) return NO;
    if (key.op == HGNewline && event.isARepeat) return YES;
    return [view send:key text:nil];
}

@implementation HGInputView (KeyBindings)
- (void)updateMenus {
    if (hg_query(self.handle, 74)) return;
    uint64_t revision = hg_query(self.handle, 17);
    if ([objc_getAssociatedObject(self, &revisionKey) unsignedLongLongValue] == revision) return;
    objc_setAssociatedObject(self, &revisionKey, @(revision), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    resetEquivalents(NSApp.mainMenu, self.handle);
}

- (void)connectKeys {
    __weak HGInputView *weak = self;
    __block HGShortcutPress held = {0};
    id monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *e) {
        HGInputView *view = weak;
        if (!view || e.window != view.window || view.window.firstResponder != view || view.window.attachedSheet) return e;
        if (shortcutRepeat(&held, e.keyCode, e.isARepeat, view.handle)) return nil;
        if (view.hasMarkedText) return e;
        NSEventModifierFlags f = e.modifierFlags;
        BOOL recording = hg_query(view.handle, 16);
        if (recording && e.isARepeat) return nil;
        if (!recording && ([view navigateControls:e] || tableKey(view, e, f))) return nil;
        NSString *raw = e.charactersIgnoringModifiers;
        unichar special = raw.length == 1 ? [raw characterAtIndex:0] : 0;
        BOOL function = special >= NSF1FunctionKey && special <= NSF19FunctionKey;
        if (!recording && !function && !(f & (NSEventModifierFlagCommand | NSEventModifierFlagControl))) return e;
        uint64_t mods = (f & NSEventModifierFlagCommand ? 1 : 0) |
                        (f & NSEventModifierFlagShift ? 2 : 0) |
                        (f & NSEventModifierFlagOption ? 4 : 0) |
                        (f & NSEventModifierFlagControl ? 8 : 0);
        BOOL handled = [view send:(HGEvent){.op = 35, .a = mods} text:keyName(e)];
        [objc_getAssociatedObject(view, &chordKey) invalidate];
        if (hg_query(view.handle, 19)) {
            NSTimer *expire = [NSTimer scheduledTimerWithTimeInterval:5 repeats:NO block:^(__unused NSTimer *t) {
                HGInputView *target = weak;
                if (target && hg_query(target.handle, 19)) [target send:(HGEvent){.op = 37} text:nil];
            }];
            objc_setAssociatedObject(view, &chordKey, expire, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return handled ? nil : e;
    }];
    objc_setAssociatedObject(self, &monitorKey, monitor, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)disconnectKeys {
    id monitor = objc_getAssociatedObject(self, &monitorKey);
    [objc_getAssociatedObject(self, &chordKey) invalidate];
    if (monitor) [NSEvent removeMonitor:monitor];
    objc_setAssociatedObject(self, &monitorKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

- (void)rightMouseDown:(NSEvent *)event {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if ([self send:(HGEvent){.op = 36, .x = p.x, .y = p.y} text:nil]) return;
    if (hg_hit(self.handle, p.x, p.y) == UINT64_MAX) return;
    NSMenu *menu = [NSMenu new];
    NSMenu *extra = [NSApp.mainMenu itemWithTitle:@"추가"].submenu;
    for (NSString *title in @[@"편집", @"선택", @"서식", @"개요", @"행 및 가지"]) {
        NSMenuItem *item = [NSApp.mainMenu itemWithTitle:title] ?: [extra itemWithTitle:title];
        if (item) [menu addItem:item.copy];
    }
    [NSMenu popUpContextMenu:menu withEvent:event forView:self];
}
@end
