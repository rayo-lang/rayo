# Compiler module audit

This review covers all 97 Swift source files in RayoOwnership, RayoIR and RayoLLVM at `3be67da4`. It includes a syntax scan of every file, manual review of the main execution and error paths, and local tests on macOS. The C bindings, runtime implementation, parser and driver are outside the source inventory.

## Changes after the audit

- Ownership now matches unread stores to their program points in one forward pass. The checks share one access index per body. Edge insertion uses the terminator's own successor order, including repeated switch targets.
- IR builds projection steps in one buffer and keeps operator conversions beside their declarations. Argument evaluation and access starts remain separate so their order stays explicit.
- LLVM now visits reachable blocks in control-flow preorder. A regression reproduced a crash when block 2 began an access used in block 1. The emitter now sees the definition first. Arrays and structures also share temporary storage handling, and borrowed arguments use their actual attributes directly.
- All three modules pass the layout and ownership scan. Swift rejects ownership modifiers on subscript parameters, so the checker skips those parameters and still checks methods.

All 750 tests across Ownership, IR, LLVM, Driver and Compiler passed after the changes. The reordered-block regression ran in both debug and release modes. All six style checker tests passed.

The counts, line numbers and recommendations below describe the original review. No speedup was measured.

## Original results

The review reproduced one crash in the LLVM symbol decoder and verified the fix. The other findings concern design, readability, possible scaling costs and test coverage. No timing measurements were taken.

| Module | Files | Wrapped lists | Inline blocks | Switch layout | Grouped enum elements | Total layout | Ownership prompts |
|---|---:|---:|---:|---:|---:|---:|---:|
| RayoOwnership | 22 | 42 | 74 | 73 | 0 | 189 | 177 |
| RayoIR | 43 | 65 | 71 | 158 | 5 | 299 | 292 |
| RayoLLVM | 32 | 194 | 82 | 91 | 0 | 367 | 277 |
| Total | 97 | 301 | 227 | 322 | 5 | 855 | 746 |

These counts refer to diagnostics. One line can trigger several. No line exceeded 120 characters. No scanned function, initializer or explicit accessor exceeded 50 code lines. Each ownership prompt requires checking how the caller passes the value and whether a signature is fixed externally.

Reproduce the inventory using the [audit guide](audits.md).

```sh
python3 scripts/check_style.py --audit Sources/RayoOwnership Sources/RayoIR Sources/RayoLLVM
```

## RayoOwnership

**Scope.** Five top-level files, five for exclusivity, five for initialization, three for liveness, two for retirements and two for unused values.

**Path through the module.** `OwnershipChecker.check` checks moves first. It computes access conflicts and inserts access ends before retiring locals. It gives initialization errors priority over conflicts, then checks unread stores. An invalid function loses its body and retains diagnostics by function ID. Valid bodies pass to the emitter with explicit lifetime events.

### Unread stores can trigger a quadratic scan

[UnusedValueChecker.swift](../../Sources/RayoOwnership/UnusedValues/UnusedValueChecker.swift) lines 61–106 collect unread stores in a backward walk. When any local in the function has an escaping address, a forward walk tests every collected store at every point in its block. With P points and S unread stores this takes P × S comparisons.

Consume the candidates in increasing statement order during the forward walk. Keep the address check at the point before each store. Test several unread assignments before and after an address escapes, including an unrelated local and a branch where the address never escapes. Check exact diagnostic order. The existing escape tests cover the distinction between earlier and later stores.

### Keep edge identity with the terminator

[EdgeStatements.swift](../../Sources/RayoOwnership/EdgeStatements.swift) lines 26–74 split shared incoming edges and replace a successor by index. The replacement logic separately encodes IR's ordering of branch arms, switch targets and fallback. A change in one module could redirect a lifetime event to another path.

Keep the decision to split an edge here. Put successor replacement beside the IR successor enumeration. Test repeated target IDs with the fallback sharing a target. Redirect one index and assert every other edge stays unchanged. Retain the implicit entry edge for block zero.

### Distinguish temporary analysis state from diagnostics

[AccessExtents.swift](../../Sources/RayoOwnership/Exclusivity/AccessExtents.swift) lines 55–136 calculate liveness per effect, per statement and across block edges. Their nested arrays use similar types for different positions. A named block result could expose the points before statements and after effects separately. Preserve the distinction between an unreachable block and a reachable block with no live accesses.

[OwnershipChecker.swift](../../Sources/RayoOwnership/OwnershipChecker.swift) lines 26–31 describe error priority as check order. State the priority directly and explain why initialization sees the rewritten body. Verify a function with both initialization and conflict errors alongside a valid function.

**First cleanup.** Start with the 30 layout findings in `UnusedValueChecker.swift` and 22 in `MoveChecker.swift`. Preserve field-specific diagnostics, handling of dynamic array indices and the insertion order of retirements. Use the unused-value, field-move, access-extent and enum-lifetime suites.

## RayoIR

**Scope.** Twenty-four IR representation files, ten dataflow files, eight lowering files and the text printer.

**Path through the module.** Lowering preserves IDs and creates a body per checked function. The builder records statements and closes each block with a terminator. A discriminant switch shares a selector across compatible tests. Guards and nested tests retain their own paths. The solver propagates states only through reachable blocks, including backward analysis in loops without exits.

