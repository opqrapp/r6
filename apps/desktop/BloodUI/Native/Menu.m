#import "InputView.h"

extern NSFont *HGCaptionFont(double size, uint64_t face);

static NSMenu *submenu(NSMenu *menu, NSString *name) {
    NSMenuItem *item = [menu addItemWithTitle:name action:nil keyEquivalent:@""];
    item.submenu = [[NSMenu alloc] initWithTitle:name];
    item.submenu.font = HGCaptionFont(NSFont.systemFontSize, 0);
    return item.submenu;
}

static void modified(NSMenu *menu, NSString *title, NSString *key, HGAction op, uint64_t a,
                     NSEventModifierFlags modifiers) {
    SEL action;
    switch (op) {
        case HGUndo: case HGRedo: case HGCut: case HGCopy: case HGPaste: case HGSelectAll:
            action = @selector(performEdit:);
            break;
        default:
            action = @selector(performCommand:);
            break;
    }
    NSMenuItem *item = [menu addItemWithTitle:title action:action keyEquivalent:key];
    item.keyEquivalentModifierMask = modifiers;
    item.tag = op;
    item.representedObject = @(a);
}

static void command(NSMenu *menu, NSString *title, NSString *key, HGAction op, uint64_t a) {
    NSEventModifierFlags flags = NSEventModifierFlagCommand;
    if (![key isEqual:key.lowercaseString]) flags |= NSEventModifierFlagShift;
    modified(menu, title, key.lowercaseString, op, a, flags);
}

static void applicationMenu(NSMenu *app) {
    [app addItemWithTitle:@"닷빔에 관하여" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    command(app, @"설정…", @",", HGSidebar, HGToolSettings);
    command(app, @"키보드 단축키 보기…", @"/", HGShortcuts, HGNoArgument);
    command(app, @"로그아웃…", @"", HGLogout, HGNoArgument);
#ifdef R6_RELEASE
    command(app, @"업데이트 및 서버…", @"", HGUpdates, HGNoArgument);
#endif
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"닷빔 가리기" action:@selector(hide:) keyEquivalent:@"h"];
    NSMenuItem *others = [app addItemWithTitle:@"다른 항목 가리기" action:@selector(hideOtherApplications:) keyEquivalent:@"h"];
    others.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    [app addItemWithTitle:@"모두 보기" action:@selector(unhideAllApplications:) keyEquivalent:@""];
    [app addItem:NSMenuItem.separatorItem];
    [app addItemWithTitle:@"닷빔 종료" action:@selector(terminate:) keyEquivalent:@"q"];
}

static void fileMenu(NSMenu *file, BOOL sync) {
    [file addItemWithTitle:@"열기…" action:@selector(chooseOutline:) keyEquivalent:@"o"].tag = HGChooseFile;
    [file addItem:NSMenuItem.separatorItem];
    if (sync) {
        command(file, @"문서 링크 열기…", @"O", HGOpenLink, HGNoArgument);
        command(file, @"공유하기…", @"", HGSidebar, HGToolSharing);
        command(file, @"동기화 설정…", @"", HGSync, HGSyncSettings);
        command(file, @"지금 동기화", @"", HGSync, HGSyncNow);
        command(file, @"동기화 일시 정지", @"", HGSync, HGSyncPause);
        [file addItem:NSMenuItem.separatorItem];
    }
    command(file, @"새 문서", @"n", HGNewDocument, HGNoArgument);
    modified(file, @"새 폴더…", @"n", HGNewCollection, HGNoArgument, NSEventModifierFlagOption | NSEventModifierFlagCommand);
    command(file, @"문서 가져오기…", @"", HGImportOutline, HGNoArgument);
    command(file, @"파일 첨부…", @"", HGAttachFile, HGNoArgument);
    [file addItem:NSMenuItem.separatorItem];
    command(file, @"새 개요 파일", @"", HGNewFile, HGNoArgument);
    [file addItem:NSMenuItem.separatorItem];
    // The fixed responder-chain close key is distinct from the user's tab action.
    [file addItemWithTitle:@"닫기" action:@selector(performCommand:) keyEquivalent:@"w"].tag = HGCloseTab;
    NSMenuItem *close = [file addItemWithTitle:@"윈도우 닫기" action:@selector(performClose:) keyEquivalent:@"w"];
    close.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    command(file, @"저장…", @"s", HGSave, HGNoArgument);
    command(file, @"다른 이름으로 저장…", @"S", HGSaveAs, HGNoArgument);
}

