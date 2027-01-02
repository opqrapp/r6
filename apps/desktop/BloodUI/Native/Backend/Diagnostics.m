#import "Diagnostics.h"
#include <errno.h>
#include <unistd.h>

// Each worker records its own completion. IDs remain valid while newer
// events arrive, even if a second request fails with exactly the same status.
enum { HGLogLimit = 300 };
static NSMutableArray<NSDictionary *> *events;
static int64_t sequence;

static NSObject *monitor(void) {
    static NSObject *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        lock = [NSObject new];
        events = [NSMutableArray arrayWithCapacity:HGLogLimit];
    });
    return lock;
}

static int64_t record(NSString *source, NSString *area, NSString *method, NSString *status,
                      NSString *level, NSString *message, NSString *detail) {
    @synchronized (monitor()) {
        if (sequence == INT64_MAX) return 0;
        static NSDateFormatter *clock;
        if (!clock) {
            clock = [NSDateFormatter new];
            clock.locale = [NSLocale localeWithLocaleIdentifier:@"en_US_POSIX"];
            clock.dateFormat = @"MM/dd HH:mm:ss.SSS";
        }
        int64_t key = ++sequence;
        if (events.count == HGLogLimit) [events removeObjectAtIndex:0];
        [events addObject:@{@"id":@(key), @"time":[clock stringFromDate:NSDate.date],
                           @"source":source, @"area":area, @"method":method, @"status":status,
                           @"level":level, @"message":message, @"detail":detail}];
        return key;
    }
}

NSData *HGLogSnapshot(uint64_t *revision, BOOL force) {
    NSArray *snapshot;
    @synchronized (monitor()) {
        if (!force && *revision == (uint64_t)sequence) return nil;
        *revision = (uint64_t)sequence;
        snapshot = events.reverseObjectEnumerator.allObjects;
    }
    return [NSJSONSerialization dataWithJSONObject:snapshot options:0 error:nil];
}

// Never forward URLs, query parameters, headers, request bodies or error text.
// All labels are chosen from the fixed vocabulary below.
static NSString *areaName(NSString *key) {
    return @{@"access":@"공간 공유", @"invite":@"초대", @"mail":@"초대 메일",
             @"organization":@"조직 관리", @"auth":@"계정", @"sync":@"동기화",
             @"document":@"문서", @"workspace":@"워크스페이스", @"server":@"서버"}[key];
}

static NSString *requestArea(NSString *address) {
    NSArray *path = [NSURL URLWithString:address].pathComponents;
    if ([path containsObject:@"access"]) return @"access";
    if ([path containsObject:@"invitations"] || [path containsObject:@"workspace-invitations"]) return @"invite";
    if ([path containsObject:@"organizations"]) return @"organization";
    if ([path containsObject:@"auth"] || [path containsObject:@"session"] ||
        [path containsObject:@"me"]) return @"auth";
    if ([path containsObject:@"documents"] || [path containsObject:@"entries"]) return @"document";
    if ([path containsObject:@"changes"] || [path containsObject:@"assets"]) return @"sync";
    if ([path containsObject:@"workspaces"]) return @"workspace";
    return @"server";
}

static BOOL validMethod(NSString *method) {
    return [@[@"GET", @"HEAD", @"POST", @"PUT", @"PATCH", @"DELETE", @"EVENT"] containsObject:method];
}

static NSString *httpReason(NSInteger status) {
    switch (status) {
        case 400: return @"invalid";
        case 401: return @"unauthorized";
        case 403: return @"forbidden";
        case 404: return @"not-found";
        case 409: return @"conflict";
        case 413: return @"too-large";
        case 429: return @"limited";
        case NSURLErrorTimedOut: return @"timeout";
        default:
            if (status <= 0) return @"offline";
            return status >= 200 && status < 300 ? @"ok" : @"failure";
    }
}

static NSString *eventTitle(NSString *reason) {
    return @{@"ok":@"요청 완료", @"not-found":@"대상을 찾을 수 없음", @"invalid":@"요청 형식 오류",
             @"unauthorized":@"로그인 필요", @"forbidden":@"접근 권한 없음", @"conflict":@"변경 사항 충돌",
             @"limited":@"요청 횟수 제한", @"failure":@"요청 실패", @"started":@"개발 서버 시작",
             @"stopped":@"개발 서버 종료", @"sent":@"메일 발송 요청 접수", @"disabled":@"메일 발송 꺼짐",
             @"mail-failed":@"메일 발송 실패", @"mail-config":@"메일 설정 확인 필요",
             @"mail-rejected":@"발송 요청 거절", @"too-large":@"용량 제한 초과",
             @"timeout":@"응답 시간 초과", @"offline":@"연결 실패"}[reason];
}

static NSString *levelFor(NSString *reason) {
    if ([@[@"ok", @"started", @"stopped", @"sent"] containsObject:reason]) return @"정보";
    if ([@[@"conflict", @"limited", @"disabled"] containsObject:reason]) return @"경고";
    return @"오류";
}

