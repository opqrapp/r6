#import "InputView.h"

extern NSFont *HGCaptionFont(double size, uint64_t face);

static NSMenu *submenu(NSMenu *menu, NSString *name) {
    NSMenuItem *item = [menu addItemWithTitle:name action:nil keyEquivalent:@""];
    item.submenu = [[NSMenu alloc] initWithTitle:name];
    item.submenu.font = HGCaptionFont(NSFont.systemFontSize, 0);
    return item.submenu;
}

static void modified(NSMenu *menu, NSString *title, NSString *key, NSInteger op, NSInteger a,
                     NSEventModifierFlags modifiers) {
    SEL action = op < 30 ? @selector(performEdit:) : @selector(performCommand:);
    NSMenuItem *item = [menu addItemWithTitle:title action:action keyEquivalent:key];
    item.keyEquivalentModifierMask = modifiers;
    item.tag = op;
    item.representedObject = @(a);
}

static void command(NSMenu *menu, NSString *title, NSString *key, NSInteger op, NSInteger a) {
    NSEventModifierFlags flags = NSEventModifierFlagCommand;
    if (![key isEqual:key.lowercaseString]) flags |= NSEventModifierFlagShift;
    modified(menu, title, key.lowercaseString, op, a, flags);
}

static void applicationMenu(NSMenu *app) {
    [app addItemWithTitle:@"닷빔에 관하여" action:@selector(orderFrontStandardAboutPanel:) keyEquivalent:@""];
    command(app, @"설정…", @",", 109, 6);
    command(app, @"키보드 단축키 보기…", @"/", 130, 0);
    command(app, @"로그아웃…", @"", 250, 0);
#ifdef R6_RELEASE
    command(app, @"업데이트 및 서버…", @"", 192, 0);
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
    [file addItemWithTitle:@"열기…" action:@selector(chooseOutline:) keyEquivalent:@"o"].tag = 631;
    [file addItem:NSMenuItem.separatorItem];
    if (sync) {
        command(file, @"문서 링크 열기…", @"O", 233, 0);
        command(file, @"공유하기…", @"", 109, 8);
        command(file, @"동기화 설정…", @"", 145, 2);
        command(file, @"지금 동기화", @"", 145, 1);
        command(file, @"동기화 일시 정지", @"", 145, 0);
        [file addItem:NSMenuItem.separatorItem];
    }
    command(file, @"새 문서", @"n", 115, 0);
    modified(file, @"새 컬렉션…", @"n", 116, 0, NSEventModifierFlagOption | NSEventModifierFlagCommand);
    command(file, @"문서 가져오기…", @"", 142, 0);
    command(file, @"파일 첨부…", @"", 186, 0);
    [file addItem:NSMenuItem.separatorItem];
    command(file, @"새 개요 파일", @"", 629, 0);
    [file addItem:NSMenuItem.separatorItem];
    // The fixed responder-chain close key is distinct from the user's tab action.
    [file addItemWithTitle:@"닫기" action:@selector(performCommand:) keyEquivalent:@"w"].tag = 101;
    NSMenuItem *close = [file addItemWithTitle:@"윈도우 닫기" action:@selector(performClose:) keyEquivalent:@"w"];
    close.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagShift;
    command(file, @"저장…", @"s", 140, 0);
    command(file, @"다른 이름으로 저장…", @"S", 141, 0);
}

static void editMenu(NSMenu *edit) {
    command(edit, @"실행 취소", @"z", HGUndo, 0);
    command(edit, @"실행 복귀", @"Z", HGRedo, 0);
    [edit addItem:NSMenuItem.separatorItem];
    command(edit, @"오려두기", @"x", HGCut, 0);
    command(edit, @"복사하기", @"c", HGCopy, 0);
    command(edit, @"붙여넣기", @"v", HGPaste, 0);
    command(edit, @"이미지로 붙여넣기", @"", 622, 0);
    command(edit, @"이미지 표시 설정…", @"", 621, 0);
    command(edit, @"모두 선택", @"a", HGSelectAll, 0);
    [edit addItem:NSMenuItem.separatorItem];
    command(edit, @"링크 주소 편집…", @"l", 148, 0);
    command(edit, @"댓글 추가", @"M", 150, 0);
}

static void selectionMenu(NSMenu *selection) {
    modified(selection, @"단어 선택", @"w", 591, 0, NSEventModifierFlagControl);
    modified(selection, @"문장 선택", @"s", 591, 1, NSEventModifierFlagControl);
    command(selection, @"문단 선택", @"L", 591, 2);
    command(selection, @"가지 선택", @"B", 49, 1);
    [selection addItem:NSMenuItem.separatorItem];
    NSEventModifierFlags option = NSEventModifierFlagOption | NSEventModifierFlagCommand;
    modified(selection, @"선택 확장", @"\uf700", 591, 3, option);
    modified(selection, @"선택 축소", @"\uf701", 591, 4, option);
}

