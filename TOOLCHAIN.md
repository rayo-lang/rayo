# Toolchain

The Rayo toolchain is a Swift package at the root of this repository. It builds two executables: `rayo`, the driver, and `rayoc`, the reference compiler.

- **SwiftPM only.** No Xcode project files, and no Apple-only frameworks: the compiler reaches the C library through `Glibc`, `Musl`, `Darwin` or `CRT`.
- **Swift 6.4, and macOS 27 or later**, whose standard library has the spans and the unique-ownership types the `modern-swift` rules call for. Linux and Windows need no particular release.
- **Three direct package dependencies** support the toolchain. Both commands parse arguments with `swift-argument-parser`. The diagnostic macros use `swift-syntax`. On Windows, the driver uses `swift-subprocess` to run the compiler, clang and the compiled program, and it brings in `swift-system`. On macOS and Linux, the driver starts them through the C library, since `swift-subprocess` would have a program act on a signal that `rayo` was started to ignore, as by `nohup`.
- **CI tests on Linux and Windows**: on Linux in the `swift:6.4-noble` container, and on Windows on x64 and arm64, each built natively, with Swift 6.4 and the build of LLVM that LLVM publishes for it. CI's macOS job is turned off, since GitHub often has no runner for it, so each change is [tested on a Mac](docs/agents/pull-requests.md#merging) before it merges. Code must pass on all four. On Linux, CI also builds `rayo` and `rayoc` in release, and runs each version's proof program with them, in debug and in release builds. A pull request runs only the test targets that its changes reach through the manifest's dependencies, and a push to `main` runs them all.
- **CI installs the toolchain on Linux and Windows**, as [Build it](#build-it) says, and has that toolchain alone build and run a proof program, with no other LLVM to find.
- **LLVM is the backend.** `rayoc` builds each program's module through LLVM's C API and has LLVM write the object code. It never writes LLVM IR as text, and the only such text it reads is the program runtime's.

## Build it

The install script builds `rayo` and `rayoc` in release and installs them as one toolchain, which runs on a machine with no LLVM of its own. Run it from the clone with Python 3.9 or later, then put the `bin` it names on your search path:

```sh
python3 scripts/install_toolchain.py
export PATH="$HOME/.rayo/bin:$PATH"
```

On Windows, in PowerShell:

```powershell
python scripts/install_toolchain.py
$env:Path = "$env:USERPROFILE\.rayo\bin;$env:Path"
```

The script fetches the LLVM that `llvm-release.json` pins, checks each download against its pinned SHA-256, and builds against it. It installs into `toolchains/<version>` of its home, `~/.rayo`, where `<version>` is what `VERSION` says. `$RAYO_HOME` moves the home, and `--prefix <dir>` moves it to `<dir>`, ahead of `$RAYO_HOME`. Installing a version again replaces its folder. The script unpacks LLVM and builds in the clone's `.build`, and `--build-folder <dir>` moves both to `<dir>`.

- **The toolchain's `bin`** holds `rayo`, `rayoc`, LLVM's `clang` and the host's LLD. On macOS it also holds a `clang.cfg` that names the SDK `xcrun --show-sdk-path` names, since LLVM's clang links against an SDK only when it's told one.
- **LLVM's library** is in the `lib` beside that `bin`, with its other names and the libraries it needs. On Windows, `LLVM-C.dll` is in the `bin`.
- **The home's `bin`** runs that toolchain's `rayo` and `rayoc`: through symbolic links on Linux and macOS, and on Windows through batch files that pass their arguments on and end with the same exit code. The command interpreter that runs a batch file reads `&`, `|`, `<`, `>` and `^` in its arguments again, so quote an argument that holds one.

The script builds in a scratch path of its own, `.build/install`, and keeps the LLVM it fetched in `.build/llvm` for the next install. To build from the clone without installing, as the tests do, install LLVM 23 as [LLVM](#llvm) says, and run `swift build`.

## Use it

`rayo` is the command you run. It checks a program, builds it into an executable beside it, or builds and runs it:

```sh
rayo check program.rayo
rayo build program.rayo
rayo run program.rayo
```

A file without a `main` function is a library. `rayo check` checks it as it checks a program, but `rayo build` and `rayo run` refuse it with E0201, since an executable starts at `main`.

## Test it

```sh
swift test
```

A change often reaches only a few of the test targets, so a script can run just those. It finds what your branch changed since it left `origin/main`, along with what you haven't committed yet. It then runs each test target that depends on a changed module, directly or through others, as the package manifest says. A change to a file the tests read outside every module, such as the manifest, CI's workflow or a proof program, runs every test. A change no test reads only builds them. CI picks a pull request's tests the same way. Name another base with `--base`, and pass `swift test` its own arguments after `--`:

```sh
python3 scripts/run_affected_tests.py
python3 scripts/run_affected_tests.py --base impl-parser -- --parallel
```

Some tests compare what checking or lowering makes of a program with a snapshot: a file kept in a `Snapshots` directory beside the test, which holds the checked program or the Rayo IR as text. A test whose text differs fails with a diff. When a change means to change the text, run the tests with `RAYO_UPDATE_SNAPSHOTS=1` to rewrite the snapshots, and review their diff as part of the change:

```sh
RAYO_UPDATE_SNAPSHOTS=1 swift test
```

Only the directories that `scripts/check_imports.py` allows may import LLVM's C module, `CLLVM`, or the syntax tree's, `RayoSyntax`. It allows `RayoSyntax` to the checker, the pipeline and the tests that parse source, so nothing after semantic checking sees syntax. No file may re-export either. A target can import any module the build has made, even one it doesn't depend on, so the manifest can't enforce this. The script reads every Swift file's imports instead, and names each import that breaks a rule. CI runs it on every change to code, and you can run it from anywhere:

```sh
python3 scripts/check_imports.py
```

## Benchmark it

The benchmark runner builds a release `rayoc` with counters around `Compiler.run`. The count of instructions starts after argument parsing and ends before the CLI prints its output. It includes reading the source files, creating the compiler thread and producing the requested result. Peak memory covers the whole process up to that point.

Run benchmarks on demand from the repository root. CI runs the benchmark script’s unit tests only.

```sh
python3 Benchmarks/benchmark.py
python3 Benchmarks/benchmark.py --filter check/
```

Each benchmark runs `rayoc` to one stop point over one program, and is named `stop/program-size`, such as `check/loops-800`. `parse` runs `rayoc --parse`, which parses the input files and prints nothing. `check` runs `rayoc --check`, which runs every check and prints nothing. `emit-checked` and `emit-ir` print the checked program or the IR, and `compile-debug` and `compile-release` compile to object code. Checking costs the difference from `parse`, and what a stop point does past checking the difference from `check`, which the script prints as each stage's cost.

- `loops-M` is a `main` of M copies of a block of two loops over an array of eight structs, each copy with names of its own: 16 M + 5 lines.
- `ref-let-loops-M` is a `main` of M copies of a block that borrows a `var` with a `ref let`, which stays in scope to the end, and loops three times reading it: 7 M + 2 lines.
- `straight-line-N` is a `main` of one block of N turns, each lending a `var` to a call and storing in it a value worked out from the result through a `let` of its own: 2 N + 6 lines.
- `if-sum-T` is a `main` of one statement that sums T `if` expressions, so the temporary of each `+` is in use across the blocks of every `if`: 5 lines.
- `if-nest-D` is a `main` that binds the value of D `if`s, each the value of the first branch of the `if` around it: 5 lines.
- `loop-nest-D` is a `main` of D loops, each in the body of the loop around it, and each testing a `let`: 5 lines.
- `array-loop-nest-D` is a `main` of D arrays and D loops, each in the body of the loop around it, and each changing the elements of an array of its own: D + 3 lines. Every loop's array is in use throughout the nest.
- `loop-call-nest-D` is a `main` of D loops, each in the body of the loop around it, the innermost printing the result of D calls, each an argument of the call around it: 7 lines.
- `if-chain-M` is a `main` of M `if`s in a row, each testing a `var` and storing in it, so each adds the same few blocks: M + 4 lines.
- `borrow-chain-M` is a `main` that binds a `ref let` to a chain of M `if`s, each in the `else` of the one before it, and each branch borrowing the same `let`: 5 lines.
- `if-arguments-M` is a `main` that passes one call M arguments, each an `if` whose first branch consumes a `let` of its own: M + 7 lines. The call takes each value as it begins, so what every branch chose is in use across the blocks of all the later `if`s.
- `small-functions-M` is a `main` that prints the result of a call to each of M functions, each summing in a loop, so each adds the same small body: 11 M + 2 lines.
- `nested-structs-N` is an empty `main` and N structs in chains of 50, each but the first of a chain holding the one before it: N + 2 lines.
- `small-functions-30-files-M` splits the source of `small-functions-M` across 30 files at function boundaries. One invocation checks all files together. This workload runs for sizes of at least 30.
- `failed-parameters-P` is a function whose P parameters each fail to parse, so the parser recovers P times in one list: 1 line. Only `parse` measures it, since that recovery is what it is for.

The default sizes are 200, 400, 800 and 1600. Each size sets M. Straight lines and nested structs use N = 5M, and failed parameters use P = 25M. What nests is smaller, to stay within the 1,000 levels that `rayoc` lets code nest: sums use T = M / 2, nested `if`s and loops use D = M / 2, and loops nested around calls use D = M / 4. A chain of borrows has half the size's `if`s, and loops nested over arrays use D = M / 8. A size too small to give one of these a level leaves it out. Use `--sizes` to change them and `--stops` to select operations.

The system counter takes the median of three runs. On macOS it reads process instruction counts. On Linux it uses a hardware counter inherited by the compiler thread.

On Linux, `--counter valgrind` uses Cachegrind with instrumentation enabled only during compilation. Install Valgrind with its Cachegrind headers. The runner measures peak memory separately outside Valgrind. The example uses smaller workloads because instrumentation takes longer.

```sh
python3 Benchmarks/benchmark.py --counter valgrind --sizes 50,100,200 --stops parse,check,compile-debug
```

To compare two revisions, use the same idle machine, power settings, Swift and LLVM versions, counter, workload sizes and stop points. Run `--save` on the base revision to store a local baseline in `Benchmarks/baselines`. Then switch to the revision under test in the same checkout and replace `COMMIT` with the commit name the first run printed.

```sh
python3 Benchmarks/benchmark.py --save --code 'first pipeline measurement'
python3 Benchmarks/benchmark.py --compare COMMIT
```

The runner rejects older baselines that include startup and argument parsing. It reports a regression when instructions rise by more than 5% with the system counter or 1% with Cachegrind. Use `--threshold` to change that percentage. Peak memory is informational.

The runner compares only workloads with identical source files in the same order and the same compiler arguments.

## How rayo and rayoc work together

`rayo check`, `rayo build` and `rayo run` have `rayoc` check or compile the program, in a process of its own, and `rayo build` and `rayo run` link the object code `rayoc` writes with clang and LLD. `rayo` runs the `rayoc` beside it, or the one the `RAYOC` environment variable names.

`rayo` runs the `clang` and the host's LLD (`ld64.lld`, `ld.lld` or `lld-link`, with `.exe` on Windows) that are beside it, so a toolchain that bundles them runs its own. Each tool that isn't beside it, as with a `rayo` run from its build directory, runs from the LLVM `rayo` was built against ([LLVM](#llvm)). A tool the link needs that is in neither place stops it, and the error names each place it looked. On macOS and Linux, a `rayo` reached through a symbolic link looks beside the file the link names, so a link to a toolchain's `rayo` runs that toolchain's `rayoc`, clang and LLD.

`rayoc` compiles one or more files as a single module. Declarations can refer to each other in any file order. `--module-name games` sets the name used in dumps and object symbols. The default is `main`. The name is an identifier, as Rayo code writes one, other than `std`.

Use `rayoc --library --module-name games -o games.o player.rayo score.rayo` to produce a library object. A library can declare an ordinary function named `main` with parameters and a result. All its functions are available to callers. Only executable builds add the runtime entry point and discard functions unreachable from `main`, once they pass every check.

`--library` also applies to checks and dumps. Without it, those commands accept a missing `main` and check its entry point signature when present.

| Command line | Does |
| --- | --- |
| `rayoc --parse [--] <file> ...` | Parses each file and reports syntax errors, checking nothing and writing no file |
| `rayoc --check [--] <file> ...` | Checks the module and writes no file |
| `rayoc --emit=checked [--] <file> ...` | Checks the module and prints its resolved declarations and bodies as text |
| `rayoc --emit=ir [--] <file> ...` | Checks the module and prints its Rayo IR as text, for a person to read |
| `rayoc [--debug \| --release] -o <object file> [--] <file> ...` | Writes a host object file. The defaults are executable output and release mode. Executable output requires `main`. An object file that is also one of the source files, however its path is spelled, is an error |

`--` ends the options, so the file after it may be named like one; `rayo` always passes it. A program with only warnings compiles.

`rayoc` exits with 0 when it checked, printed or compiled the file, 1 when the module has errors or compilation fails, and 2 when the arguments name no compile. It writes the program's errors and warnings, each followed by a `note:` line for each place it labels, or why it stopped, to its standard error, and `rayo` passes on what it writes there as it is.

## LLVM

`rayoc` builds against one major release of LLVM, 23, and links its shared library. On Windows it links `LLVM-C`, which holds the C API, since MSVC can't build LLVM as one library. `rayo` links programs with that release's clang and LLD, and links no LLVM library itself.

The install script fetches all three itself, from the places `llvm-release.json` pins. clang and LLD come from LLVM's release archive. On Windows the archive holds LLVM-C too, with its headers. On Linux and macOS, LLVM's archives hold LLVM only as static libraries, so the script takes LLVM's shared library and its headers from [Julia's build of it](https://github.com/JuliaBinaryWrappers/libLLVM_jll.jl), of the same release.

To build from the clone without installing, install all three before you build:

| Platform | Install |
| --- | --- |
| macOS | `brew install llvm@23 lld@23` |
| Ubuntu or Debian | `llvm-23-dev clang-23 lld-23`, from [apt.llvm.org](https://apt.llvm.org) or the distribution |
| Windows x64 | The archive `clang+llvm-23.x.y-x86_64-pc-windows-msvc.tar.xz`, from [LLVM's releases](https://github.com/llvm/llvm-project/releases) |
| Windows arm64 | The archive `clang+llvm-23.x.y-aarch64-pc-windows-msvc.tar.xz`, from [LLVM's releases](https://github.com/llvm/llvm-project/releases) |

On Windows, install Swift 6.4 as [swift.org](https://www.swift.org/install/windows/) says, with the Visual Studio Build Tools and the Windows SDK it requires. clang links each program against Visual Studio's C runtime, and `--linker=platform` runs its `link.exe`. On arm64 Windows, install Swift's arm64 toolchain, and keep the component `Microsoft.VisualStudio.Component.VC.Tools.ARM64` that swift.org's Visual Studio command adds: it holds the C runtime and the `link.exe` that clang links arm64 programs with.

LLVM's installer for Windows holds no headers, so only the archive will do. It holds one directory, named as the archive is, with `include`, `lib` and `bin` in it. Windows' own `tar` takes many minutes over it, and 7-Zip is much faster, decompressing the archive in one pass and unpacking it in a second. The 7-Zip installer doesn't put it on the search path, so the commands run it from where it installs. Install 7-Zip, unpack the archive in a directory with a few gigabytes free, and move its directory to where LLVM is to stay, such as `C:\llvm`. These unpack the x64 archive; on arm64 Windows, name `aarch64` where they name `x86_64`:

```powershell
winget install 7zip.7zip
$sevenZip = "$env:ProgramFiles\7-Zip\7z.exe"
& $sevenZip x clang+llvm-23.x.y-x86_64-pc-windows-msvc.tar.xz
& $sevenZip x clang+llvm-23.x.y-x86_64-pc-windows-msvc.tar -oC:\
Remove-Item clang+llvm-23.x.y-x86_64-pc-windows-msvc.tar
Move-Item C:\clang+llvm-23.x.y-x86_64-pc-windows-msvc C:\llvm
```

`Package.swift` looks for LLVM nowhere on Windows, so set `LLVM_PREFIX` to that directory, and put its `bin` on the search path, where `rayoc` loads `LLVM-C.dll` from. These set them for the shell you are in:

```powershell
$env:LLVM_PREFIX = "C:\llvm"
$env:Path = "$env:LLVM_PREFIX\bin;$env:Path"
```

And these set them for every shell you open after. `$env:Path` holds the machine's search path as well as your own, so they add to your own alone, which keeps the machine's out of it:

```powershell
[Environment]::SetEnvironmentVariable("LLVM_PREFIX", "C:\llvm", "User")
$userPath = [Environment]::GetEnvironmentVariable("Path", "User")
[Environment]::SetEnvironmentVariable("Path", "C:\llvm\bin;$userPath", "User")
```

A new shell's search path puts the machine's ahead of your own. So where the machine's holds another LLVM's `bin`, such as the `C:\Program Files\LLVM\bin` that LLVM's installer can add, `rayoc` loads that LLVM's `LLVM-C.dll`, and fails to start or crashes. Remove that LLVM from the machine's search path, or put `C:\llvm\bin` at its front, from a shell run as administrator:

```powershell
$machinePath = [Environment]::GetEnvironmentVariable("Path", "Machine")
[Environment]::SetEnvironmentVariable("Path", "C:\llvm\bin;$machinePath", "Machine")
```

These commands, like the ones for your own search path, write it back with each `%VARIABLE%` in it replaced by the variable's value today. Where the search path holds an entry you want to keep following its variable, edit it in the Environment Variables dialog of System Properties instead.

On macOS and Linux, `Package.swift` looks for LLVM 23 where apt and Homebrew install it: under `/usr/lib/llvm-23`, and under `opt/llvm@23` and `opt/llvm` in Homebrew's prefix, `/opt/homebrew` or `/usr/local`. It takes the first of them whose `llvm/Config/llvm-config.h` names major version 23, and builds against its headers and libraries. Where LLVM 23 is installed anywhere else, set `LLVM_PREFIX` to the directory that holds its `include` and `lib`.

Where no clang or LLD is beside it, `rayo` runs the `clang` in that LLVM's `bin`, and the LLD 23 that its build found. The build looks for LLD 23 in that LLVM's prefix, then in `/usr/lib/llvm-23`, where apt installs it, and then in `opt/lld@23` and `opt/lld` in Homebrew's prefix. On Windows it looks only in LLVM's prefix, whose archive holds LLD. Where LLD 23 is installed anywhere else, set `LLD_PREFIX` to the directory that holds its `bin`. Both paths are fixed when `rayo` is built, so the clang and LLD on the search path don't matter. A missing clang or LLD is an error when a program is linked, not when `rayo` is built.

SwiftPM caches what `Package.swift` found, so it doesn't look again when the LLVM install changes. After installing, moving or upgrading LLVM, run `swift package purge-cache`, which clears that cache, and build again.

Homebrew's `libLLVM` names `opt/llvm` as the place it's loaded from, even when it was installed as `llvm@23`. So once `brew upgrade` takes Homebrew's `llvm` past release 23, a `rayoc` built against it stops loading. Install `llvm@23`, run `swift package purge-cache`, and build again. Where `Package.swift` finds only another release, it stops and says which.

`rayoc` looks for LLVM's shared library first in a folder beside its own: on Linux and macOS in the `lib` beside the `bin` that holds it, and on Windows in the folder that holds `rayoc.exe`. So a toolchain's folder that carries its own copy of the library runs on a machine whose LLVM is elsewhere, or missing. Failing that, Linux and macOS look in the `lib` of the LLVM `rayoc` was built against, and Windows along the search path. On macOS the `lib` beside `rayoc` serves only a library that names `@rpath` as the place it's loaded from, as Julia's build does, so a `rayoc` built against Homebrew's loads it from Homebrew's prefix alone.

On macOS the linker warns that `libLLVM` was built for a newer macOS than `rayoc` is. Homebrew builds its bottles per macOS release, and installs the one for the machine's own, so the warning is harmless on that machine.

The major release lives in two places: `llvmMajorVersion` in `Package.swift`, and `LLVM_MAJOR_VERSION` in `.github/workflows/ci.yml`. The exact release, and each package the install script and CI's Windows jobs fetch for it with its SHA-256, live in `llvm-release.json`. A move to a new release changes all three, with any changes the C API and the program runtime's LLVM IR need.

Optimisation follows the build mode: a debug build runs no LLVM passes and generates code at `-O0`, and a release build runs LLVM's `-O2` pipeline and generates code at `-O2`.

## Program runtime

The program runtime is the code every Rayo program links besides its own: the C entry point, and the function a program calls to report a panic. A program prints through std's prelude, which is Rayo, and which `rayoc` checks with the program, compiling only the functions `main` reaches, so `--emit=ir` shows no other. An error or a panic in the prelude names it `std/prelude.rayo`. The runtime will be written in Rayo too, once `rayoc` can compile it. Until then it is LLVM IR written by hand, in the `.ll` files of `Sources/RayoRuntime`, in the syntax of the LLVM release `rayoc` builds against.

`rayoc` embeds those files in its own binary. For each program it parses them into the program's LLVM context, links them into the program's module, and then verifies and compiles the whole. So the runtime is part of every program's object code, and nothing is left to find when the program is linked or run.

Most of the runtime is the same everywhere. What it needs from the platform's C runtime is to ready a run and to write to standard error. That part is in `host-posix.ll` for macOS and Linux and in `host-windows.ll` for Windows, and `rayoc` links in the one for its platform.

## Symbols

Every Rayo function is emitted under a mangled symbol that names it apart from every other function, and `rayoc` reads each symbol back into the function's qualified name. [symbols.md](docs/toolchain/symbols.md) gives the scheme.

## Linking

clang drives every link, so the platform's C startup files, C library and system library paths are the ones it would use for a C program. Which linker it runs is a choice of `rayo build` and `rayo run`:

| Option | Linker |
| --- | --- |
| `--linker=lld`, the default | LLD: `ld64.lld` for Mach-O on macOS, `ld.lld` for ELF on Linux, and `lld-link` for COFF on Windows |
| `--linker=platform` | The platform's own: the `ld` that `xcrun --find ld` names on macOS, or `/usr/bin/ld` where it names none; `/usr/bin/ld` on Linux; and on Windows the `link.exe` of the Visual Studio that clang links the C runtime from |

LLD is the default because it is the same linker, from the same LLVM, on every machine. The platform's linker is there for when a platform's own tools are required. Neither is taken from the search path.

## Layout

Each row says what a module or test target holds, and changes only when one is added, removed or given another role.

| Path | Holds |
| --- | --- |
| `Sources/RayoSource` | Positions and spans in a source file |
| `Sources/RayoDiagnostics` | Diagnostics, and the macros that build the table of diagnostic codes |
| `Sources/RayoDiagnosticsMacros` | Those macros' implementation |
| `Sources/RayoSyntax` | The parsing of source text into a syntax tree |
| `Sources/RayoCheckedModule` | The resolved declarations and typed bodies of a module |
| `Sources/RayoSema` | The semantic checking of a syntax tree, which gives the checked program |
| `Sources/RayoIR` | Rayo IR, and the lowering of a checked program to it |
| `Sources/RayoOwnership` | The ownership checks over Rayo IR |
| `Sources/CLLVM` | The module map that imports LLVM's C API into Swift |
| `Sources/LLVM` | The Swift binding of LLVM's C API |
| `Sources/RayoStd` | std's Rayo source, its prelude, which `rayoc` embeds and checks with every program |
| `Sources/RayoRuntime` | The program runtime, as LLVM IR files that `rayoc` embeds |
| `Sources/RayoLLVM` | The compiling of Rayo IR to object code through LLVM |
| `Sources/RayoCompiler` | The compiler entry point, invocation options and final result |
| `Sources/RayoCompiler/Execution` | File access and the worker thread that runs the compiler |
| `Sources/RayoCompiler/Pipeline` | How each command combines stages, carries diagnostics and accepts or rejects the result |
| `Sources/RayoCompiler/Stages` | Parsing, semantic checking, lowering, ownership checking and object code generation |
| `Sources/RayoCompiler/CompilerOutput.swift` | How accepted results become printed dumps or files |
| `Sources/RayoCLI` | The build modes, help requests and argument checks that `rayo` and `rayoc` share |
| `Sources/rayoc` | The compiler's executable |
| `Sources/CLLVMInstall` | The LLVM install that `Package.swift` found, as C constants |
| `Sources/RayoLLVMInstall` | That install, as Swift, whose clang and LLD link programs where none are beside `rayo` |
| `Sources/RayoDriver` | What each `rayo` command does |
| `Sources/rayo` | The driver's executable |
| `Tests/RayoSourceTests` | Tests of source positions |
| `Tests/RayoDiagnosticsTests` | Tests of diagnostics and the table of codes the macros build |
| `Tests/RayoDiagnosticsMacrosTests` | Tests of the macros' implementation |
| `Tests/RayoSyntaxTests` | Tests of parsing |
| `Tests/RayoSyntaxTestSupport` | Parses Swift string fixtures for syntax, semantic checking and lowering tests |
| `Tests/RayoSemaTests` | Tests of semantic checking |
| `Tests/RayoCompilerTests` | Tests of `rayoc`'s command line and pipeline, and of errors in source programs that more than one stage takes part in |
| `Tests/RayoDriverTests` | Tests of the `rayo` commands, and of what whole programs print and how they end when built and run |
| `Tests/ToolStandIn` | Stand-ins for the tools `rayo` runs, for the driver tests |
| `Tests/tool-stand-in` | The executable a stand-in runs as |
| `Tests/LLVMTests` | Tests of the LLVM binding |
| `Tests/RayoIRTests` | Tests of Rayo IR and lowering |
| `Tests/RayoOwnershipTests` | Tests of the ownership checks |
| `Tests/RayoLLVMTests` | Tests of the code Rayo IR compiles to |
| `Tests/SnapshotTesting` | Snapshot testing for other test targets: comparing a test's text with a file kept beside it |
| `Tests/RayoLLVMTestSupport` | C stand-ins for the runtime's functions, the C functions the LLVM tests' prelude prints through, and the calls that catch a panic in the code a test runs |
| `Tests/RayoSemaTestSupport` | The stand-in and empty preludes that checking's and lowering's tests see in place of std's |
| `Tests/RayoLoweringTestSupport` | The lowering of a test's source to Rayo IR, which the tests of lowering, of the ownership checks and of the emitter start from, and the prelude the LLVM tests' programs print through |

### Where a test goes

A test goes at the lowest level that can see what it checks. There it runs no more of the toolchain than what it checks needs, so it is quick, and a failure points at the code that is wrong.

A feature is often tested at more than one level, and each test checks what its level adds. An emitter test of a loop checks the code that the loop's IR compiles to. A driver test of a loop checks that its source, taken through every stage, makes a program that prints what it should.

Each kind of test has its target, and nearly every test of a target is given the same kind of input:

- **What one stage makes of its input** goes in that stage's target, which calls the stage's own interface.
    - `RayoSyntaxTests` gives the lexer and the parser source text, and reads the tokens, the syntax tree and the syntax errors.
    - `RayoSemaTests` gives parsing and checking source text, and reads the errors and warnings. It compares the checked program of a source that checks with a snapshot.
    - `RayoIRTests` gives lowering source text that checks, and compares the IR with a snapshot.
    - `RayoOwnershipTests` gives the ownership checks source text, which it parses, checks and lowers first. It reads the errors they report, at their places in the source, and the IR they give with each access and local ended, as text. It also gives the IR of source text to the dataflow analysis that the checks build on.
    - `RayoLLVMTests` gives the emitter the IR of source text, taken through checking, lowering and the ownership checks, and reads the LLVM module and the object code it makes.
- **What emitted code does when it runs** goes in `RayoLLVMTests` too. A test gives the emitter the IR of source text, as the stages before it give it, and runs the code in the test's own process. Its program sees a prelude whose prints call C functions of the test's own. It reads what the code printed and the panic that ended it, in a debug and in a release build where the two could differ. The tests of operators are the exception: each writes one operator on the parameters of a function and calls that function, since a release build folds an operator whose operands a program writes.
- **An error that more than one stage takes part in** goes in `RayoCompilerTests`, which gives source text to `rayoc --check` in the test's own process and reads the errors. How one stage's error bears on what the others report is one, such as an error of checking that keeps the ownership checks from running. An error that one stage alone decides goes in that stage's target, an ownership error in `RayoOwnershipTests`.
- **What a program prints, and how it ends, when built and run** goes in `RayoDriverTests`. A test gives source text to `rayo run`, which compiles it with the built `rayoc` and links it with the installed clang and LLD. It reads the program's output, its exit code and its panic, in a debug and in a release build where the two could differ.
- **What `rayo` and `rayoc` themselves do** goes in the target of each. `RayoCompilerTests` holds `rayoc`'s options, its exit codes, what it prints and the files it writes, and gives the compiler the files it reads. `RayoDriverTests` holds the same for `rayo`, and puts a stand-in in place of `rayoc`, clang or a linker where a test decides what that tool does.
