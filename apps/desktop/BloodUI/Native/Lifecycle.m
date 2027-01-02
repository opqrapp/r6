#import "SessionSheets.h"
#import "InputView.h"
#import "LocalLinks.h"
#import "ProfilerCounters.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#import <objc/runtime.h>
#ifndef R6_RELEASE
#import <notify.h>
#endif

extern void handleAttachmentEffect(HGInputView *view, HGHostEffect effect, NSString *payload);
extern void showEditorFonts(HGInputView *view, NSString *current);
extern void showSidebarMenu(HGInputView *view, NSString *payload);
extern void showCodeLanguages(HGInputView *view, NSString *payload);
extern bool dp_invitation_link(const void *url);
extern bool dp_outline_path(const uint8_t *path, size_t length);
extern void *dp_file_choice(uint64_t target);
extern bool dp_check_file_choice(const void *choice);
extern HGInputView *autosaveTarget(HGInputView *source);
extern uint64_t HGFileEditorBytes(void);
static char pollKey, queueKey, fontKey;

#ifndef R6_RELEASE
// The disposable smoke test can no longer infer login from a smaller window.
static void reportLaunchIfRequested(uint64_t handle) {
    static BOOL finished;
    if (finished) return;
    if (!NSProcessInfo.processInfo.environment[@"R6_VERIFY_STARTUP"]) { finished = YES; return; }
    NSString *state = nil;
    if (hg_query(handle, HGLoginActive) && !hg_query(handle, HGLoginWaiting)) state = @".login";
    if (hg_query(handle, HGReady) && hg_query(handle, HGDocument) && hg_query(handle, HGWritable)) state = @".document";
    if (!state) return;
    NSString *name = [NSBundle.mainBundle.bundleIdentifier stringByAppendingString:state];
    finished = notify_post(name.UTF8String) == NOTIFY_STATUS_OK;
}
#endif

@implementation HGInputView (Lifecycle)

// Dirty covers every window's documents, so read it before binding this one.
// The window then saves only its own documents under its own binding.
- (void)autosaveEdits {
    if (self.hasMarkedText || self.window.attachedSheet) return;
    uint64_t session = self.sessionHandle;
    if (!hg_query(session, HGReady) || !hg_query(session, HGDirty) || hg_query(self.handle, HGUntitledFile)) return;
    [self send:(HGEvent){.op = HGAutosave, .a = HGSaveBackground} text:nil];
}