static NSString *requestDetail(NSString *area, NSString *method, NSString *reason) {
    if ([reason isEqual:@"offline"] || [reason isEqual:@"timeout"]) return @"네트워크 연결과 서버 상태를 확인하세요.";
    if ([reason isEqual:@"unauthorized"]) return @"사용 중인 계정의 로그인 상태를 확인하세요.";
    if ([reason isEqual:@"conflict"]) return @"최신 상태를 다시 읽은 뒤 변경 사항을 확인하세요.";
    if ([reason isEqual:@"limited"]) return @"잠시 후 다시 시도하세요.";
    if ([area isEqual:@"access"]) {
        if ([method isEqual:@"POST"] && [reason isEqual:@"not-found"])
            return @"공유할 계정의 첫 로그인 여부와 조직 또는 공간의 접근 권한을 확인하세요.";
        if ([method isEqual:@"POST"]) return @"공간 공유 변경 미리보기";
        if ([method isEqual:@"PUT"]) return @"공간 공유 권한 변경";
        return @"공간 공유 상태 조회";
    }
    if ([area isEqual:@"mail"]) {
        if ([reason isEqual:@"mail-config"]) return @"개발 서버의 메일 발송 설정을 확인하세요.";
        if ([reason isEqual:@"sent"]) return @"메일 서비스가 초대 메일 발송 요청을 접수했습니다.";
        return @"조직 관리에서 초대 상태를 확인하세요.";
    }
    if ([reason isEqual:@"started"] || [reason isEqual:@"stopped"]) return @"동기화용 개발 앱의 전용 서버";
    if ([area isEqual:@"server"] && [method isEqual:@"EVENT"] && [reason isEqual:@"failure"])
        return @"전용 서버의 실행 상태와 개발 설정을 확인하세요.";
    return [NSString stringWithFormat:@"%@ · %@", areaName(area), eventTitle(reason)];
}

static int64_t requestEvent(NSString *source, NSString *area, NSString *method, NSInteger status, NSString *reason) {
    NSString *title = eventTitle(reason);
    NSString *name = areaName(area);
    if (!title || !name || !validMethod(method)) return 0;
    NSString *code = status >= 100 && status <= 599 ? [NSString stringWithFormat:@"HTTP %ld", (long)status] : @"—";
    return record(source, name, method, code, levelFor(reason), title, requestDetail(area, method, reason));
}

int64_t HGRecordRequest(NSDictionary *request, NSInteger status) {
    NSString *method = request[@"method"];
    NSString *reason = httpReason(status);
    // Background polls would crowd failures out of the short history.
    if ([reason isEqual:@"ok"] && ([request[@"poll"] boolValue] || [method isEqual:@"HEAD"])) return 0;
    NSString *area = requestArea(request[@"url"]);
    if ([reason isEqual:@"ok"]) {
        if ([method isEqual:@"GET"] && ![area isEqual:@"access"] && ![area isEqual:@"invite"]) return 0;
        NSString *path = [NSURL URLWithString:request[@"url"]].path;
        if ([path hasSuffix:@"/presence"] || [path hasSuffix:@"/v1/invitations"]) return 0;
    }
    return requestEvent(@"앱", area, method, status, reason);
}

void HGRecordStoreFailure(HGStoreOp operation) {
    NSString *area, *message;
    switch (operation) {
        case HGStoreSaveDocument: case HGStoreCollectSave: case HGStoreSaveFile: case HGStoreSaveFileAs:
        case HGStoreSaveRow: case HGStoreQueueRow: case HGStoreQueueDocument:
            area = @"문서"; message = @"저장 실패"; break;
        case HGStoreOpenDocument: case HGStoreOpenFile: case HGStoreReloadDocument:
            area = @"문서"; message = @"열기 실패"; break;
        case HGStoreSyncNow: case HGStoreToggleSync:
            area = @"동기화"; message = @"동기화 요청 실패"; break;
        case HGStoreCatalog:
            area = @"워크스페이스"; message = @"공간 목록 읽기 실패"; break;
        default: return;
    }
    record(@"앱", area, @"EVENT", @"—", @"오류", message, @"작업 중이던 화면에서 오류 안내를 확인하세요.");
}

// The helper's stderr may also contain arbitrary runtime diagnostics. Accept
// only our short, complete wire records, never a partial line or a free string.
static void consumeLine(const char *bytes, size_t length) {
    if (length < 7 || memcmp(bytes, "R6LOG ", 6)) return;
    NSString *line = [[NSString alloc] initWithBytes:bytes length:length encoding:NSASCIIStringEncoding];
    NSArray<NSString *> *parts = [line componentsSeparatedByString:@" "];
    if (parts.count != 5) return;
    NSInteger status = parts[3].integerValue;
    if (![parts[3] isEqual:@(status).stringValue] || (status != 0 && (status < 100 || status > 599))) return;
    requestEvent(@"서버", parts[1], parts[2], status, parts[4]);
}

void HGReadServerLogs(NSFileHandle *input) {
    char line[96], buffer[4096];
    size_t count = 0;
    for (;;) {
        ssize_t n = read(input.fileDescriptor, buffer, sizeof(buffer));
        if (n < 0 && errno == EINTR) continue;
        if (n <= 0) return;
        @autoreleasepool {
            for (ssize_t i = 0; i < n; i++) {
                if (buffer[i] == '\n') {
                    if (count < sizeof(line)) consumeLine(line, count);
                    count = 0;
                } else if (count < sizeof(line)) {
                    line[count++] = buffer[i];
                }
            }
        }
    }
}
