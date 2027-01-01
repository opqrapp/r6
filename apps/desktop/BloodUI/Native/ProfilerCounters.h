#pragma once
#include <stdint.h>

// Traffic accumulates for the life of the process. Editor bytes are a gauge
// published on the AppKit thread so sampling never enters Blood from a worker.
typedef struct { uint64_t sent, received, editor; } HGProfilerCounters;

HGProfilerCounters HGReadProfilerCounters(void);
void HGRecordProfilerTraffic(uint64_t sent, uint64_t received);
void HGSetProfilerEditorBytes(uint64_t bytes);

static inline uint64_t HGSumProfilerBytes(uint64_t total, uint64_t bytes) {
    return bytes > UINT64_MAX - total ? UINT64_MAX : total + bytes;
}
