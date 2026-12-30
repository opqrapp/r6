#import "InputView.h"

void confirmDraftClose(HGInputView *view, NSString *payload) {
    NSData *data = [payload dataUsingEncoding:NSUTF8StringEncoding];
    NSDictionary *prompt = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    NSString *token = prompt[@"token"];
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = [NSString stringWithFormat:@"‘%@’ 초안을 삭제하고 닫을까요?", prompt[@"name"]];
    alert.informativeText = [prompt[@"synced"] boolValue]
        ? @"이 초안은 내 모든 기기에서 영구 삭제되며 복원할 수 없습니다. 오프라인인 기기에는 연결 후 반영됩니다."
        : @"이 초안은 이 Mac에서 영구 삭제되며 복원할 수 없습니다.";
    [alert addButtonWithTitle:@"취소"].keyEquivalent = @"\033";
    [alert addButtonWithTitle:@"삭제하고 닫기"].hasDestructiveAction = YES;
    [alert beginSheetModalForWindow:view.window completionHandler:^(NSModalResponse answer) {
        [view send:(HGEvent){.op = 650, .a = answer == NSAlertSecondButtonReturn} text:token];
    }];
}
