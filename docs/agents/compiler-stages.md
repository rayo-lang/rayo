# Compiler stages

`rayoc` compiles a file in stages, and each stage owns a kind of question about the program. A change goes in the stage that owns the question it decides, as the `code-style` skill says. `Package.swift` says which stage may use which, and [TOOLCHAIN.md](../../TOOLCHAIN.md#layout) what each module holds.

This page names each stage's kind of question, not each question. A new feature whose question fits a stage's kind leaves the page as it is; a change edits it only to add a stage, widen a stage's kind, or move a kind of question from one stage to another.

| Stage | Modules | Owns |
|---|---|---|
| Source and diagnostics | `RayoSource`, `RayoDiagnostics`, `RayoDiagnosticsMacros` | Positions in the source text and the file each lies in, and the errors the compiler can report. The stage that finds an error decides where it is reported. |
| Syntax | `RayoSyntax` | What the text says: its tokens and its syntax tree. It knows no names and no types, and reports text that doesn't read as a program. |
| Semantic checking | `RayoSema`, `RayoCheckedProgram` | What the program means: what names refer to, the types of expressions, what each expression does, which uses of a value move it out of its place, whether the kind of the local a place starts from lets code change the place, how each type lies in memory, and which functions a run reaches from `main`, whichever module declares them. It produces the checked program, which `RayoCheckedProgram` holds in a module apart from the checker: the types and functions every later stage speaks of, without the functions `main` doesn't reach. |
| Lowering | `RayoIR` | How the checked program runs as control flow, and where each access to a place and each local's life begins. It reports no errors. |
| Ownership | `RayoOwnership` | Whether each move, read, assignment and access is allowed, given what a function's paths leave in each place, and where each access and each local's life ends. Semantic checking says which uses are moves, and lowering where accesses begin; this stage says whether they are allowed. Of the uses a place's kind forbids, it refuses a move, and takes from semantic checking that no change is one. It produces the IR the emitter receives. |
| Emitting | `RayoLLVM`, `RayoRuntime`, `LLVM`, `CLLVM` | How the program becomes LLVM code, taking each type's layout from semantic checking, and the runtime it links. It reports no errors in the program. |
| Pipeline | `RayoCompiler`, `RayoStd`, `rayoc` | Which stages run, in what order, over the program and std's prelude, which it reads as `std/prelude.rayo` and reports as it reports the program, and what the output asks of a program, such as a `main`. The pipeline, not a stage, decides where the program's errors end the compile: every stage runs, skipping what an earlier one marked as failed, and the compile ends before printing or emitting. It also decides what `rayoc` reads, writes and prints. |

The driver, `rayo`, in `RayoDriver`, `RayoLLVMInstall` and `CLLVMInstall`, runs `rayoc` and links what it writes: it lies outside `rayoc`'s stages.
