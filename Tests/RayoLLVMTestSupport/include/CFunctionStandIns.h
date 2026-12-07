#ifndef RAYO_LLVM_TEST_SUPPORT_C_FUNCTION_STAND_INS_H
#define RAYO_LLVM_TEST_SUPPORT_C_FUNCTION_STAND_INS_H

/// The address of a C function that returns the negation of the `bool` it takes, which a program under test calls as
/// `rayo_test_negated`.
const void *rayo_test_negated_address(void);

#endif
