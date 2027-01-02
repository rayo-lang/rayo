# Benchmarks

`benchmark.py` measures what `rayoc` costs as programs grow: the instructions it retires, and its peak memory. It is kept for Rayo 1.0, when optimization starts, and no change before then needs it. CI runs only the script's own tests. From 1.0 on, run it from the root of the repository when a change may affect a cost:

```sh
python3 Benchmarks/benchmark.py
python3 Benchmarks/benchmark.py --filter check/
```

## What it measures

The script builds a release `rayoc` with counters around `Compiler.run`. The count of instructions starts after argument parsing and ends before the CLI prints its output. It includes reading the source files, creating the compiler thread and producing the requested result. Peak memory covers the whole process up to that point.

Each benchmark runs `rayoc` to one stop point over one generated program, and is named `stop/program-size`, such as `check/loops-800`:

- `parse` runs `rayoc --parse`, which parses the input files and prints nothing.
- `check` runs `rayoc --check`, which runs every check and prints nothing.
- `emit-checked` and `emit-ir` print the checked program or the IR.
- `compile-debug` and `compile-release` compile to object code.

Checking costs the difference from `parse`, and what a stop point does past checking the difference from `check`. The script prints each of these as the stage's cost.

`PROGRAM_DESCRIPTIONS`, in [`benchmark.py`](benchmark.py), describes each program, so a new program is described there. `--stops` picks the stop points, and `--help` lists the other options.

`--sizes` sets how large the programs are, and is 200, 400, 800 and 1600 by default. The number in a program's name is its own size, which may be a multiple or a part of that. Code that is quick to check takes more, and code that nests takes less, to stay within the 1,000 levels that `rayoc` allows. The function `programs` in the script sets each. Where a size leaves a nest no level at all, the script leaves the program out.

## Counters

The system counter takes the median of three runs. On macOS it reads the process's instruction count, and on Linux a hardware counter that the compiler thread inherits.

On Linux, `--counter valgrind` uses Cachegrind instead, which counts only during compilation. Install Valgrind with its Cachegrind headers. Peak memory is measured in a run of its own, outside Valgrind. A run takes longer this way, so the example uses smaller programs:

```sh
python3 Benchmarks/benchmark.py --counter valgrind --sizes 50,100,200 --stops parse,check,compile-debug
```

## Compare two revisions

Compare two revisions on the same idle machine, with the same power settings, Swift, LLVM, counter, sizes and stop points. Run `--save` on the base revision, which stores a baseline in `Benchmarks/baselines`. Then switch the same checkout to the revision under test, and replace `COMMIT` with the commit that the first run printed:

```sh
python3 Benchmarks/benchmark.py --save --code 'first pipeline measurement'
python3 Benchmarks/benchmark.py --compare COMMIT
```

The script reports a regression where instructions rise by more than 5% with the system counter, or by more than 1% with Cachegrind. `--threshold` changes that percentage. It reports peak memory without judging it.

Only programs with the same source files in the same order, and the same compiler arguments, are compared. A baseline from before the script left out startup and argument parsing is refused.
