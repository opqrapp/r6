#import "InputView.h"
#import <QuartzCore/QuartzCore.h>
#import <assert.h>
#import <mach/mach.h>

extern uint64_t benchmark_document(int32_t index);
extern uint64_t benchmark_explorer(uint64_t *child);

typedef struct {
    uint64_t handle;
    __unsafe_unretained HGInputView *display;
} Benchmark;

static const uint64_t bodyLength = 10000 * 41 - 1;

// Measure the main-thread Blood command through reflow. With --draw also
// submit the Metal frame, without waiting for the display server.
static double run(Benchmark b, uint64_t op, uint64_t arg, const char *text) {
    size_t size = strlen(text);
    uint64_t replacement = op == HGInsert || op == HGMark ? UINT64_MAX : 0;
    double start = CACurrentMediaTime();
    bool ok = hg_action(b.handle, op, arg, 0, replacement, 0, 0, 0, (const uint8_t *)text, size);
    if (b.display) {
        [b.display paint];
        [CATransaction flush];
    }
    double elapsed = (CACurrentMediaTime() - start) * 1000;
    if (!ok || blood_last_trap_code()) {
        fprintf(stderr, "Blood 명령 %llu(%llu) 실패\n", op, arg);
        abort();
    }
    return elapsed;
}

static double command(Benchmark b, uint64_t op, uint64_t arg) {
    if (op == HGDeleteBackward) arg = UINT64_MAX; // Delete the preceding grapheme.
    return run(b, op, arg, "");
}

static int compare(const void *a, const void *b) {
    double x = *(const double *)a, y = *(const double *)b;
    return (x > y) - (x < y);
}

// The sample returns only the elapsed part. Setup, assertions and resetting
// the cursor or document stay outside the timer.
static void measure(const char *label, int count, double (^sample)(int)) {
    double samples[1000];
    assert(count > 0 && count <= 1000);
    for (int i = 0; i < count + 8; i++) {
        @autoreleasepool {
            double elapsed = sample(i);
            if (i >= 8) samples[i - 8] = elapsed;
        }
    }
    qsort(samples, count, sizeof(double), compare);
    printf("%s %d회 p50 %.4f ms, p95 %.4f ms\n", label, count,
           samples[(count - 1) / 2], samples[(count * 95 - 1) / 100]);
}

static double footprint(void) {
    task_vm_info_data_t info;
    mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
    kern_return_t result = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&info, &count);
    assert(result == KERN_SUCCESS);
    return info.phys_footprint / (1024.0 * 1024.0);
}

static void historyMemory(Benchmark b) {
    // Blood bounds history by row count. Count only the versions still reachable.
    command(b, HGSelect, 40);
    assert(!hg_query(b.handle, HGCanUndo));
    double initial = footprint();
    for (int i = 0; i < 100; i++) {
        @autoreleasepool {
            command(b, HGNewline, 0);
            assert(hg_query(b.handle, HGLength) == bodyLength + i + 1);
        }
    }
    double retained = footprint();
    int undos = 0;
    while (undos < 100 && hg_query(b.handle, HGCanUndo)) {
        @autoreleasepool {
            command(b, HGUndo, 0);
            undos++;
            assert(hg_query(b.handle, HGLength) == bodyLength + 100 - undos);
        }
    }
    assert(undos > 0 && !hg_query(b.handle, HGCanUndo));
    printf("행 분할 100회, 보존한 버전 %d개, 프로세스 메모리 %.1f → %.1f MiB (%+.1f MiB)\n",
           undos + 1, initial, retained, retained - initial);
}

static void explorer(Benchmark b) {
    uint64_t child = 0;
    uint64_t root = benchmark_explorer(&child);
    assert(root && child && root != child);
    command(b, HGPoll, 0);
    command(b, 111, child);
    command(b, 111, child);
    assert(hg_query(b.handle, 28) == 2);
    measure("방향키 이동", 100, ^double(int i) {
        return command(b, HGVisualMove, i % 2 == 0);
    });
    measure("문서 8개 접기·펼치기", 100, ^double(int) {
        return command(b, 111, child);
    });
    measure("폴더 2,000개 접기·펼치기", 100, ^double(int) {
        return command(b, 111, root);
    });
    measure("사이드바 너비 1pt 변경", 100, ^double(int i) {
        return command(b, 125, 240 + i);
    });
    assert(hg_query(b.handle, 28) == 2 && !hg_query(b.handle, HGDirty));
}

static void panes(Benchmark b, uint64_t first) {
    uint64_t second = benchmark_document(2);
    uint64_t third = benchmark_document(3);
    command(b, HGPoll, 0);
    command(b, 103, 0);
    command(b, 100, second);
    uint64_t tabs = hg_query(b.handle, 24);
    assert(hg_query(b.handle, 84) & 16);
    measure("두 패널 포커스 전환", 300, ^double(int i) {
        double elapsed = command(b, 275, 1);
        assert(hg_query(b.handle, HGDocument) == (i % 2 ? second : first));
        return elapsed;
    });
    measure("패널 교환", 300, ^double(int) {
        return command(b, 278, 1);
    });
    measure("패널 확대·복귀", 300, ^double(int) {
        return command(b, 104, 0);
    });
    measure("세 번째 패널 분할 및 문서 열기", 30, ^double(int) {
        double elapsed = command(b, 103, 1);
        elapsed += command(b, 100, third);
        assert(hg_query(b.handle, HGDocument) == third && hg_query(b.handle, HGLength) == bodyLength);
        // Split duplicates the current tab before opening the third document.
        command(b, 101, 0);
        command(b, 101, 0);
        assert(hg_query(b.handle, 24) == tabs && hg_query(b.handle, HGDocument) == second);
        return elapsed;
    });
}