### Avoid rebuilding the access index

The former `IRBody+Accesses.swift` rebuilt an access dictionary to find the largest ID. Exclusivity already had the dictionary. Local use analysis built another dictionary after ends had been inserted. Addressed locals required another walk. [BodyAccesses.swift](../../Sources/RayoIR/IR/BodyAccesses.swift) now collects all three together.

Compute access information once per body version and pass the relevant facts to the consumers. Avoid a stored cache on a mutable body. Keep the count equal to the highest ID plus one, including sparse IDs. Test empty bodies, gaps, multiple accesses to a local and a rewritten body. Assess cost locally before introducing shared storage.

### Build projected places in one pass

[FunctionLowering+Expressions.swift](../../Sources/RayoIR/Lowering/FunctionLowering+Expressions.swift) lines 95–106 append one step at a time. [Place.swift](../../Sources/RayoIR/IR/Place.swift) line 34 constructs a new array with the existing prefix for every append. A projection of depth D requests copies of prefixes of lengths zero through D minus one.

Accumulate the steps in one buffer before constructing the final place. Preserve evaluation order for dynamic subscripts, the root of a mutable binding and the bounds check at each index. Exercise mixed field and array paths with a side effect in the index.

### Keep the order of arguments and accesses explicit

[FunctionLowering+Expressions.swift](../../Sources/RayoIR/Lowering/FunctionLowering+Expressions.swift) lines 205–234 compute which arguments can mutate storage, evaluate the arguments, then begin accesses. Combining these passes carelessly can start an access before all arguments have executed. Keep those two phases visible. Test a read followed by a mutating call and two arguments that refer to the same storage.

**First cleanup.** The expression lowerer contributes 70 layout findings, `PersistentArray.swift` 41 and `IRPrinter.swift` 40. Group the operator declarations with their small checked conversions. Expand the comparison cases in `IRBinaryOperator.swift`. Keep persistent storage separate from scheduling. Check solver convergence, shared target order, effect order and printed IR snapshots.

## RayoLLVM

**Scope.** Three top-level files, twelve function emission files, four runtime adapters, five signature files, four symbol files and four type files.

**Path through the module.** Object emission configures a target, declares functions, emits bodies, links runtime support and selects exports. Verification precedes optimization. Unsupported pointer sizes produce a typed LLVM error. Library exports use the module's definitions. Executables expose the runtime entry point.

### Fixed a crash on large symbol offsets

[Demangler.swift](../../Sources/RayoLLVM/Symbols/Demangler.swift) lines 134–173 used checked arithmetic to decode digits but could overflow while adding one or the prefix size. This internal decoder is exercised by the symbol tests. The audit did not establish a production caller for malformed external symbols.

The decoder now bounds the encoded number by the bytes available before the reference. Both adjustments fit. [MangledSymbolTests.swift](../../Tests/RayoLLVMTests/MangledSymbolTests.swift) line 228 exercises the two largest signed 64-bit offsets. The new test terminated the test process before the change. All 500 affected tests passed after it.

### Avoid a placeholder ABI decision

[SignatureLowering.swift](../../Sources/RayoLLVM/Signatures/SignatureLowering.swift) lines 86–90 accept a type but always return the same borrowed argument attributes. The constant false branch suggests support for a property the type system does not track. Express the current attributes directly and keep address retention separate. Verify emitted attributes for large borrowed, mutable and owned arguments, including C calls.

### Consolidate overlapping destination handling

[FunctionEmitter+Structures.swift](../../Sources/RayoLLVM/Functions/FunctionEmitter+Structures.swift) lines 13–36 and [FunctionEmitter+Arrays.swift](../../Sources/RayoLLVM/Functions/FunctionEmitter+Arrays.swift) lines 61–81 repeat the same choice of destination, scratch slot, copy and lifetime end. Calls returning through a slot handle a related case but may discard the result.

Share the temporary storage lifetime for aggregate construction. Keep tag writes and array indexing local to their builders. Verify both direct and overlapping destinations, including a payload that reads the old destination. Preserve the separate requirement to execute a call whose result is discarded.

### Document block ordering at the IR boundary

[FunctionEmitter.swift](../../Sources/RayoLLVM/Functions/FunctionEmitter.swift) lines 109–154 emit blocks in array order and record addresses as accesses begin. [FunctionEmitter+Calls.swift](../../Sources/RayoLLVM/Functions/FunctionEmitter+Calls.swift) line 82 assumes the address is already recorded. Control-flow dominance alone does not guarantee this physical order.

Check the ordering contract before adding a block reordering pass. Exercise a dominating access in a higher-numbered block with its use in a lower-numbered one. This is a maintenance risk. The audit found no failing source program from current lowering.

**First cleanup.** Start with `OperatorEmitter.swift` (89 layout findings), call emission (34) and signature lowering (31). Keep signed division and remainder boundaries under test in both build modes. Retain coverage of object verification, pointer size rejection, return slot reuse, inactive payload storage and runtime panics.

## Verification and limits

The affected-test selector picked all targets because the workflow changed. All 1,486 Swift tests passed locally. The five checker tests, 31 benchmark runner tests and 90 applicable script tests passed. Two platform-specific script tests were skipped. No performance workload ran. This audit does not establish behavior on every target architecture or prove aliasing and lifetime safety for every program.