- (void)start {
    [self connectKeys];
    [self send:(HGEvent){.op = HGStart} text:nil];
    __weak HGInputView *weak = self;
    NSTimer *timer = [NSTimer scheduledTimerWithTimeInterval:0.75 repeats:YES block:^(__unused NSTimer *t) {
        // A pending organization switch is polled in its own window. The key
        // window still saves the edits made there in the meantime.
        HGInputView *target = pollTarget(weak);
        [target poll];
        HGInputView *editing = autosaveTarget(target);
        if (editing != target) [editing autosaveEdits];
    }];
    objc_setAssociatedObject(self, &pollKey, timer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [self poll];
}

- (void)poll {
    NSPoint point = [self convertPoint:self.window.mouseLocationOutsideOfEventStream fromView:nil];
    BOOL active = NSApp.active && self.window.keyWindow && !self.window.attachedSheet;
    [self send:(HGEvent){.op = HGPoll, .a = NSScroller.preferredScrollerStyle == NSScrollerStyleLegacy,
                         .b = active, .x = point.x, .y = point.y} text:nil];
    if (!hg_query(self.handle, HGIsFileWindow)) {
        // One workspace poll covers all detached windows plus standalone files.
        HGSetProfilerEditorBytes(HGSumProfilerBytes(hg_editor_buffer_bytes(self.sessionHandle), HGFileEditorBytes()));
#ifndef R6_RELEASE
        reportLaunchIfRequested(self.handle);
#endif
        updateLoginProgress(self, YES);
        setFilesLocked(!hg_query(self.handle, HGReady));
    }
    else if (!self.hasMarkedText) {
        NSDictionary *font = [NSUserDefaults.standardUserDefaults dictionaryForKey:@"r6.editor.font"] ?: @{};
        if (![font isEqual:objc_getAssociatedObject(self, &fontKey)]) {
            NSUInteger size = [font[@"size"] isKindOfClass:NSNumber.class] ? [font[@"size"] unsignedIntegerValue] : 18;
            NSString *family = [font[@"family"] isKindOfClass:NSString.class] ? font[@"family"] : @"";
            [self send:(HGEvent){.op = HGFontSize, .a = size ?: 18} text:family];
            objc_setAssociatedObject(self, &fontKey, font, OBJC_ASSOCIATION_COPY_NONATOMIC);
        }
    }
    if (!hg_query(self.handle, HGReady)) {
        clearPreview(self);
        return;
    }
    NSArray *queue = objc_getAssociatedObject(self, &queueKey);
    objc_setAssociatedObject(self, &queueKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    for (NSURL *url in queue) [self deliverURL:url incoming:NO];
    if (autosaveTarget(self) == self) [self autosaveEdits];
    if (hg_query(self.handle, HGIsFileWindow)) self.window.documentEdited = hg_query(self.handle, HGDirty) != 0;
}

- (void)updateWindowTitleAfter:(HGAction)op {
    uint64_t handle = self.handle;
    BOOL ready = hg_query(handle, HGReady);
    uint64_t document = ready ? hg_query(handle, HGDocument) : 0;
    // The name lookup scans the catalog. Recheck the same document on rename,
    // file save, focus changes and periodic refreshes for remote changes.
    if (document && self.titledDocument == document && op != HGPoll && op != HGStart &&
        op != HGFocus && op != HGNewline && op != HGSubmit && op != HGActivateControl &&
        op != HGMouseUp && op != HGSaveFileAs) return;
    self.titledDocument = document;
    NSString *name = document ? [self textForKey:HGTextDocumentName] : nil;
    if (!ready && hg_query(handle, HGLoginActive)) name = @"로그인";
    NSString *title = HGDocumentWindowTitle(name);
    if (![self.window.title isEqualToString:title]) self.window.title = title;
}

- (BOOL)flushEdits {
    // The timer of this session must keep polling until the receipt arrives.
    if (hg_query(self.sessionHandle, HGArchivePending)) { NSBeep(); return NO; }
    if (self.hasMarkedText && ![self send:(HGEvent){.op = HGCopy} text:nil]) return NO;
    if (!hg_query(self.handle, HGDirty)) return YES;
    if (hg_query(self.handle, HGUntitledFile)) {
        [self.window makeKeyAndOrderFront:nil];
        NSAlert *confirm = [NSAlert new];
        confirm.messageText = @"새 개요 파일의 변경 사항을 저장하시겠습니까?";
        confirm.informativeText = @"저장하지 않으면 이 창의 편집 내용이 사라집니다.";
        [confirm addButtonWithTitle:@"저장…"];
        [confirm addButtonWithTitle:@"취소"];
        [confirm addButtonWithTitle:@"저장 안 함"].hasDestructiveAction = YES;
        NSModalResponse answer = [confirm runModal];
        if (answer == NSAlertThirdButtonReturn) return YES;
        if (answer != NSAlertFirstButtonReturn) return NO;
        NSSavePanel *panel = [NSSavePanel savePanel];
        panel.nameFieldStringValue = [self textForKey:HGTextDocumentName];
        panel.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"r6"]];
        if ([panel runModal] != NSModalResponseOK) return NO;
        return [self saveOutlineTo:panel.URL document:hg_query(self.handle, HGDocument)];
    }
    if ([self send:(HGEvent){.op = HGAutosave} text:nil]) return YES;
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"저장하지 못한 변경 사항이 있어 창을 닫지 않았습니다.";
    alert.informativeText = [self textForKey:HGTextMessage] ?: @"저장 상태를 확인하세요.";
    [alert addButtonWithTitle:@"계속 편집"];
    uint64_t pending = hg_query(self.handle, HGPendingDocument);
    if (pending && pending == hg_query(self.handle, HGDocument)) {
        [alert addButtonWithTitle:hg_query(self.handle, HGIsFileWindow) ? @"다른 이름으로 저장…" : @"사본 저장…"];
        [alert addButtonWithTitle:@"저장된 버전 다시 읽기…"];
    }
    NSModalResponse answer = [alert runModal];
    if (answer == NSAlertSecondButtonReturn || answer == NSAlertThirdButtonReturn) {
        [self.window makeKeyAndOrderFront:nil];
        [self send:(HGEvent){.op = answer == NSAlertSecondButtonReturn ? HGSaveAs : HGReloadFile, .a = pending} text:nil];
    }
    return NO;
}

