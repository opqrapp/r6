#import <Foundation/Foundation.h>
#import "Checks.h"
#import <assert.h>

extern uint64_t dp_backend_handle(void);
extern void test_cleanup(void);
extern bool dp_profile_callback(void);

int main(void) {
    @autoreleasepool {
        NSArray<NSString *> *args = NSProcessInfo.processInfo.arguments;
        uint64_t seed = 0;
        if ([args containsObject:@"--check-worktree"]) {
            assert(blood_thread_enter() == 0);
            BOOL local = [args.lastObject isEqualToString:@"local"];
            BOOL editor = [args containsObject:@"--local-login"] || [args containsObject:@"--restart"];
            if (local && !editor) assert(dp_profile_callback());
            assert(r6_check_worktree(dp_backend_handle()));
            assert(!blood_last_trap_code());
            if (local && editor) runBloodWindowChecks(seed);
            blood_thread_leave();
            return 0;
        }
        NSData *arguments = [NSJSONSerialization dataWithJSONObject:args options:0 error:nil];
        assert(blood_thread_enter() == 0);
        bool ok = r6_check_seed(arguments.bytes, arguments.length, &seed, 1);
        blood_thread_leave();
        if (!ok) {
            fprintf(stderr, "--workspace-seed 다음에 번호 하나를 지정하고 단독 검사 옵션과 함께 쓰지 마세요.\n");
            return 2;
        }
        runBloodWindowChecks(seed);
        test_cleanup();
        return 0;
    }
}