static void editMenu(NSMenu *edit) {
    command(edit, @"실행 취소", @"z", HGUndo, HGNoArgument);
    command(edit, @"실행 복귀", @"Z", HGRedo, HGNoArgument);
    [edit addItem:NSMenuItem.separatorItem];
    command(edit, @"오려두기", @"x", HGCut, HGNoArgument);
    command(edit, @"복사하기", @"c", HGCopy, HGNoArgument);
    command(edit, @"붙여넣기", @"v", HGPaste, HGNoArgument);
    command(edit, @"이미지로 붙여넣기", @"", HGPasteImage, HGNoArgument);
    command(edit, @"이미지 표시 설정…", @"", HGImageSettings, HGNoArgument);
    command(edit, @"모두 선택", @"a", HGSelectAll, HGNoArgument);
    [edit addItem:NSMenuItem.separatorItem];
    command(edit, @"링크 주소 편집…", @"l", HGEditLink, HGNoArgument);
    command(edit, @"댓글 추가", @"M", HGAddComment, HGNoArgument);
}

static void selectionMenu(NSMenu *selection) {
    modified(selection, @"단어 선택", @"w", HGSelectText, HGSelectionWord, NSEventModifierFlagControl);
    modified(selection, @"문장 선택", @"s", HGSelectText, HGSelectionSentence, NSEventModifierFlagControl);
    command(selection, @"문단 선택", @"L", HGSelectText, HGSelectionParagraph);
    command(selection, @"가지 선택", @"B", HGSelectRelative, HGSelectBranch);
    [selection addItem:NSMenuItem.separatorItem];
    NSEventModifierFlags option = NSEventModifierFlagOption | NSEventModifierFlagCommand;
    modified(selection, @"선택 확장", @"\uf700", HGSelectText, HGSelectionExpand, option);
    modified(selection, @"선택 축소", @"\uf701", HGSelectText, HGSelectionShrink, option);
}

static void outlineMenu(NSMenu *outline) {
    NSEventModifierFlags option = NSEventModifierFlagOption | NSEventModifierFlagCommand;
    NSEventModifierFlags control = NSEventModifierFlagControl | NSEventModifierFlagCommand;
    command(outline, @"텍스트 · 개요 모드 전환", @"", HGOutlineMode, HGNoArgument);
    [outline addItem:NSMenuItem.separatorItem];
    command(outline, @"새 행", @"\r", HGNewRow, HGNoArgument);
    modified(outline, @"새 자식 행", @"\r", HGEditRow, HGRowNewChild, NSEventModifierFlagShift | NSEventModifierFlagCommand);
    modified(outline, @"행 묶기", @"g", HGEditRow, HGRowGroup, option);
    command(outline, @"행 복제", @"D", HGEditRow, HGRowDuplicate);
    command(outline, @"행 삭제", @"K", HGEditRow, HGRowDelete);
    [outline addItem:NSMenuItem.separatorItem];
    modified(outline, @"들여쓰기", @"\uf703", HGEditRow, HGRowIndent, control);
    modified(outline, @"내어쓰기", @"\uf702", HGEditRow, HGRowOutdent, control);
    [outline addItem:NSMenuItem.separatorItem];
    modified(outline, @"위로 이동", @"\uf700", HGEditRow, HGRowMoveUp, control);
    modified(outline, @"아래로 이동", @"\uf701", HGEditRow, HGRowMoveDown, control);
    [outline addItem:NSMenuItem.separatorItem];
    command(outline, @"접기", @"9", HGFold, HGFoldCurrent);
    command(outline, @"펼치기", @"", HGFold, HGUnfoldCurrent);
    modified(outline, @"하위 행까지 접기", @"9", HGFold, HGFoldDescendants, option);
    modified(outline, @"하위 행까지 펼치기", @"0", HGFold, HGUnfoldDescendants, option);
    [outline addItem:NSMenuItem.separatorItem];
    modified(outline, @"이 가지에 집중", @"\uf703", HGFocusBranch, HGZoomBranch, option);
    modified(outline, @"줌아웃", @"\uf702", HGFocusOut, HGNoArgument, option);
    command(outline, @"한 단계 위로", @"", HGFocusBranch, HGZoomParent);
    command(outline, @"전체 개요 보기", @"", HGFocusBranch, HGZoomRoot);
    [outline addItem:NSMenuItem.separatorItem];
    command(outline, @"이 가지를 즐겨찾기에 추가", @"", HGToggleBranchPin, HGNoArgument);
    command(outline, @"다른 문서로 가지 이동…", @"", HGMoveBranch, HGNoArgument);
    command(outline, @"다른 문서로 가지 복사…", @"", HGCopyBranch, HGNoArgument);
}