- (void)stop {
    [self cancelInspection];
    updateLoginProgress(self, NO);
    clearPreview(self);
    [self disconnectKeys];
    [objc_getAssociatedObject(self, &pollKey) invalidate];
    uint64_t front = 0;
    for (NSWindow *window in NSApp.orderedWindows) {
        if (![window.initialFirstResponder isKindOfClass:HGInputView.class]) continue;
        HGInputView *candidate = (HGInputView *)window.initialFirstResponder;
        if (candidate.sessionHandle != self.sessionHandle) continue;
        front = candidate.workspaceID;
        break;
    }
    [self send:(HGEvent){.op = HGStop, .a = front} text:nil];
}

- (BOOL)validOutlineURL:(NSURL *)url {
    NSData *path = [url.path dataUsingEncoding:NSUTF8StringEncoding];
    if (path.length && dp_outline_path(path.bytes, path.length)) return YES;
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"독립된 .r6 파일을 선택하세요.";
    alert.informativeText = @"다른 버전의 전용 폴더와 파일 링크는 사용할 수 없습니다.";
    [alert runModal];
    return NO;
}

- (void)openWhenReady:(NSURL *)url {
    [self deliverURL:url incoming:YES];
}

- (void)deliverURL:(NSURL *)url incoming:(BOOL)incoming {
    BOOL invitation = !url.isFileURL && dp_invitation_link((__bridge const void *)url);
    if (incoming && invitation && self.window) {
        if (self.window.miniaturized) [self.window deminiaturize:nil];
        [self.window makeKeyAndOrderFront:nil];
        [NSApp activate];
    }
    if (!hg_query(self.handle, HGReady) ||
        (invitation && (self.inspecting || self.window.attachedSheet || !hg_query(self.handle, HGInvitationReady)))) {
        NSArray *urls = objc_getAssociatedObject(self, &queueKey) ?: @[];
        if (urls.count < 32) objc_setAssociatedObject(self, &queueKey, [urls arrayByAddingObject:url],
                                                       OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    if (!url.isFileURL) {
        if (invitation)
            [self send:(HGEvent){.op = HGSidebar, .a = HGToolOrganization, .b = HGPanelShowInvitations} text:nil];
        else [self send:(HGEvent){.op = HGOpenLink} text:url.absoluteString];
        return;
    }
    if ([url.pathExtension.lowercaseString isEqualToString:@"r6workspace"])
        [self send:(HGEvent){.op = HGFollowLink} text:url.path];
    else openOutlineFile(url);
}

- (BOOL)saveOutlineTo:(NSURL *)url document:(uint64_t)document {
    if (![self validOutlineURL:url]) return NO;
    if ([self send:(HGEvent){.op = HGSaveFileAs, .a = document} text:url.path]) {
        [NSDocumentController.sharedDocumentController noteNewRecentDocumentURL:url];
        [self poll];
        return YES;
    }
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"다른 이름으로 저장할 수 없습니다.";
    alert.informativeText = [self textForKey:HGTextMessage] ?: @"다른 이름이나 위치를 선택하세요.";
    [alert runModal];
    return NO;
}

- (void)chooseFiles:(HGAction)action target:(uint64_t)target {
    id choice = (__bridge_transfer id)dp_file_choice(target);
    if (!choice) { NSBeep(); return; }
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = NO;
    panel.allowsMultipleSelection = action == HGImportOutline;
    if (action == HGImportOutline) panel.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"r6"]];
    if (action == HGReplaceFile) {
        panel.prompt = @"교체";
        panel.message = @"이 파일을 참조하는 링크에도 교체한 내용이 표시됩니다. 본문에 직접 첨부한 사본은 유지됩니다.";
    }
    HGPresentSessionSheet(self, panel, ^(NSModalResponse response) {
        if (response != NSModalResponseOK) return;
        for (NSURL *url in panel.URLs) {
            BOOL valid = dp_check_file_choice((__bridge const void *)choice);
            if (valid && url.isFileURL && url.path.length &&
                [self send:(HGEvent){.op = action, .a = target} text:url.path]) continue;
            NSAlert *alert = [NSAlert new];
            alert.messageText = [@"파일을 처리하지 못했습니다. " stringByAppendingString:url.lastPathComponent];
            alert.informativeText = valid ? ([self textForKey:HGTextMessage] ?: @"파일 형식과 접근 권한을 확인하세요.")
                                          : @"대상이 변경되었습니다. 다시 선택하세요.";
            [alert runModal];
            break;
        }
    });
}

