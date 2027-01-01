#if defined(R6_BLOOD_UNIT) && !defined(R6_DESKTOP_BACKEND)
#include <inttypes.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

// Blood unit tests drive the organization menu and catalog refreshes through
// the real dispatcher, which links Store.call and Store.result. No backend
// exists here, so a call aborts unless the test listed it first with
// dp_store_expect: the same op, arguments and bytes, in order. A listed call
// succeeds with an empty reply unless dp_store_reply sets a result.
// The desktop and service-test builds link Bridge.m.
enum { SCRIPT_CALLS = 16, SCRIPT_BYTES = 1024, SCRIPT_REPLY = 4096 };

typedef struct {
    uint64_t op, document, argument;
    size_t size, reply_size;
    bool failed;
    uint8_t data[SCRIPT_BYTES];
    uint8_t reply[SCRIPT_REPLY];
} ScriptedCall;

// Each test thread has its own script.
static _Thread_local ScriptedCall script[SCRIPT_CALLS];
static _Thread_local size_t script_count, script_next;
static _Thread_local bool script_replied;

bool dp_store_expect(uint64_t op, uint64_t document, uint64_t argument, const uint8_t *data, size_t size) {
    if (script_count >= SCRIPT_CALLS || size > SCRIPT_BYTES || (size > 0 && !data)) return false;
    ScriptedCall *call = &script[script_count];
    *call = (ScriptedCall){ .op = op, .document = document, .argument = argument, .size = size };
    if (size > 0) memcpy(call->data, data, size);
    script_count++;
    return true;
}

// The call listed last replies with these bytes instead of nothing.
bool dp_store_reply(const uint8_t *data, size_t size, bool failed) {
    if (script_count <= script_next || size > SCRIPT_REPLY || (size > 0 && !data)) return false;
    ScriptedCall *call = &script[script_count - 1];
    if (size > 0) memcpy(call->reply, data, size);
    call->reply_size = size;
    call->failed = failed;
    return true;
}

// Ends the script and returns how many listed calls never came.
uint64_t dp_store_finish(void) {
    uint64_t unmet = script_count - script_next;
    if (unmet > 0) {
        const ScriptedCall *call = &script[script_next];
        fprintf(stderr, "오지 않은 저장소 호출 %" PRIu64 "건, 첫 번째 op=%" PRIu64 "\n", unmet, call->op);
    }
    script_count = 0;
    script_next = 0;
    script_replied = false;
    return unmet;
}

uint64_t dp_service(uint64_t op, uint64_t document, uint64_t argument, const uint8_t *data, size_t size) {
    if (script_next < script_count && !script_replied) {
        const ScriptedCall *call = &script[script_next];
        if (call->op == op && call->document == document && call->argument == argument && call->size == size &&
            (size == 0 || memcmp(call->data, data, size) == 0)) {
            script_next++;
            script_replied = true;
            return call->failed ? 0 : 1;
        }
        fprintf(stderr, "예상한 저장소 호출 %zu번: op=%" PRIu64 ", document=%" PRIu64 ", argument=%" PRIu64
                ", \"%.*s\"\n", script_next, call->op, call->document, call->argument, (int)call->size, call->data);
    }
    int shown = data && size <= SCRIPT_BYTES ? (int)size : 0;
    fprintf(stderr, "Blood 단위 검사에는 저장소가 없습니다: dp_service(op=%" PRIu64 ", document=%" PRIu64
            ", argument=%" PRIu64 ", %zu바이트 \"%.*s\")\n", op, document, argument, size, shown,
            shown ? (const char *)data : "");
    abort();
}

uint64_t dp_result(uint8_t *bytes, size_t count) {
    // request() reads a reply's size with no buffer, then a non-empty one into a buffer of that size.
    if (script_replied && script_next > 0) {
        const ScriptedCall *call = &script[script_next - 1];
        if (count == 0 && call->reply_size > 0) return call->reply_size;
        if (count == call->reply_size && (count == 0 || bytes)) {
            if (count > 0) memcpy(bytes, call->reply, count);
            script_replied = false;
            return count;
        }
    }
    fprintf(stderr, "Blood 단위 검사에는 저장소가 없습니다: dp_result(%zu바이트)\n", count);
    abort();
}
#endif
