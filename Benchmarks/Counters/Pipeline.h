#pragma once

#include <stdint.h>
#include <stdio.h>
#include <time.h>
#include <unistd.h>

#ifdef __APPLE__
#include <libproc.h>

// The process count includes the worker thread that runs the compiler stages.
static inline struct rusage_info_v4 pipeline_usage(void) {
    struct rusage_info_v4 usage = {0};
    if (proc_pid_rusage(getpid(), RUSAGE_INFO_V4, (rusage_info_t *)&usage) != 0) {
        perror("proc_pid_rusage");
        _exit(1);
    }
    return usage;
}
#else
#include <linux/perf_event.h>
#include <sys/resource.h>
#include <sys/syscall.h>
#if __has_include(<valgrind/cachegrind.h>)
#include <valgrind/cachegrind.h>
#endif

static inline int pipeline_counter(void) {
    // Count user-space instructions on this thread and the compiler thread it starts.
    struct perf_event_attr event = {0};
    event.size = sizeof(event);
    event.type = PERF_TYPE_HARDWARE;
    event.config = PERF_COUNT_HW_INSTRUCTIONS;
    event.inherit = 1;
    event.exclude_kernel = 1;
    event.exclude_hv = 1;
    return (int)syscall(SYS_perf_event_open, &event, 0, -1, -1, 0);
}
#endif

typedef struct {
    struct timespec start;
#ifdef __APPLE__
    uint64_t instructions;
#else
    int counter;
#endif
} PipelineMeasurement;

static inline PipelineMeasurement pipeline_begin(void) {
    PipelineMeasurement measurement;
#ifdef __APPLE__
    measurement.instructions = pipeline_usage().ri_instructions;
#else
    measurement.counter = pipeline_counter();
#endif
    clock_gettime(CLOCK_MONOTONIC, &measurement.start);
#ifdef CACHEGRIND_START_INSTRUMENTATION
    CACHEGRIND_START_INSTRUMENTATION;
#endif
    return measurement;
}

static inline void pipeline_end(PipelineMeasurement measurement) {
#ifdef CACHEGRIND_STOP_INSTRUMENTATION
    CACHEGRIND_STOP_INSTRUMENTATION;
#endif
    struct timespec end;
    clock_gettime(CLOCK_MONOTONIC, &end);

    // Peak memory is a process high-water mark. It cannot be subtracted like instructions.
    uint64_t instructions = 0;
    uint64_t peak;
#ifdef __APPLE__
    struct rusage_info_v4 usage = pipeline_usage();
    instructions = usage.ri_instructions - measurement.instructions;
    peak = usage.ri_lifetime_max_phys_footprint;
#else
    if (measurement.counter >= 0) {
        if (read(measurement.counter, &instructions, sizeof(instructions)) != sizeof(instructions)) {
            instructions = 0;
        }
        close(measurement.counter);
    }
    struct rusage usage = {0};
    getrusage(RUSAGE_SELF, &usage);
    peak = (uint64_t)usage.ru_maxrss * 1024;
#endif

    long long nanos = (end.tv_sec - measurement.start.tv_sec) * 1000000000LL
                    + end.tv_nsec - measurement.start.tv_nsec;
    fprintf(stderr, "rayoc-pipeline %llu %lld %llu\n",
            (unsigned long long)instructions, nanos, (unsigned long long)peak);
}