- (void)chooseRecoveryDestination:(NSString *)folder {
    id choice = (__bridge_transfer id)dp_file_choice(0);
    if (!choice || !self.window) return;
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.title = @"서버판 따로 가져오기";
    panel.message = @"현재 작업 공간을 유지하고 새 위치에 서버 사본을 저장합니다.";
    panel.nameFieldStringValue = @"서버 사본.r6workspace";
    panel.canCreateDirectories = YES;
    if (folder.isAbsolutePath) panel.directoryURL = [NSURL fileURLWithPath:folder isDirectory:YES];
    UTType *workspace = [UTType typeWithFilenameExtension:@"r6workspace"];
    if (workspace) panel.allowedContentTypes = @[workspace];
    HGPresentSessionSheet(self, panel, ^(NSModalResponse response) {
        if (response != NSModalResponseOK || !self.window || !panel.URL.isFileURL || !panel.URL.path.length) return;
        BOOL valid = hg_query(self.handle, HGReady) && dp_check_file_choice((__bridge const void *)choice);
        if (valid && [self send:(HGEvent){.op = HGSync, .a = HGSyncRecover} text:panel.URL.path]) return;
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"서버 사본을 가져올 수 없습니다.";
        alert.informativeText = valid ? [self textForKey:HGTextMessage] : @"작업 공간이 변경되었습니다. 다시 선택하세요.";
        HGPresentSessionSheet(self, alert, nil);
    });
}

