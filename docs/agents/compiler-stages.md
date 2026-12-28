# Compiler stages

Each stage of `rayoc` answers a distinct question about the program and reports the errors it finds. Later stages use that answer directly. `Package.swift` defines the dependencies between stages, and [TOOLCHAIN.md](../../TOOLCHAIN.md#layout) describes each module.

This page names each stage's kind of question, not each question. A new feature whose question fits a stage's kind leaves the page as it is; a change edits it only to add a stage, widen a stage's kind, or move a kind of question from one stage to another.

| Stage | Modules | Owns |
|---|---|---|
| Source and diagnostics | `RayoSource`, `RayoDiagnostics`, `RayoDiagnosticsMacros` | Positions in the source text and the file each lies in, and the errors the compiler can report. The stage that finds an error decides where it is reported. |
| Syntax | `RayoSyntax` | What the text says: its tokens and its syntax tree. It knows no names and no types, and reports text that doesn't read as a program. |
| Semantic checking | `RayoSema`, `RayoCheckedModule` | Resolve names across the module’s files, check types, determine how values are used and lay out types. The checked module keeps all declarations and the bodies that later stages can analyze. |
| Lowering | `RayoIR` | How the checked program runs as control flow, where each access to a place and each local's life begins, and where values are destroyed. It reports no errors. |
| Ownership | `RayoOwnership` | Whether each move, read, assignment and access is allowed, given what a function's paths leave in each place, where each access and each local's life ends, and what each destruction finds to destroy. Semantic checking says which uses are moves, and lowering where accesses begin; this stage says whether they are allowed. Of the uses a place's kind forbids, it refuses a move, and takes from semantic checking that no change is one. It produces the IR the emitter receives. |
| Emitting | `RayoLLVM`, `RayoRuntime`, `LLVM`, `CLLVM` | How the program becomes LLVM code, taking each type's layout from semantic checking, and the runtime it links. It reports no errors in the program. |
| Pipeline | `RayoCompiler`, `RayoStd`, `rayoc` | Parse the input files as one module and the bundled prelude as a separate dependency. Choose the product before checking. Lower and check all of the module’s own functions, with those of the prelude that they reach, then emit those reachable from the executable entry point or from all library functions. Report diagnostics before writing output. |

The driver, `rayo`, in `RayoDriver`, `RayoLLVMInstall` and `CLLVMInstall`, runs `rayoc` and links what it writes: it lies outside `rayoc`'s stages.
