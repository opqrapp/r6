#import "Diagnostics.h"
#import "CommandQueries.h"
#import "outline.h"
#include <assert.h>

static void serverInput(void) {
    NSPipe *stream = [NSPipe pipe];
    NSString *noise = [@"R6LOG server EVENT 0 started" stringByPaddingToLength:200 withString:@"x" startingAtIndex:0];
    NSString *text = [noise stringByAppendingString:
        @"R6LOG server EVENT 0 started\n"
         "ordinary stderr secret@example.invalid\n"
         "R6LOG mail EVENT 0 forbidden-leak\n"
         "R6LOG server SECRET 403 forbidden\n"
         "R6LOG access POST 404@example.invalid not-found\n"
         "R6LOG secret GET 200 ok\n"
         "R6LOG access POST 404 not-found\n"
         "R6LOG mail EVENT 0 mail-rejected\n"
         "R6LOG mail EVENT 403 email.sending.error.email.recipient_plan_restricted 10208\n"
         "R6LOG mail EVENT 403 email.sending.error.email.secret 10208\n"
         "R6LOG mail EVENT 403 mail-forbidden 10208@example.invalid\n"
         "R6LOG mail EVENT 403 mail-forbidden 9999999\n"
         "R6LOG mail EVENT 0 mail-record\n"
         "R6LOG mail EVENT 0 sent"];
    [stream.fileHandleForWriting writeData:[text dataUsingEncoding:NSUTF8StringEncoding]];
    [stream.fileHandleForWriting closeFile];
    HGReadServerLogs(stream.fileHandleForReading);
}

void HGCheckDiagnostics(void) {
    uint64_t revision = 0;
    HGLogSnapshot(&revision, YES);
    uint64_t before = revision;
    NSDictionary *request = @{@"url":@"http://127.0.0.1/v1/workspaces/private-id/access?secret=recipient",
                              @"token":@"secret-key", @"method":@"POST", @"organization":@"secret@example.invalid"};
    int64_t target = HGRecordRequest(request, 404);
    assert(target > 0 && (uint64_t)target == before + 1);
    assert(!HGRecordRequest(@{@"url":@"https://secret/poll", @"method":@"GET", @"poll":@YES}, 200));
    serverInput();
    NSData *data = HGLogSnapshot(&revision, NO);
    assert(data && revision == before + 5 && !HGLogSnapshot(&revision, NO));
    NSString *text = [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding];
    assert(![text containsString:@"secret"] && ![text containsString:@"private-id"] &&
           ![text containsString:@"127.0.0.1"] && ![text containsString:@"@example.invalid"]);
    NSArray *list = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    assert([list[0][@"source"] isEqual:@"서버"] && [list[0][@"level"] isEqual:@"오류"]);
    assert([list[0][@"message"] isEqual:@"발송 상태 저장 실패"]);
    assert([list[1][@"status"] isEqual:@"HTTP 403"] && [list[1][@"message"] isEqual:@"요금제상 인증된 수신자만 허용"]);
    assert([list[1][@"detail"] isEqual:@"Cloudflare 10208 · email.sending.error.email.recipient_plan_restricted"]);
    assert([list[3][@"status"] isEqual:@"HTTP 404"] && [list[3][@"area"] isEqual:@"공간 공유"]);
    assert([list[4][@"source"] isEqual:@"앱"] && [list[4][@"id"] longLongValue] == target);

    uint64_t window = hg_logs_open();
    assert(window && hg_action(window, HGResize, 0, 0, 0, 0, 840, 584, NULL, 0));
    assert(hg_logs_update(window, data.bytes, data.length, target));
    assert(hg_render(window, 1));
    dispatch_apply(320, DISPATCH_APPLY_AUTO, ^(size_t i) {
        HGRecordRequest(request, i % 2 ? 409 : 200);
    });
    data = HGLogSnapshot(&revision, NO);
    list = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    assert(list.count == 300 && revision == before + 325);
    for (NSUInteger i = 0; i < list.count; i++)
        assert([list[i][@"id"] unsignedLongLongValue] == revision - i);
    assert(hg_logs_update(window, data.bytes, data.length, target));
    assert(hg_render(window, 1) && hg_gallery_close(window));
}