- (void)runEffect {
    HGHostEffect effect = hg_query(self.handle, HGEffect);
    NSString *payload = [self textForKey:HGTextEffectPayload];
    // An AppKit panel may start a nested event loop. Consume the request first.
    if (!hg_action(self.handle, HGClearEffect, 0, 0, 0, 0, 0, 0, (const uint8_t *)"", 0)) return;
    if (effect == HGEffectLogs) { showLogs(payload.length ? strtoull(payload.UTF8String, NULL, 10) : 0); return; }
    if (effect == HGEffectCloseWindow) { [self.window performClose:nil]; return; }
#ifndef R6_RELEASE
    if (dp_find_example_active() && effect != HGEffectProfiler && effect != HGEffectInspectUI && effect != HGEffectInspectPoint &&
        effect != HGEffectSidebarMenu && effect != HGEffectPreview && effect != HGEffectOpenToken && effect != HGEffectLanguages && effect != HGEffectFonts) {
        NSBeep();
        return;
    }
#endif
#ifdef R6_RELEASE
    if (effect == HGEffectRestartServer) {
        extern void requestServerRestart(uint64_t selection);
        requestServerRestart(payload.longLongValue);
        return;
    }
#endif
    if (hg_query(self.sessionHandle, HGReady) != 1) {
        if ((effect == HGEffectPreview || effect == HGEffectSaveAttachment || effect == HGEffectCopyImage) &&
            payload.isAbsolutePath) finishAttachment([NSURL fileURLWithPath:payload], nil);
        return;
    }
    if (effect == HGEffectSidebarMenu) { showSidebarMenu(self, payload); return; }
    if (effect == HGEffectCutFiles || effect == HGEffectCopyFiles || effect == HGEffectPasteFiles) {
        HGAction action = effect == HGEffectCutFiles ? HGCut : effect == HGEffectCopyFiles ? HGCopy : HGPaste;
        if (![self performExplorerEdit:action]) NSBeep();
        return;
    }
    if (effect == HGEffectProfiler) { showProfiler(self); return; }
    if (effect == HGEffectGallery) { showComponentGallery(); return; }
    if (effect == HGEffectInspectUI || effect == HGEffectInspectPoint) {
        [self beginInspection:effect == HGEffectInspectPoint];
        return;
    }
    if (effect == HGEffectPasteImage) { [self beginPicture]; return; }
    if (effect == HGEffectRecovery) { [self chooseRecoveryDestination:payload]; return; }
    if (effect == HGEffectChooseFile) { [NSApp sendAction:@selector(chooseOutline:) to:nil from:nil]; return; }
    if (effect == HGEffectNewFile) { openOutlineFile(nil); return; }
    if (effect == HGEffectImport || effect == HGEffectAttach || effect == HGEffectReplaceFile) {
        [self chooseFiles:(HGAction)effect target:payload.longLongValue];
    } else if ((effect == HGEffectExport && payload.length) || effect == HGEffectSaveAs) {
        NSSavePanel *panel = [NSSavePanel savePanel];
        uint64_t document = hg_query(self.handle, HGDocument);
        NSString *name = [self textForKey:HGTextDocumentName];
        if (hg_query(self.handle, HGIsFileWindow)) {
            name = name.stringByDeletingPathExtension;
            if (!hg_query(self.handle, HGUntitledFile)) name = [name stringByAppendingString:@" 사본"];
        }
        panel.nameFieldStringValue = [name stringByAppendingPathExtension:@"r6"];
        panel.allowedContentTypes = @[[UTType typeWithFilenameExtension:@"r6"]];
        HGPresentSessionSheet(self, panel, ^(NSModalResponse response) {
            if (response != NSModalResponseOK) return;
            if (effect == HGEffectSaveAs) { [self saveOutlineTo:panel.URL document:document]; return; }
            if (![self validOutlineURL:panel.URL]) return;
            NSError *error;
            NSData *data = [payload dataUsingEncoding:NSUTF8StringEncoding];
            if (![data writeToURL:panel.URL options:NSDataWritingWithoutOverwriting error:&error])
                [NSApp presentError:error];
        });
    } else if (effect == HGEffectPreview && payload.isAbsolutePath) {
        NSURL *url = [NSURL fileURLWithPath:payload];
        previewAttachment(self, url);
    } else if (effect == HGEffectAttachmentMenu || effect == HGEffectCopyImage || effect == HGEffectSaveAttachment) {
        handleAttachmentEffect(self, effect, payload);
    } else if (effect == HGEffectFonts) {
        showEditorFonts(self, payload);
    } else if (effect == HGEffectLanguages) {
        showCodeLanguages(self, payload);
    } else if (effect == HGEffectCopyCode || effect == HGEffectCopyLink || effect == HGEffectCopyDirectoryEmail) {
        NSPasteboard *board = NSPasteboard.generalPasteboard;
        [board clearContents];
        if (![board setString:payload forType:NSPasteboardTypeString]) NSBeep();
        else if (effect == HGEffectCopyDirectoryEmail) [self send:(HGEvent){.op = HGDirectoryEmailCopied} text:nil];
    } else if (effect == HGEffectAgentToken || effect == HGEffectPublicationPassword) {
        uint64_t target = payload.longLongValue;
        NSSecureTextField *token = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 300, 26)];
        NSAlert *prompt = [NSAlert new];
        prompt.messageText = effect == HGEffectAgentToken ? @"에이전트 API 키" : @"게시 암호";
        prompt.informativeText = effect == HGEffectAgentToken ? @"확인하면 선택한 조직의 에이전트에 키를 저장합니다."
                                              : @"확인하면 게시 또는 설정 변경이 완료됩니다.";
        prompt.accessoryView = token;
        [prompt addButtonWithTitle:@"확인"];
        [prompt addButtonWithTitle:@"취소"];
        prompt.window.initialFirstResponder = token;
        HGPresentSessionSheet(self, prompt, ^(NSModalResponse response) {
            if (response == NSAlertFirstButtonReturn && token.stringValue.length)
                [self send:(HGEvent){.op = (HGAction)effect, .a = target} text:token.stringValue];
            token.stringValue = @"";
        });
    } else if (effect == HGEffectOpenToken) {
        [self send:(HGEvent){.op = HGOpenToken, .a = payload.longLongValue} text:nil];
    } else if (effect == HGEffectOpenURL) {
        if ([payload hasPrefix:@"dotbeam-local:"]) {
            HGOpenLocalLink(self, payload);
            return;
        }
        NSURL *url = [NSURL URLWithString:payload];
        if (url.host.length && [@[@"https", @"http"] containsObject:url.scheme.lowercaseString])
            [NSWorkspace.sharedWorkspace openURL:url];
    }
}
@end