static void editor(Benchmark b) {
    command(b, HGSelect, 41);
    measure("한 글자 삽입", 1000, ^double(int) {
        double elapsed = run(b, HGInsert, 0, "가");
        assert(hg_query(b.handle, HGSelectionStart) == 42);
        command(b, HGDeleteBackward, 0);
        return elapsed;
    });
    measure("한글 조합 갱신", 1000, ^double(int) {
        run(b, HGMark, 1, "ㄱ");
        double elapsed = run(b, HGMark, 1, "가");
        assert(hg_query(b.handle, HGMarkedLength) == 1);
        run(b, HGInsert, 0, "가");
        command(b, HGDeleteBackward, 0);
        return elapsed;
    });
    assert(hg_query(b.handle, HGSelectionStart) == 41 && hg_query(b.handle, HGLength) == bodyLength);
    command(b, 592, 0);
    assert(hg_query(b.handle, 29));
    measure("자식 100개가 있는 가지 이동", 100, ^double(int i) {
        double elapsed = command(b, 40, i % 2 ? 15 : 14);
        assert(hg_query(b.handle, HGSelectionStart) == (i % 2 ? 41 : 0));
        return elapsed;
    });
    command(b, 592, 0);
    assert(!hg_query(b.handle, 29));
    command(b, HGSelect, 40);
    measure("Return 행 추가", 100, ^double(int) {
        double elapsed = command(b, HGNewline, 0);
        assert(hg_query(b.handle, HGSelectionStart) == 41);
        command(b, HGDeleteBackward, 0);
        return elapsed;
    });
    measure("Backspace 행 병합", 100, ^double(int) {
        command(b, HGNewline, 0);
        double elapsed = command(b, HGDeleteBackward, 0);
        assert(hg_query(b.handle, HGSelectionStart) == 40);
        return elapsed;
    });
    assert(hg_query(b.handle, HGLength) == bodyLength);
    command(b, HGNewline, 0);
    measure("분할 실행 취소", 60, ^double(int) {
        double elapsed = command(b, HGUndo, 0);
        assert(hg_query(b.handle, HGLength) == bodyLength);
        command(b, HGRedo, 0);
        return elapsed;
    });
    measure("분할 다시 실행", 60, ^double(int) {
        command(b, HGUndo, 0);
        double elapsed = command(b, HGRedo, 0);
        assert(hg_query(b.handle, HGLength) == bodyLength + 1);
        return elapsed;
    });
    command(b, HGUndo, 0);
}

static void saves(Benchmark b) {
    command(b, HGAutosave, 0);
    measure("한 행 동기 저장", 20, ^double(int i) {
        if (i % 2) command(b, HGDeleteBackward, 0);
        else run(b, HGInsert, 0, "가");
        double elapsed = command(b, HGAutosave, 0);
        assert(!hg_query(b.handle, HGDirty));
        return elapsed;
    });
    measure("한 행 자동 저장 요청", 20, ^double(int i) {
        if (i % 2) command(b, HGDeleteBackward, 0);
        else run(b, HGInsert, 0, "나");
        double elapsed = command(b, HGAutosave, 1);
        assert(hg_query(b.handle, HGDirty));
        command(b, HGAutosave, 0);
        assert(!hg_query(b.handle, HGDirty));
        return elapsed;
    });
    measure("구조 변경 자동 저장 완료", 20, ^double(int i) {
        command(b, i % 2 ? HGDeleteBackward : HGNewline, 0);
        double start = CACurrentMediaTime();
        command(b, HGAutosave, 1);
        command(b, HGAutosave, 0);
        double elapsed = (CACurrentMediaTime() - start) * 1000;
        assert(!hg_query(b.handle, HGDirty));
        return elapsed;
    });
    assert(hg_query(b.handle, HGLength) == bodyLength);
}

void benchmarkBlood(HGInputView *view, NSArray<NSString *> *args) {
    Benchmark b = {view.handle, [args containsObject:@"--draw"] ? view : nil};
    assert(hg_query(b.handle, 24) == 1 && hg_query(b.handle, HGLength) == 0);
    assert(hg_query(b.handle, HGWritable) && !hg_query(b.handle, HGDirty));
    puts(b.display ? "Blood 명령 및 Metal 그리기 제출" : "Blood 명령 및 배치");
    if ([args containsObject:@"--explorer-benchmark"]) {
        explorer(b);
        return;
    }
    uint64_t first = benchmark_document(1);
    command(b, HGPoll, 0);
    double open = command(b, 100, first);
    assert(hg_query(b.handle, HGDocument) == first && hg_query(b.handle, HGLength) == bodyLength);
    printf("1만 행, 행당 40자, 첫 열기 %.2f ms\n", open);
    if ([args containsObject:@"--history-memory"]) {
        historyMemory(b);
    } else if ([args containsObject:@"--panes"]) {
        panes(b, first);
    } else {
        editor(b);
        saves(b);
        panes(b, first);
    }
}
