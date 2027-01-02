#import "InputView.h"
#import <QuartzCore/QuartzCore.h>

// Traffic lights, titlebar drag and system palettes stay
// native. Blood measures the controls, hit tests them, and paints the content.
void installWorkspaceChrome(NSWindow *window, HGInputView *editor) {
    window.titleVisibility = NSWindowTitleHidden;
    window.titlebarAppearsTransparent = YES;
    window.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    window.tabbingMode = NSWindowTabbingModeDisallowed;
    window.movable = NO;
    window.backgroundColor = NSColor.windowBackgroundColor;
    editor.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    window.contentView = editor;
    window.initialFirstResponder = editor;
}

static uint64_t channel(CGFloat value) {
    return (uint64_t)lround(MIN(1.0, MAX(0.0, value)) * 255.0);
}

static NSString *const modeKey = @"r6.appearanceMode";
static NSString *const nightKey = @"r6.nightTheme";
static NSString *const spacingKey = @"r6.uiSpacing";

@implementation HGInputView (Appearance)
- (void)observeAppearance {
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(environmentChanged:)
                                              name:NSSystemColorsDidChangeNotification object:nil];
    [NSWorkspace.sharedWorkspace.notificationCenter addObserver:self selector:@selector(environmentChanged:)
        name:NSWorkspaceAccessibilityDisplayOptionsDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(environmentChanged:)
                                              name:modeKey object:nil];
}

- (void)environmentChanged:(NSNotification *)note {
    if (note.object == self) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        if (self.window.visible) {
            [self advanceMotion];
            [self scheduleMotion];
            [self paint];
        }
    });
}

- (void)syncAppearance:(uint64_t)handle {
    NSUserDefaults *defaults = NSUserDefaults.standardUserDefaults;
    NSArray *modes = @[@"system", @"light", @"dark"];
    uint64_t mode = [modes indexOfObject:[defaults stringForKey:modeKey] ?: @"system"];
    BOOL writing = [defaults boolForKey:nightKey];
    if (mode > 2) mode = 0;
    BOOL gallery = hg_query(handle, HGGalleryActive) == 1;
#ifndef R6_RELEASE
    gallery = gallery || dp_find_example_active();
#endif
    BOOL changed = !gallery && hg_query(handle, HGThemeChanged) == 1;
    if (gallery) {
        mode = hg_query(handle, HGThemeMode);
        writing = hg_query(handle, HGWritingMode) == 1;
    }
    if (changed) {
        mode = hg_query(handle, HGThemeMode);
        if (mode > 2) return;
        writing = hg_query(handle, HGWritingMode) == 1;
        [defaults setObject:modes[mode] forKey:modeKey];
        [defaults setBool:writing forKey:nightKey];
    }
    if (!gallery) {
        uint64_t choice = hg_sync_ui_spacing(handle, [defaults integerForKey:spacingKey]);
        if (choice != UINT64_MAX) {
            if (choice == 0) [defaults removeObjectForKey:spacingKey];
            else [defaults setInteger:choice forKey:spacingKey];
            changed = YES;
        }
    }
    uint64_t display = writing ? 2 : mode;
    NSAppearance *appearance = display == 0 ? nil : [NSAppearance appearanceNamed:
        display == 2 ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
    NSAppearanceName match = [NSApp.effectiveAppearance bestMatchFromAppearancesWithNames:
        @[NSAppearanceNameAqua, NSAppearanceNameDarkAqua]];
    NSWorkspace *workspace = NSWorkspace.sharedWorkspace;
    uint64_t flags = ([match isEqualToString:NSAppearanceNameDarkAqua] ? 1 : 0) |
        (workspace.accessibilityDisplayShouldIncreaseContrast ? 2 : 0) |
        (workspace.accessibilityDisplayShouldReduceTransparency ? 4 : 0) | (writing ? 8 : 0);
    __block uint64_t accent = 0x007aff;
    [(appearance ?: NSApp.effectiveAppearance) performAsCurrentDrawingAppearance:^{
        NSColor *color = [NSColor.controlAccentColor colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
        if (color) accent = (channel(color.redComponent) << 16) | (channel(color.greenComponent) << 8) |
                            channel(color.blueComponent);
    }];
    if (!hg_environment(handle, mode, flags, accent)) return;
    if (self.window.appearance != appearance && ![self.window.appearance.name isEqual:appearance.name])
        self.window.appearance = appearance;
    if (changed) [NSNotificationCenter.defaultCenter postNotificationName:modeKey object:self];
}
@end