static NSString *inspectionTitle(HGAction op) {
    uint8_t bytes[256];
    uint64_t length = hg_inspection_title(op, bytes, sizeof(bytes));
    if (!length || length > sizeof(bytes)) return @"";
    return [[NSString alloc] initWithBytes:bytes length:length encoding:NSUTF8StringEncoding];
}

static void viewMenu(NSMenu *view) {
    command(view, @"명령 팔레트…", @"P", HGPalette, HGNoArgument);
    command(view, inspectionTitle(HGInspectUI), @"I", HGInspectUI, HGNoArgument);
    modified(view, inspectionTitle(HGInspectPoint), @"i", HGInspectPoint, HGNoArgument,
             NSEventModifierFlagCommand | NSEventModifierFlagShift | NSEventModifierFlagOption);
    command(view, @"로그", @"", HGLogs, HGNoArgument);
    command(view, @"성능 프로파일러", @"", HGProfiler, HGNoArgument);
    command(view, @"뒤로 가기", @"", HGNavigateBack, HGNoArgument);
    command(view, @"앞으로 가기", @"", HGNavigateForward, HGNoArgument);
    [view addItem:NSMenuItem.separatorItem];
    command(view, @"모든 공간 검색…", @"k", HGSearch, HGNoArgument);
    command(view, @"현재 문서에서 찾기…", @"f", HGFind, HGNoArgument);
    modified(view, @"현재 문서에서 바꾸기…", @"f", HGReplaceInDocument, HGNoArgument,
             NSEventModifierFlagOption | NSEventModifierFlagCommand);
    command(view, @"완료된 항목 숨기기", @"", HGToggleCompleted, HGNoArgument);
#ifndef R6_RELEASE
    if (dp_find_example_available() || dp_find_example_active())
        [view addItemWithTitle:@"검색 예시 열기" action:@selector(openFindExample:) keyEquivalent:@""];
#endif
    modified(view, @"사이드바 가리기", @"s", HGToggleNavigation, HGNoArgument, NSEventModifierFlagControl | NSEventModifierFlagCommand);
    command(view, @"공간에서 보기", @"", HGRevealDocument, HGNoArgument);
    command(view, @"문서 토의 보기", @"", HGSidebar, HGToolDiscussion);
    command(view, @"인박스 보기", @"", HGSidebar, HGToolInbox);
}

static void paneMenu(NSMenu *tabs) {
    command(tabs, @"새 탭…", @"t", HGNewTab, HGNoArgument);
    command(tabs, @"탭을 새 창으로 이동", @"", HGDetachTab, HGNoArgument);
    command(tabs, @"닫은 탭 다시 열기", @"T", HGReopenTab, HGNoArgument);
    command(tabs, @"탭 닫기", @"", HGCloseTab, HGNoArgument);
    modified(tabs, @"이전 탭", @"\t", HGPreviousTab, HGTabPosition, NSEventModifierFlagControl | NSEventModifierFlagShift);
    modified(tabs, @"다음 탭", @"\t", HGNextTab, HGTabPosition, NSEventModifierFlagControl);
    command(tabs, @"탭 및 패널 목록…", @"", HGTabList, HGNoArgument);
    command(tabs, @"탭을 왼쪽으로 이동", @"", HGReorderTab, HGTabLeft);
    command(tabs, @"탭을 오른쪽으로 이동", @"", HGReorderTab, HGTabRight);
    [tabs addItem:NSMenuItem.separatorItem];
    command(tabs, @"오른쪽으로 분할", @"d", HGSplitPane, HGPaneRight);
    command(tabs, @"아래로 분할", @"", HGSplitPane, HGPaneDown);
    command(tabs, @"왼쪽으로 분할", @"", HGSplitPane, HGPaneLeft);
    command(tabs, @"위로 분할", @"", HGSplitPane, HGPaneUp);
    command(tabs, @"패널 확대 또는 복귀", @"", HGZoomPane, HGNoArgument);
    command(tabs, @"균등 배치", @"", HGBalancePanes, HGNoArgument);
    command(tabs, @"패널 이동 및 교환…", @"", HGPaneChoices, HGNoArgument);
    [tabs addItem:NSMenuItem.separatorItem];
    command(tabs, @"방문한 탭 뒤로", @"", HGPreviousTab, HGTabHistory);
    command(tabs, @"방문한 탭 앞으로", @"", HGNextTab, HGTabHistory);
    // The presentation order differs from Blood's right/down/left/up codes.
    command(tabs, @"왼쪽 패널에 초점", @"", HGFocusDirection, HGPaneLeft);
    command(tabs, @"오른쪽 패널에 초점", @"", HGFocusDirection, HGPaneRight);
    command(tabs, @"위 패널에 초점", @"", HGFocusDirection, HGPaneUp);
    command(tabs, @"아래 패널에 초점", @"", HGFocusDirection, HGPaneDown);
    NSMenu *move = submenu(tabs, @"패널 위치 및 크기");
    command(move, @"왼쪽로 패널 이동", @"", HGMoveDirection, HGPaneLeft);
    command(move, @"오른쪽로 패널 이동", @"", HGMoveDirection, HGPaneRight);
    command(move, @"위로 패널 이동", @"", HGMoveDirection, HGPaneUp);
    command(move, @"아래로 패널 이동", @"", HGMoveDirection, HGPaneDown);
    [move addItem:NSMenuItem.separatorItem];
    command(move, @"왼쪽로 크기 조절", @"", HGResizeDirection, HGPaneLeft);
    command(move, @"오른쪽로 크기 조절", @"", HGResizeDirection, HGPaneRight);
    command(move, @"위로 크기 조절", @"", HGResizeDirection, HGPaneUp);
    command(move, @"아래로 크기 조절", @"", HGResizeDirection, HGPaneDown);
}