static void outlineMenu(NSMenu *outline) {
    NSEventModifierFlags option = NSEventModifierFlagOption | NSEventModifierFlagCommand;
    NSEventModifierFlags control = NSEventModifierFlagControl | NSEventModifierFlagCommand;
    command(outline, @"텍스트 · 개요 모드 전환", @"", 592, 0);
    [outline addItem:NSMenuItem.separatorItem];
    command(outline, @"새 행", @"\r", 599, 0);
    modified(outline, @"새 자식 행", @"\r", 40, 3, NSEventModifierFlagShift | NSEventModifierFlagCommand);
    modified(outline, @"행 묶기", @"g", 40, 19, option);
    command(outline, @"행 복제", @"D", 40, 9);
    command(outline, @"행 삭제", @"K", 40, 10);
    [outline addItem:NSMenuItem.separatorItem];
    modified(outline, @"들여쓰기", @"\uf703", 40, 12, control);
    modified(outline, @"내어쓰기", @"\uf702", 40, 13, control);
    [outline addItem:NSMenuItem.separatorItem];
    modified(outline, @"위로 이동", @"\uf700", 40, 14, control);
    modified(outline, @"아래로 이동", @"\uf701", 40, 15, control);
    [outline addItem:NSMenuItem.separatorItem];
    command(outline, @"접기", @"9", 43, 0);
    command(outline, @"펼치기", @"", 43, 1);
    modified(outline, @"하위 행까지 접기", @"9", 43, 2, option);
    modified(outline, @"하위 행까지 펼치기", @"0", 43, 3, option);
    [outline addItem:NSMenuItem.separatorItem];
    modified(outline, @"이 가지에 집중", @"\uf703", 48, 0, option);
    modified(outline, @"줌아웃", @"\uf702", 593, 0, option);
    command(outline, @"한 단계 위로", @"", 48, 1);
    command(outline, @"전체 개요 보기", @"", 48, 2);
    [outline addItem:NSMenuItem.separatorItem];
    command(outline, @"이 가지를 즐겨찾기에 추가", @"", 600, 0);
    command(outline, @"다른 문서로 가지 이동…", @"", 183, 0);
    command(outline, @"다른 문서로 가지 복사…", @"", 184, 0);
}

static void viewMenu(NSMenu *view) {
    command(view, @"명령 팔레트…", @"P", 113, 0);
    command(view, @"모든 공간 검색…", @"k", 112, 0);
    command(view, @"현재 문서에서 찾기…", @"f", 147, 0);
    modified(view, @"현재 문서에서 바꾸기…", @"f", 740, 0, NSEventModifierFlagOption | NSEventModifierFlagCommand);
    command(view, @"완료된 항목 숨기기", @"", 590, 0);
#ifndef R6_RELEASE
    if (dp_find_example_available() || dp_find_example_active())
        [view addItemWithTitle:@"검색 예시 열기" action:@selector(openFindExample:) keyEquivalent:@""];
#endif
    modified(view, @"사이드바 가리기", @"s", 594, 0, NSEventModifierFlagControl | NSEventModifierFlagCommand);
    command(view, @"컬렉션에서 보기", @"", 595, 0);
    command(view, @"문서 토의 보기", @"", 109, 7);
    command(view, @"인박스 보기", @"", 109, 5);
}

static void paneMenu(NSMenu *tabs) {
    command(tabs, @"새 탭…", @"t", 106, 0);
    command(tabs, @"탭을 새 창으로 이동", @"", 270, 0);
    command(tabs, @"닫은 탭 다시 열기", @"T", 272, 0);
    command(tabs, @"탭 닫기", @"", 101, 0);
    modified(tabs, @"이전 탭", @"\t", 108, 0, NSEventModifierFlagControl | NSEventModifierFlagShift);
    modified(tabs, @"다음 탭", @"\t", 107, 0, NSEventModifierFlagControl);
    command(tabs, @"탭 및 패널 목록…", @"", 120, 0);
    command(tabs, @"탭을 왼쪽으로 이동", @"", 274, 0);
    command(tabs, @"탭을 오른쪽으로 이동", @"", 274, 1);
    [tabs addItem:NSMenuItem.separatorItem];
    command(tabs, @"오른쪽으로 분할", @"d", 103, 0);
    command(tabs, @"아래로 분할", @"", 103, 1);
    command(tabs, @"왼쪽으로 분할", @"", 103, 2);
    command(tabs, @"위로 분할", @"", 103, 3);
    command(tabs, @"패널 확대 또는 복귀", @"", 104, 0);
    command(tabs, @"균등 배치", @"", 273, 0);
    command(tabs, @"패널 이동 및 교환…", @"", 603, 0);
    [tabs addItem:NSMenuItem.separatorItem];
    command(tabs, @"방문한 탭 뒤로", @"", 108, 1);
    command(tabs, @"방문한 탭 앞으로", @"", 107, 1);
    // The presentation order differs from Blood's right/down/left/up codes.
    NSArray<NSString *> *names = @[@"오른쪽", @"아래", @"왼쪽", @"위"];
    NSArray<NSNumber *> *order = @[@2, @0, @3, @1];
    for (NSNumber *number in order) {
        NSInteger i = number.integerValue;
        command(tabs, [names[i] stringByAppendingString:@" 패널에 초점"], @"", 596, i);
    }
    NSMenu *move = submenu(tabs, @"패널 위치 및 크기");
    for (NSNumber *number in order) {
        NSInteger i = number.integerValue;
        command(move, [names[i] stringByAppendingString:@"로 패널 이동"], @"", 597, i);
    }
    [move addItem:NSMenuItem.separatorItem];
    for (NSNumber *number in order) {
        NSInteger i = number.integerValue;
        command(move, [names[i] stringByAppendingString:@"로 크기 조절"], @"", 598, i);
    }
}

