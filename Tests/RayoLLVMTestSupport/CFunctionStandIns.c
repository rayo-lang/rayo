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
