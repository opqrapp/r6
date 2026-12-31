#import "InputView.h"

// Workspace data stays in the service. Only its opaque ticket crosses processes.
static NSPasteboardType const explorerType = @"com.opqrapp.pado.explorer";

@implementation HGInputView (ExplorerClipboard)

- (BOOL)canEditExplorer:(HGAction)action {
    uint64_t focus = hg_query(self.handle, HGExplorerScope);
    if (!focus) return NO;
    if (focus >= 4) return focus == 4 && action == HGSelectAll;
    if (action == HGCopy || action == HGCut) return focus >= 2;
    if (action == HGPaste) {
        return focus <= 2 && [NSPasteboard.generalPasteboard availableTypeFromArray:@[explorerType]] != nil;
    }
    return action == HGSelectAll;
}

- (BOOL)performExplorerEdit:(HGAction)action {
    if (action != HGCopy && action != HGCut && action != HGPaste && action != HGSelectAll) return NO;
    if (!hg_query(self.handle, HGExplorerScope)) return NO;
    if (![self canEditExplorer:action]) { NSBeep(); return YES; }
    if (action == HGSelectAll) {
        [self send:(HGEvent){.op = HGSelectAllFiles} text:nil];
        return YES;
    }
    NSPasteboard *board = NSPasteboard.generalPasteboard;
    if (action == HGPaste) {
        NSString *marker = [board stringForType:explorerType];
        if (!marker.length || ![self send:(HGEvent){.op = HGPasteFiles} text:marker]) NSBeep();
        return YES;
    }
    NSString *marker = NSUUID.UUID.UUIDString;
    if (![self send:(HGEvent){.op = action == HGCopy ? HGCopyFiles : HGCutFiles} text:marker]) {
        NSBeep();
        return YES;
    }
    NSPasteboardItem *item = [NSPasteboardItem new];
    if ([item setString:marker forType:explorerType]) {
        [board clearContents];
        if ([board writeObjects:@[item]]) return YES;
    }
    [self send:(HGEvent){.op = HGCancelFiles} text:nil];
    NSBeep();
    return YES;
}
@end
