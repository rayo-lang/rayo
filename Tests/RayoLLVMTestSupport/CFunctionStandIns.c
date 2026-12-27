#include "CFunctionStandIns.h"

#include <stdbool.h>
#include <stdint.h>

// Compiled by the host's C compiler, it takes and returns `bool` as the host's C calling convention does.
static bool negated(bool value) {
    return !value;
}

const void *rayo_test_negated_address(void) {
    return (const void *)(uintptr_t)&negated;
}

// The address that `rayo_test_stash` keeps, one for each thread, since tests run side by side.
static _Thread_local int64_t *stashed;

static void stash(int64_t *place) {
    stashed = place;
}

static void poke(void) {
    *stashed += 100;
}

static void look(int64_t *place) {
    (void)place;
}

const void *rayo_test_stash_address(void) {
    return (const void *)(uintptr_t)&stash;
}

const void *rayo_test_poke_address(void) {
    return (const void *)(uintptr_t)&poke;
}

const void *rayo_test_look_address(void) {
    return (const void *)(uintptr_t)&look;
}