static void extraMenu(NSMenu *extra, BOOL sync) {
    command(extra, @"UI 컴포넌트 둘러보기", @"", 662, 0);
    NSMenu *appearance = submenu(extra, @"화면 모드");
    command(appearance, @"시스템 설정 따르기", @"", 118, 20);
    command(appearance, @"라이트", @"", 118, 21);
    command(appearance, @"다크", @"", 118, 22);
    [appearance addItem:NSMenuItem.separatorItem];
    command(appearance, @"야간 집필", @"", 118, 1);
    command(extra, @"글자 크게", @"=", 118, 3);
    command(extra, @"글자 작게", @"-", 118, 2);
    command(extra, @"본문 크기 100%", @"0", 118, 0);
    [extra addItem:NSMenuItem.separatorItem];
    NSMenu *style = submenu(extra, @"서식");
    command(style, @"굵게", @"b", 45, 1);
    command(style, @"기울임", @"i", 45, 2);
    command(style, @"취소선", @"X", 45, 4);
    command(style, @"인라인 코드", @"e", 45, 8);
    [style addItem:NSMenuItem.separatorItem];
    NSArray *titles = @[@"본문", @"제목 1", @"제목 2", @"제목 3", @"제목 4", @"제목 5",
                        @"제목 6", @"인용", @"번호 목록", @"할 일", @"완료", @"코드 블록"];
    modified(style, titles[0], @"0", 41, 0, NSEventModifierFlagCommand | NSEventModifierFlagShift);
    for (NSUInteger i = 1; i < titles.count; i++)
        command(style, titles[i], i < 7 ? @(i).stringValue : @"", 41, i);
    command(style, @"코드 언어…", @"", 153, 0);
    command(style, @"코드 블록을 여러 행으로 분리", @"", 53, 0);
    command(style, @"서식 지우기", @"", 52, 0);

    NSMenu *outline = submenu(extra, @"행 및 가지");
    for (NSArray *value in @[@[@"행 복사", @7], @[@"행 오려두기", @57], @[@"문단 서식 유지 붙여넣기", @58]]) {
        NSMenuItem *item = [outline addItemWithTitle:value[0] action:@selector(rowClipboard:) keyEquivalent:@""];
        item.tag = [value[1] integerValue];
    }
    [outline addItem:NSMenuItem.separatorItem];
    command(outline, @"완료 전환", @"", 42, 0);
    command(outline, @"접기 전환", @"", 51, 0);
    command(outline, @"전체 접기", @"", 43, 4);
    command(outline, @"전체 펼치기", @"", 43, 5);
    [outline addItem:NSMenuItem.separatorItem];
    command(outline, @"전체 문서로 전환", @"", 724, 0);

    NSMenu *file = submenu(extra, @"문서 및 파일");
    command(file, @"문서 링크 복사", @"", 234, 0);
    command(file, @"현재 행 링크 복사", @"", 235, 0);
    command(file, @"저장된 버전 다시 읽기…", @"", 187, 0);
    command(file, @"내보내기…", @"", 143, 0);
    command(file, @"이름 변경", @"", 117, 0);
    command(file, @"문서 이동", @"", 158, 0);
    command(file, @"즐겨찾기 전환", @"", 110, 0);
    if (sync) command(file, @"서버판 따로 가져오기…", @"", 145, 3);

    NSMenu *tools = submenu(extra, @"작업 공간");
    command(tools, @"공간", @"E", 109, 1);
    command(tools, @"즐겨찾기", @"", 109, 2);
    command(tools, @"열람 및 접속자", @"", 109, 17);
    command(tools, @"조직", @"", 109, 4);
    if (!sync) command(tools, @"공유", @"", 109, 8);
    command(tools, @"웹 게시", @"", 109, 9);
    command(tools, @"워크스페이스", @"", 109, 10);
    command(tools, @"새로 고침", @"r", 146, 0);

    NSMenu *panes = submenu(extra, @"창과 패널");
    command(panes, @"새 창에서 함께 편집", @"", 271, 0);
    command(panes, @"이전 패널", @"", 275, 0);
    command(panes, @"다음 패널", @"", 275, 1);
    command(panes, @"탭을 다음 패널로 이동", @"", 276, 1);
    command(panes, @"다음 패널과 교환", @"", 278, 1);
    command(panes, @"패널 닫기", @"", 105, 0);
    [extra addItem:NSMenuItem.separatorItem];
    command(extra, @"다음 찾기", @"g", 44, 0);
    command(extra, @"이전 찾기", @"G", 44, 1);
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
