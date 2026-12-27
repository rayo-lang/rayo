#ifndef RAYO_LLVM_TEST_SUPPORT_C_FUNCTION_STAND_INS_H
#define RAYO_LLVM_TEST_SUPPORT_C_FUNCTION_STAND_INS_H

/// The address of a C function that returns the negation of the `bool` it takes, which a program under test calls as
/// `rayo_test_negated`.
const void *rayo_test_negated_address(void);

/// The address of a C function that keeps the pointer to an `int64_t` it takes, for each thread apart, which a program
/// under test calls as `rayo_test_stash`.
const void *rayo_test_stash_address(void);

/// The address of a C function that takes nothing, and adds 100 to what the pointer this thread stashed last points
/// to, which a program under test calls as `rayo_test_poke`.
const void *rayo_test_poke_address(void);

/// The address of a C function that does nothing with the pointer to an `int64_t` it takes, which a program under test
/// calls as `rayo_test_look`.
const void *rayo_test_look_address(void);

#endif