static void extraMenu(NSMenu *extra, BOOL sync) {
    command(extra, @"UI 컴포넌트 둘러보기", @"", HGGallery, HGNoArgument);
    NSMenu *appearance = submenu(extra, @"화면 모드");
    command(appearance, @"시스템 설정 따르기", @"", HGSetting, HGSettingSystem);
    command(appearance, @"라이트", @"", HGSetting, HGSettingLight);
    command(appearance, @"다크", @"", HGSetting, HGSettingDark);
    [appearance addItem:NSMenuItem.separatorItem];
    command(appearance, @"야간 집필", @"", HGSetting, HGSettingNightWriting);
    command(extra, @"글자 크게", @"=", HGSetting, HGSettingLarger);
    command(extra, @"글자 작게", @"-", HGSetting, HGSettingSmaller);
    command(extra, @"본문 크기 100%", @"0", HGSetting, HGSettingResetSize);
    [extra addItem:NSMenuItem.separatorItem];
    NSMenu *style = submenu(extra, @"서식");
    command(style, @"굵게", @"b", HGInlineStyle, HGStyleBold);
    command(style, @"기울임", @"i", HGInlineStyle, HGStyleItalic);
    command(style, @"취소선", @"X", HGInlineStyle, HGStyleStrikethrough);
    command(style, @"인라인 코드", @"e", HGInlineStyle, HGStyleInlineCode);
    [style addItem:NSMenuItem.separatorItem];
    modified(style, @"본문", @"0", HGSetStyle, HGStyleBody, NSEventModifierFlagCommand | NSEventModifierFlagShift);
    command(style, @"제목 1", @"1", HGSetStyle, HGStyleHeading1);
    command(style, @"제목 2", @"2", HGSetStyle, HGStyleHeading2);
    command(style, @"제목 3", @"3", HGSetStyle, HGStyleHeading3);
    command(style, @"제목 4", @"4", HGSetStyle, HGStyleHeading4);
    command(style, @"제목 5", @"5", HGSetStyle, HGStyleHeading5);
    command(style, @"제목 6", @"6", HGSetStyle, HGStyleHeading6);
    command(style, @"인용", @"", HGSetStyle, HGStyleQuote);
    command(style, @"번호 목록", @"", HGSetStyle, HGStyleNumbered);
    command(style, @"할 일", @"", HGSetStyle, HGStyleTodo);
    command(style, @"완료", @"", HGSetStyle, HGStyleCompleted);
    command(style, @"코드 블록", @"", HGSetStyle, HGStyleCodeBlock);
    command(style, @"코드 언어…", @"", HGLanguages, HGNoArgument);
    command(style, @"코드 블록을 여러 행으로 분리", @"", HGSplitCode, HGNoArgument);
    command(style, @"서식 지우기", @"", HGClearStyle, HGNoArgument);

    NSMenu *outline = submenu(extra, @"행 및 가지");
    for (NSArray *value in @[@[@"행 복사", @(HGTextRichRows)], @[@"행 오려두기", @(HGDeleteRows)], @[@"문단 서식 유지 붙여넣기", @(HGPasteRows)]]) {
        NSMenuItem *item = [outline addItemWithTitle:value[0] action:@selector(rowClipboard:) keyEquivalent:@""];
        item.tag = [value[1] integerValue];
    }
    [outline addItem:NSMenuItem.separatorItem];
    command(outline, @"완료 전환", @"", HGToggleTask, HGNoArgument);
    command(outline, @"접기 전환", @"", HGToggleFold, HGNoArgument);
    command(outline, @"전체 접기", @"", HGFold, HGFoldAll);
    command(outline, @"전체 펼치기", @"", HGFold, HGUnfoldAll);
    [outline addItem:NSMenuItem.separatorItem];
    command(outline, @"전체 문서로 전환", @"", HGWholeDocument, HGNoArgument);

    NSMenu *file = submenu(extra, @"문서 및 파일");
    command(file, @"문서 링크 복사", @"", HGCopyDocumentLink, HGNoArgument);
    command(file, @"현재 행 링크 복사", @"", HGCopyRowLink, HGNoArgument);
    command(file, @"저장된 버전 다시 읽기…", @"", HGReloadFile, HGNoArgument);
    command(file, @"내보내기…", @"", HGExportOutline, HGNoArgument);
    command(file, @"이름 변경", @"", HGRename, HGNoArgument);
    command(file, @"문서 이동", @"", HGMoveDocument, HGNoArgument);
    command(file, @"즐겨찾기 전환", @"", HGToggleFavorite, HGNoArgument);
    if (sync) command(file, @"서버판 따로 가져오기…", @"", HGSync, HGSyncRecover);

    NSMenu *tools = submenu(extra, @"작업 공간");
    command(tools, @"공간", @"E", HGSidebar, HGToolSpaces);
    command(tools, @"즐겨찾기", @"", HGSidebar, HGToolFavorites);
    command(tools, @"열람 및 접속자", @"", HGSidebar, HGToolReaders);
    command(tools, @"조직", @"", HGSidebar, HGToolOrganization);
    if (!sync) command(tools, @"공유", @"", HGSidebar, HGToolSharing);
    command(tools, @"웹 게시", @"", HGSidebar, HGToolPublication);
    command(tools, @"워크스페이스", @"", HGSidebar, HGToolWorkspace);
    command(tools, @"새로 고침", @"r", HGRefresh, HGNoArgument);

    NSMenu *panes = submenu(extra, @"창과 패널");
    command(panes, @"새 창에서 함께 편집", @"", HGDuplicateWindow, HGNoArgument);
    command(panes, @"이전 패널", @"", HGCyclePane, HGPanePrevious);
    command(panes, @"다음 패널", @"", HGCyclePane, HGPaneNext);
    command(panes, @"탭을 다음 패널로 이동", @"", HGMoveToPane, HGPaneNext);
    command(panes, @"다음 패널과 교환", @"", HGSwapPane, HGPaneNext);
    command(panes, @"패널 닫기", @"", HGClosePane, HGNoArgument);
    [extra addItem:NSMenuItem.separatorItem];
    command(extra, @"다음 찾기", @"g", HGFindNext, HGFindForward);
    command(extra, @"이전 찾기", @"G", HGFindNext, HGFindBackward);
}

NSMenu *desktopMenu(void) {
    NSString *identifier = NSBundle.mainBundle.bundleIdentifier;
    BOOL sync = ![identifier hasPrefix:@"com.opqrapp.r6.dev."] || [identifier hasSuffix:@".sync"];
    NSMenu *menu = [NSMenu new];
    applicationMenu(submenu(menu, @"닷빔"));
    fileMenu(submenu(menu, @"파일"), sync);
    editMenu(submenu(menu, @"편집"));
    selectionMenu(submenu(menu, @"선택"));
    outlineMenu(submenu(menu, @"개요"));
    viewMenu(submenu(menu, @"보기"));
    paneMenu(submenu(menu, @"탭과 패널"));
    NSMenu *window = submenu(menu, @"윈도우");
    [window addItemWithTitle:@"최소화" action:@selector(performMiniaturize:) keyEquivalent:@"m"];
    [window addItemWithTitle:@"확대/축소" action:@selector(performZoom:) keyEquivalent:@""];
    [window addItem:NSMenuItem.separatorItem];
    [window addItemWithTitle:@"모두 앞으로 가져오기" action:@selector(arrangeInFront:) keyEquivalent:@""];
    NSApp.windowsMenu = window;
    extraMenu(submenu(menu, @"추가"), sync);
    return menu;
}
