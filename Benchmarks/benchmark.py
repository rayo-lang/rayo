"""Measure Compiler.run in a release build after the command line has been decoded.

    python3 Benchmarks/benchmark.py
    python3 Benchmarks/benchmark.py --save --code 'first pipeline measurement'
    python3 Benchmarks/benchmark.py --compare COMMIT
    python3 Benchmarks/benchmark.py --counter valgrind --sizes 50,100,200 --stops parse,check,compile-debug

Each stop includes the earlier stages it needs. Differences between stops estimate the cost of checking,
printing or emitting code. Only instruction counts determine regressions. Peak memory includes process startup.
"""

import argparse
import datetime
import hashlib
import json
import os
import platform
import re
import shutil
import statistics
import subprocess
import sys
import tempfile
import typing

BASELINES = os.path.join(os.path.dirname(os.path.abspath(__file__)), 'baselines')
DEFAULT_SIZES = '200,400,800,1600'
SCOPE = 'compiler.run-v1'
UNCOUNTED = "This machine didn't count the instructions rayoc retired, so nothing was compared with the baseline."

# The points rayoc stops at, each with the arguments that stop it there. A dump is written to /dev/null.
STOP_POINTS = [
    ('parse', ['--parse']),
    ('check', ['--check']),
    ('emit-checked', ['--emit=checked']),
    ('emit-ir', ['--emit=ir']),
    ('compile-debug', ['--debug', '-o', '{object}']),
    ('compile-release', ['--release', '-o', '{object}']),
]

# What each stage costs: the stop point after it, less the stop point before it. Every stop point past `--check` runs
# every check first, so each stage past checking is measured from `--check`.
STAGES = [
    ('checking', 'check', 'parse'),
    ('printing the checked program', 'emit-checked', 'check'),
    ('printing the IR', 'emit-ir', 'check'),
    ('debug emitting', 'compile-debug', 'check'),
    ('release emitting', 'compile-release', 'check'),
]

PROGRAM_DESCRIPTIONS = [
    'loops-M: a main of M copies of a block of two loops over an array of eight structs, each copy with names of its '
    'own: 16 M + 5 lines',
    'ref-let-loops-M: a main of M copies of a block that borrows a var with a ref let, which stays in scope to the end '
    'of main, and loops three times reading it: 7 M + 2 lines',
    'straight-line-N: a main of one block of N turns, each lending s to a call and storing in it a new value worked '
    'out from the result through a let of its own: 2 N + 6 lines',
    'if-sum-T: a main of one statement that sums T if expressions, the temporary of each + in use across the blocks '
    'of every if: 5 lines',
    'if-nest-D: a main that binds the value of D ifs, each the value of the first branch of the if around it: 5 lines',
    'when-nest-D: a main that binds the value of D whens, each the value of the first arm of the when around it: '
    '7 lines',
    'loop-nest-D: a main of D loops, each in the body of the loop around it, and each testing a let: 5 lines',
    'array-loop-nest-D: a main of D arrays and D loops, each in the body of the loop around it, and each changing '
    'the elements of an array of its own: D + 3 lines',
    'loop-call-nest-D: a main of D loops, each in the body of the loop around it, the innermost printing the result '
    'of D calls, each an argument of the call around it: 7 lines',
    'if-chain-M: a main of M ifs in a row, each testing a var and storing in it: M + 4 lines',
    'borrow-chain-M: a main that binds a ref let to a chain of M ifs, each in the else of the one before it, and each '
    'branch borrowing the same let: 5 lines',
    'if-arguments-M: a main that passes one call M arguments, each an if whose first branch consumes a let of its own: '
    'M + 7 lines',
    'live-borrows-M: a main of M lets, each borrowed by a ref let of its own, that prints every ref let at the end, so '
    'all the borrows are live at once: 3 M + 2 lines',
    'field-reads-N: a main that prints each of the N fields of one struct once: N + 5 lines',
    'branch-reads-N: a main that prints each of the N fields of one struct in an if of its own: N + 6 lines',
    'stored-fields-N: a main that stores a value in each of the N fields of one struct, then prints each: '
    '2 N + 6 lines',
    'element-fields-M: a main that stores a value in one field of each of M elements of an array, each a struct of M '
    'fields, then gives the array to a call: M + 9 lines',
    'branch-elements-M: a main that stores a struct of M fields in the first element of an array in each of M ifs, '
    'then prints each field of the element at an index that a let holds: 2 M + 12 lines',
    'element-reads-E: a main that stores a struct in each of E elements of an array, and after each store prints '
    'another of its E fields of the element at an index that a let holds: 2 E + 12 lines',
    'small-functions-M: a main that prints the result of a call to each of M functions, each summing in a loop: '
    '11 M + 2 lines',
    'call-chain-M: a main that lends a var to the first of M functions, each changing it and lending it on to the '
    'next, and the last changing it through a pointer: 4 M + 5 lines',
    'lent-returns-M: a main that calls a function of M vars, each lent to C and then returned by an if of its own: '
    '3 M + 7 lines',
    'nested-structs-N: an empty main and N structs in chains of 50, each but the first of a chain holding the one '
    'before it: N + 2 lines',
    'wide-deinit-N: a main that makes one struct, which has a deinit of its own and N fields, each of a type with a '
    'deinit: 9 lines',
    'moved-fields-N: a main that moves each of the N fields of one struct into a call of its own, each field of a type '
    'with a deinit: N + 9 lines',
    'branch-moves-N: a main that moves each of the N fields of one struct into a call in an if of its own, each field '
    'of a type with a deinit, so the end of main destroys each only if it still holds its value: N + 10 lines',
    'branch-takes-M: a main that M times gives a call one of two vars, as an if says, and then both vars new values: '
    '3 M + 11 lines',
    'destroyed-locals-M: a main of M lets, each holding a value with a deinit that an if of its own may consume, so '
    'the end of main destroys each one only if it still holds its value: 2 M + 7 lines',
    'assigned-values-M: a main of M ifs in a row, each giving another value to a var whose type has a deinit: '
    'M + 10 lines',
    'wide-values-M: a main that gives a struct like that of wide-deinit-M to the first of M functions, each handing it '
    'on to the next or destroying it: M + 9 lines',
    'wide-declaration-N: a main of one let that binds N names, each but the first to the negative of the name before '
    'it: 4 lines',
    'small-functions-30-files-M: the source of small-functions-M split across 30 files at function boundaries, for '
    'M >= 30',
    'failed-parameters-P: a function whose P parameters each fail to parse, which only the parse stop point measures: '
    '1 line',
]


class Program(typing.NamedTuple):
    """A module that a benchmark compiles: its name, the text of each of its files, and whether it parses."""
    name: str
    files: list
    parses: bool = True

    @property
    def stops(self):
        """The points the program is measured at. One that doesn't parse is there to measure how the parser recovers, so
        only `parse` measures it."""
        return [stop for stop, _ in STOP_POINTS] if self.parses else ['parse']

    @property
    def exit_status(self):
        """What rayoc exits with at each of those points."""
        return 0 if self.parses else 1


def loops(copies):
    """A `main` of `copies` copies of a block that fills an array of eight `Pair`s in one loop, and sums it in a second
    with an `if` and a `let` copy, each copy with names of its own."""
    blocks = []
    for n in range(copies):
        element = f'table{n}[j{n}]'
        blocks.append(f'''    var table{n}: [8 of Pair] = .init(repeating: Pair(a: 0, b: 0))
    var i{n}: UInt = 0
    while i{n} < table{n}.count {{
        table{n}[i{n}].a = seed + Int(i{n}) * 3
        table{n}[i{n}].b = table{n}[i{n}].a % 7
        i{n} += 1
    }}
    var total{n} = 0
    var j{n}: UInt = 0
    while j{n} < table{n}.count {{
        if {element}.a > 5 {{ total{n} += {element}.b }} else {{ total{n} -= 1 }}
        let snapshot{n} = copy {element}
        total{n} += snapshot{n}.a - snapshot{n}.b
        j{n} += 1
    }}
    print(total{n})''')
    return 'func main() {\n    let seed = 3\n' + '\n'.join(blocks) + '\n}\n\nstruct Pair(var a: Int, var b: Int)\n'


def ref_let_loops(copies):
    """A `main` of `copies` copies of a block that borrows a `var` with a `ref let`, which stays in scope to the end of
    `main`, and loops three times printing the borrowed value plus the count."""
    blocks = []
    for n in range(copies):
        blocks.append(f'''    var x{n} = {n}
    ref let r{n} = &x{n}
    var i{n} = 0
    while i{n} < 3 {{
        print(r{n} + i{n})
        i{n} += 1
    }}''')
    return 'func main() {\n' + '\n'.join(blocks) + '\n}\n'


def straight_line(turns):
    """A `main` of one block of `turns` turns, each lending `s` to a call and storing in it a new value worked out from
    the result through a `let` of its own."""
    lines = [f'    let x{n} = double(&s) + {n}\n    s = consume x{n}' for n in range(turns)]
    return ('func main() {\n    var s = 0\n' + '\n'.join(lines) + '\n    print(s)\n}\n\n'
            'func double(_ n: &Int) -> Int { n * 2 }\n')


def if_sum(terms):
    """A `main` of one statement that sums `terms` `if` expressions. The statement declares the temporary of each `+`
    before it works out any, so they are all in use at once, across the blocks that each `if` branches to."""
    total = ' + '.join(f'(if seed > {n} {{ {n} }} else {{ 1 }})' for n in range(terms))
    return f'func main() {{\n    let seed = 3\n    let total = {total}\n    print(total)\n}}\n'


def if_nest(depth):
    """A `main` that binds the value of `depth` `if`s, each the value of the first branch of the `if` around it."""
    nest = 'if seed > 0 { ' * depth + '0' + ' } else { 1 }' * depth
    return f'func main() {{\n    let seed = 3\n    let value = {nest}\n    print(value)\n}}\n'


def when_nest(depth):
    """A `main` that binds the value of `depth` `when`s, each the value of the first arm of the `when` around it."""
    nest = 'when turn { .left { ' * depth + '0' + ' } .right { 1 } }' * depth
    return (f'enum Turn {{ case left, right }}\n\n'
            f'func main() {{\n    let turn = Turn.left\n    let value = {nest}\n    print(value)\n}}\n')


def loop_nest(depth):
    """A `main` of `depth` loops, each in the body of the loop around it and each testing a `let`, the innermost
    printing."""
    nest = 'while go { ' * depth + 'print(seed)' + ' }' * depth
    return f'func main() {{\n    let seed = 3\n    let go = seed > 0\n    {nest}\n}}\n'


def array_loop_nest(depth):
    """A `main` of `depth` arrays and `depth` loops, each in the body of the loop around it and each changing the
    elements of an array of its own, so every loop's array is in use throughout the nest."""
    arrays = ''.join(f'    var a{n} = [1, 2]\n' for n in range(depth))
    nest = '; '.join(f'for e{n} in mutable a{n} {{ e{n} += 1' for n in range(depth)) + ' }' * depth
    return f'func main() {{\n{arrays}    {nest}\n}}\n'


def loop_call_nest(depth):
    """A `main` of `depth` loops, each in the body of the loop around it and each testing a `let`, the innermost
    printing the result of `depth` calls, each an argument of the call around it, so the temporaries of all the calls
    lie inside every loop."""
    calls = 'next(' * depth + 'seed' + ')' * depth
    nest = 'while go { ' * depth + f'print({calls})' + ' }' * depth
    return (f'func main() {{\n    let seed = 3\n    let go = seed > 0\n    {nest}\n}}\n\n'
            'func next(_ n: Int) -> Int { n + 1 }\n')


def if_chain(count):
    """A `main` of `count` `if`s in a row, each testing a `var` and storing in it, so each adds the same few blocks."""
    chain = ''.join(f'    if value == {n} {{ value = 0 }}\n' for n in range(count))
    return f'func main() {{\n    var value = 3\n{chain}    print(value)\n}}\n'


def borrow_chain(count):
    """A `main` that binds a `ref let` to a chain of `count` `if`s, each in the `else` of the one before it. Each branch
    borrows the same `let`, so the reference's value may depend on any of the borrows."""
    chain = ''.join(f'if seed == {n} {{ &seed }} else ' for n in range(count))
    return f'func main() {{\n    let seed = 3\n    ref let value = {chain}{{ &seed }}\n    print(value)\n}}\n'


def if_arguments(count):
    """A `main` that passes one call `count` arguments, each an `if` whose first branch consumes a `let` of its own. The
    call takes each value as it begins, so what every branch chose is in use across the blocks of all the later
    `if`s."""
    lets = ''.join(f'    let item{n} = Item(value: {n})\n' for n in range(count))
    arguments = ', '.join(f'if seed > {n} {{ consume item{n} }} else {{ Item(value: 0) }}' for n in range(count))
    parameters = ', '.join(f'_ item{n}: Item' for n in range(count))
    uses = '; '.join(f'_ = consume item{n}' for n in range(count))
    return (f'func main() {{\n    let seed = 3\n{lets}    take({arguments})\n}}\n\n'
            f'func take({parameters}) {{ {uses} }}\nstruct Item(var value: Int)\n')


def live_borrows(count):
    """A `main` of `count` `let`s, each borrowed by a `ref let` of its own, that prints every `ref let` at the end. So
    all the borrows are live at once, over places that lie apart."""
    lets = ''.join(f'    let item{n} = {n}\n    ref let borrow{n} = &item{n}\n' for n in range(count))
    reads = ''.join(f'    print(borrow{n})\n' for n in range(count))
    return f'func main() {{\n{lets}{reads}}}\n'


def record_fields(count):
    """The declarations of `count` fields that each hold an `Int`, and the arguments that give each its value."""
    fields = ', '.join(f'var field{n}: Int' for n in range(count))
    values = ', '.join(f'field{n}: {n}' for n in range(count))
    return fields, values


def field_reads(count):
    """A `main` that prints each of the `count` fields of one struct once, so later code reads ever more parts of one
    local the further back it is from the end."""
    fields, values = record_fields(count)
    reads = ''.join(f'    print(record.field{n})\n' for n in range(count))
    return f'func main() {{\n    let record = Record({values})\n{reads}}}\n\nstruct Record({fields})\n'


def branch_reads(count):
    """A `main` that prints each of the `count` fields of one struct in an `if` of its own, so the paths that join after
    each `if` differ in one of the many parts that later code reads."""
    fields, values = record_fields(count)
    reads = ''.join(f'    if seed > {n} {{ print(record.field{n}) }}\n' for n in range(count))
    return (f'func main() {{\n    let seed = 3\n    let record = Record({values})\n{reads}}}\n\n'
            f'struct Record({fields})\n')


def stored_fields(count):
    """A `main` that stores a value in each of the `count` fields of one struct, then prints each, so every store
    replaces one of the many parts that later code reads."""
    fields, values = record_fields(count)
    stores = ''.join(f'    record.field{n} = {n}\n' for n in range(count))
    reads = ''.join(f'    print(record.field{n})\n' for n in range(count))
    return (f'func main() {{\n    var record = Record({values})\n    print(record.field0)\n{stores}{reads}}}\n\n'
            f'struct Record({fields})\n')


def element_fields(count):
    """A `main` that stores a value in one field of each of the `count` elements of an array of structs of `count`
    fields, then gives the array to a call, so every store leaves the other fields of its element to a later read."""
    fields, values = record_fields(count)
    stores = ''.join(f'    records[{n}].field0 = {n}\n' for n in range(count))
    records = f'[{count} of Record]'
    return (f'func main() {{\n    var records: {records} = .init(repeating: Record({values}))\n{stores}'
            f'    show(records)\n}}\n\nfunc show(_ records: &{records}) {{\n    print(records[0].field0)\n}}\n'
            f'struct Record({fields})\n')


def indexed_records(count, length, statements):
    """A `main` that runs `statements` with `records`, an array of `length` structs of `count` fields, and the lets
    `seed` and `index`. `make` makes another such struct."""
    fields, values = record_fields(count)
    return (f'func main() {{\n    let seed = 3\n    let index: UInt = 1\n'
            f'    var records: [{length} of Record] = .init(repeating: make(seed))\n'
            f'    print(records[0].field0)\n{statements}}}\n\n'
            f'func make(_ seed: Int) -> Record {{\n    print(seed)\n    return Record({values})\n}}\n'
            f'struct Record({fields})\n')


def branch_elements(count):
    """A `main` that stores a struct in an array's first element in each of `count` ifs, then prints each of the
    `count` fields of the element at an index that a `let` holds, so every store replaces one element of an array whose
    many parts later code reads in any element."""
    stores = ''.join(f'    if seed > {n} {{ records[0] = make(seed) }}\n' for n in range(count))
    reads = ''.join(f'    print(records[index].field{n})\n' for n in range(count))
    return indexed_records(count, 2, stores + reads)


def element_reads(count):
    """A `main` that stores a struct in each of the `count` elements of an array, and after each store prints another
    of its `count` fields of the element at an index that a `let` holds, so later code reads different parts of each
    element. Checking it takes time that grows with the square of `count`."""
    return indexed_records(count, count, ''.join(
        f'    records[{n}] = make(seed)\n    print(records[index].field{n})\n' for n in range(count)))


def small_functions(count):
    """A `main` that prints the result of a call to each of `count` functions, each of which sums in a loop, so each
    function adds the same small body."""
    return small_function_files(count, 1)[0]


def small_function_files(count, files):
    """Put main first and spread whole functions evenly across the module in declaration order."""
    calls = ''.join(f'    print(sum{n}(3))\n' for n in range(count))
    bodies = [f'''
func sum{n}(_ count: Int) -> Int {{
    var total = 0
    var i = 0
    while i < count {{
        total += i
        i += 1
    }}
    return total
}}
''' for n in range(count)]
    parts = [''.join(bodies[i * count // files:(i + 1) * count // files]) for i in range(files)]
    parts[0] = f'func main() {{\n{calls}}}\n' + parts[0]
    return parts


def call_chain(count):
    """A `main` that lends a `var` to the first of `count` functions. Each changes it and lends it on to the next, and
    the last changes it through a pointer to it, so what the last one does bears on every call."""
    links = ''.join(f'''
func link{n}(_ place: mutable &Int) {{
    place += 1
    link{n + 1}(mutable place)
}}''' for n in range(count - 1))
    return f'''func main() {{
    var place = 3
    link0(mutable place)
    print(place)
}}{links}
func link{count - 1}(_ place: mutable &Int) {{
    let pointer = unsafe ptr(to: mutable place)
    unsafe {{ pointer.pointee += 1 }}
}}
'''


def lent_returns(count):
    """A `main` that prints the result of a function of `count` `var`s, each lent to a C function, which may keep its
    address until the function returns, and then returned by an `if` of its own. So as many slots as there are returns
    live until the function returns, whichever return it takes."""
    lent = ''.join(f'''    var v{n} = seed + {n}
    unsafe keep(ptr(to: mutable v{n}))
    if v{n} > 9 {{ return v{n} }}
''' for n in range(count))
    return f'''extern(c) func keep(_ p: *Int)
func main() {{
    print(first(1))
}}
func first(_ seed: Int) -> Int {{
{lent}    return seed
}}
'''


def nested_structs(count):
    """An empty `main` and `count` structs in chains of 50, each but the first of a chain holding the one before it, so
    the chains stay within how deep the compiler lets structs hold one another."""
    structs = ''.join(f'struct S{n}(var held: S{n - 1})\n' if n % 50 else f'struct S{n}(var value: Int)\n'
                      for n in range(count))
    return f'func main() {{}}\n\n{structs}'


# A type whose values have something to destroy.
TORCH = 'struct Torch(let id: Int) {\n    deinit { print(id) }\n}\n'


def torch_fields(count):
    """The declarations of `count` fields that each hold a `Torch`, and the arguments that give each its value."""
    fields = ', '.join(f'var torch{n}: Torch' for n in range(count))
    values = ', '.join(f'torch{n}: Torch(id: {n})' for n in range(count))
    return fields, values


def wide_deinit(count):
    """A `main` that makes one struct of `count` fields and destroys it. The struct has a `deinit`, which destroys each
    field as it ends, and so does the type of the fields."""
    fields, values = torch_fields(count)
    return (f'func main() {{\n    _ = Rack({values})\n}}\n'
            f'struct Rack({fields}) {{\n    deinit {{ print(torch0.id) }}\n}}\n{TORCH}')


def moved_fields(count):
    """A `main` that moves each of the `count` fields of one struct into a call of its own, so ever more of the struct
    has moved out. The type of the fields has a `deinit`."""
    fields, values = torch_fields(count)
    moves = ''.join(f'    take(consume rack.torch{n})\n' for n in range(count))
    return (f'func main() {{\n    let rack = Rack({values})\n{moves}}}\n\n'
            f'func take(_ torch: Torch) {{ consume torch }}\nstruct Rack({fields})\n{TORCH}')


def branch_moves(count):
    """A `main` that moves each of the `count` fields of one struct into a call in an `if` of its own. The type of the
    fields has a `deinit`, so the end of `main` destroys each field only if it still holds its value."""
    fields, values = torch_fields(count)
    moves = ''.join(f'    if seed > {n} {{ take(consume rack.torch{n}) }}\n' for n in range(count))
    return (f'func main() {{\n    let seed = 3\n    let rack = Rack({values})\n{moves}}}\n\n'
            f'func take(_ torch: Torch) {{ consume torch }}\nstruct Rack({fields})\n{TORCH}')


def branch_takes(count):
    """A `main` that `count` times gives a call one of two `var`s, as an `if` says, and then both of them new values. So
    each turn moves and stores through a reference that only its own call uses, beside those of all the others."""
    turns = ''.join(f'    take(if seed > {n} {{ consume first }} else {{ consume second }})\n'
                    f'    first = Torch(id: {n})\n    second = Torch(id: {n})\n' for n in range(count))
    return (f'func main() {{\n    let seed = 3\n    var first = Torch(id: 1)\n    var second = Torch(id: 2)\n{turns}'
            f'    print(first.id + second.id)\n}}\n\nfunc take(_ torch: Torch) {{ consume torch }}\n{TORCH}')


def destroyed_locals(count):
    """A `main` of `count` `let`s, each holding a value with a `deinit` that an `if` of its own may consume. All of them
    are in scope at the end of `main`, which destroys each only if it still holds its value."""
    turns = ''.join(f'    let torch{n} = Torch(id: seed)\n    if seed > {n} {{ consume torch{n} }}\n'
                    for n in range(count))
    return f'func main() {{\n    let seed = 3\n{turns}}}\n\n{TORCH}'


def assigned_values(count):
    """A `main` of `count` `if`s in a row, each giving another value to a `var` whose type has a `deinit`, so each
    destroys the value it replaces."""
    turns = ''.join(f'    if seed > {n} {{ torch = Torch(id: {n}) }}\n' for n in range(count))
    return (f'func main() {{\n    let seed = 3\n    var torch = Torch(id: 0)\n    print(torch.id)\n'
            f'{turns}    print(torch.id)\n}}\n\n{TORCH}')


def wide_values(count):
    """A `main` that gives a struct of `count` fields to the first of `count` functions. Each hands it on to the next or
    destroys it, so as many functions destroy one wide type. The struct and the type of its fields each have a
    `deinit`."""
    fields, values = torch_fields(count)
    links = ''.join(f'func hand{n}(_ rack: Rack) {{ if rack.torch{n}.id > 0 {{ hand{n + 1}(consume rack) }} }}\n'
                    for n in range(count - 1))
    return f'''func main() {{
    hand0(Rack({values}))
}}
{links}func hand{count - 1}(_ rack: Rack) {{ consume rack }}
struct Rack({fields}) {{
    deinit {{ print(torch0.id) }}
}}
{TORCH}'''


def wide_declaration(count):
    """A `main` of one `let` that binds `count` names, each but the first to the negative of the name before it, and
    prints the last."""
    negatives = ''.join(f', item{n} = -item{n - 1}' for n in range(1, count))
    return f'func main() {{\n    let item0 = 1{negatives}\n    print(item{count - 1})\n}}\n'


def failed_parameters(count):
    """A function whose `count` parameters each fail to parse, so the parser recovers `count` times in one list."""
    return f"func main({', '.join(['1'] * count)}) {{}}\n"


def programs(sizes):
    """Each program a benchmark compiles at each of `sizes`, in order of size within each kind. A straight line has five
    turns for each copy of a loop, chains of structs five structs, and a struct whose fields are read, stored, moved
    out or destroyed one after another five fields, since a turn, a struct and a field are far smaller than a copy, and
    so is a name that a wide declaration binds. A list has 25 failed parameters for each copy, since recovering from one
    costs so little. A sum, a nest and a chain of borrows have a level for every two copies, which keeps them within how
    deep the compiler lets code nest at the default sizes, so a nest of loops and calls has a loop and a call for every
    four, and a nest of `when`s, each with an arm in it, has a `when`. A nest over arrays has a loop, and a run
    of reads of an array's elements an element, for every eight copies, since checking either takes time that grows
    with the square of its length."""
    made = [(f'loops-{size}', loops(size)) for size in sizes]
    made += [(f'ref-let-loops-{size}', ref_let_loops(size)) for size in sizes]
    made += [(f'straight-line-{5 * size}', straight_line(5 * size)) for size in sizes]
    made += [(f'if-sum-{size // 2}', if_sum(size // 2)) for size in sizes if size >= 2]
    made += [(f'if-nest-{size // 2}', if_nest(size // 2)) for size in sizes if size >= 2]
    made += [(f'when-nest-{size // 4}', when_nest(size // 4)) for size in sizes if size >= 4]
    made += [(f'loop-nest-{size // 2}', loop_nest(size // 2)) for size in sizes if size >= 2]
    made += [(f'array-loop-nest-{size // 8}', array_loop_nest(size // 8)) for size in sizes if size >= 8]
    made += [(f'loop-call-nest-{size // 4}', loop_call_nest(size // 4)) for size in sizes if size >= 4]
    made += [(f'if-chain-{size}', if_chain(size)) for size in sizes]
    made += [(f'borrow-chain-{size // 2}', borrow_chain(size // 2)) for size in sizes if size >= 2]
    made += [(f'if-arguments-{size}', if_arguments(size)) for size in sizes]
    made += [(f'live-borrows-{size}', live_borrows(size)) for size in sizes]
    made += [(f'field-reads-{5 * size}', field_reads(5 * size)) for size in sizes]
    made += [(f'branch-reads-{size}', branch_reads(size)) for size in sizes]
    made += [(f'stored-fields-{5 * size}', stored_fields(5 * size)) for size in sizes]
    made += [(f'element-fields-{size}', element_fields(size)) for size in sizes]
    made += [(f'branch-elements-{size}', branch_elements(size)) for size in sizes]
    made += [(f'element-reads-{size // 8}', element_reads(size // 8)) for size in sizes if size >= 8]
    made += [(f'small-functions-{size}', small_functions(size)) for size in sizes]
    made += [(f'call-chain-{size}', call_chain(size)) for size in sizes]
    made += [(f'lent-returns-{size}', lent_returns(size)) for size in sizes]
    made += [(f'nested-structs-{5 * size}', nested_structs(5 * size)) for size in sizes]
    made += [(f'wide-deinit-{5 * size}', wide_deinit(5 * size)) for size in sizes]
    made += [(f'moved-fields-{5 * size}', moved_fields(5 * size)) for size in sizes]
    made += [(f'branch-moves-{size}', branch_moves(size)) for size in sizes]
    made += [(f'branch-takes-{size}', branch_takes(size)) for size in sizes]
    made += [(f'destroyed-locals-{size}', destroyed_locals(size)) for size in sizes]
    made += [(f'assigned-values-{size}', assigned_values(size)) for size in sizes]
    made += [(f'wide-values-{size}', wide_values(size)) for size in sizes]
    made += [(f'wide-declaration-{5 * size}', wide_declaration(5 * size)) for size in sizes]
    modules = [Program(name, [source]) for name, source in made]
    modules += [Program(f'small-functions-30-files-{size}', small_function_files(size, 30))
                for size in sizes if size >= 30]
    modules += [Program(f'failed-parameters-{25 * size}', [failed_parameters(25 * size)], parses=False)
                for size in sizes]
    return modules


def counted(instructions):
    # A process can't run without retiring instructions, so a count of none, which a virtual machine may give, means
    # the system didn't count them.
    return instructions or None


def pipeline_measures(output):
    """Read the counters reported around Compiler.run, ignoring other diagnostics."""
    found = re.findall(r'^rayoc-pipeline (\d+) (\d+)$', output, re.MULTILINE)
    if len(found) != 1:
        raise ValueError('Expected one pipeline measurement from the benchmark build of rayoc')
    instructions, peak = map(int, found[0])
    return {'instructions': counted(instructions), 'peak_memory_bytes': peak}


def cachegrind_instructions(output):
    """The instructions that Cachegrind's output file gives in its summary."""
    found = re.search(r'^summary:\s+(\d+)', output, re.MULTILINE)
    if not found:
        raise ValueError("Cachegrind's output gives no summary")
    return int(found.group(1))


def read(path):
    with open(path, encoding='utf-8') as f:
        return f.read()


def system_measures(command, directory, env=None, exit_status=0):
    """Collect the pipeline report before rayoc writes any dump to standard output. The command must exit with
    `exit_status`."""
    result = subprocess.run(command, stdout=subprocess.DEVNULL, stderr=subprocess.PIPE, cwd=directory, env=env,
                            text=True, errors='replace')
    if result.returncode != exit_status:
        raise RuntimeError(f"'{' '.join(command)}' exited with {result.returncode}, not {exit_status}: "
                           f'{result.stderr}')
    return pipeline_measures(result.stderr)


def cachegrind_run(command, counts):
    """The command line that runs `command` under Cachegrind, writing its counts to `counts`, and its environment."""
    # Cachegrind with its cache and branch simulations off only counts instructions, the cheapest of Valgrind's
    # tools that does.
    wrapped = [shutil.which('valgrind') or 'valgrind', '--tool=cachegrind', '--instr-at-start=no',
               '--cache-sim=no', '--branch-sim=no',
               f'--cachegrind-out-file={counts}', *command]
    # Hold the stack layout and Swift's hash seed steady between runs.
    return wrapped, {'SWIFT_DETERMINISTIC_HASHING': '1'}


def valgrind_measures(command, directory, exit_status=0):
    """The measures of `command` on Linux, which must exit with `exit_status`: the instructions Cachegrind counts, and
    the peak memory of a run outside Valgrind, which adds memory of its own."""
    counts = os.path.join(directory, 'cachegrind.out')
    wrapped, environment = cachegrind_run(command, counts)
    system_measures(wrapped, directory, env=environment, exit_status=exit_status)
    instructions = cachegrind_instructions(read(counts))
    if not instructions:
        raise ValueError('No pipeline instructions recorded. Check the Cachegrind version and headers.')

    # Measure memory without Valgrind's own.
    return {**system_measures(command, directory, exit_status=exit_status), 'instructions': instructions}


class InstructionCounter(typing.NamedTuple):
    """A way to count rayoc's instructions, with the runs and the threshold that suit how much its count varies."""
    measure: typing.Callable
    runs: int
    threshold: float
    method: str


COUNTERS = {
    'system': InstructionCounter(system_measures, runs=3, threshold=5.0,
                                 method='Instructions cover Compiler.run. '
                                        'Peak memory covers the process through that call.'),
    'valgrind': InstructionCounter(valgrind_measures, runs=1, threshold=1.0,
                                   method='Cachegrind counts instructions inside Compiler.run. A native run supplies '
                                          'process peak memory.'),
}


def median_measures(runs):
    """The median of each measure over `runs`, or None for a measure some run lacks."""
    def median(key):
        values = [run[key] for run in runs]
        return None if None in values else statistics.median(values)
    return {key: median(key) for key in ('instructions', 'peak_memory_bytes')}


def scratch_directory():
    """A temporary directory in `/tmp`, whose path has one length whatever the system's temporary directory is."""
    # rayoc's arguments are paths in it, and their length moves rayoc's stack and its count by up to 0.13%.
    return tempfile.TemporaryDirectory(dir='/tmp')


def copied_rayoc(rayoc, directory):
    """A copy of `rayoc` in `directory`, whose path, and the executable's own, have one length wherever it was built."""
    copied = os.path.join(directory, 'rayoc')
    shutil.copy2(rayoc, copied)
    return copied


def workload_id(files, arguments):
    """Identify the ordered sources and operation independently of temporary file paths."""
    inputs = json.dumps([files, arguments], separators=(',', ':')).encode('utf-8')
    return hashlib.sha256(inputs).hexdigest()


def measure_all(rayoc, sources, options):
    """The median measures of each benchmark over `sources` that `options` selects, over its runs of `rayoc` each,
    with its counter, printing each as it is measured."""
    measure_once = COUNTERS[options.counter].measure
    results = {}
    with scratch_directory() as directory:
        rayoc = copied_rayoc(rayoc, directory)
        for program in sources:
            # Submit all inputs together so the compiler checks one module per measurement.
            paths = []
            for index, source in enumerate(program.files):
                path = os.path.join(directory, f'{program.name}-{index}.rayo')
                with open(path, 'w', encoding='utf-8') as f:
                    f.write(source)
                paths.append(path)

            for stop, arguments in STOP_POINTS:
                name = f'{stop}/{program.name}'
                if stop not in options.stops or stop not in program.stops:
                    continue
                if options.filter and options.filter not in name:
                    continue
                filled = [argument.format(object=os.path.join(directory, 'out.o')) for argument in arguments]
                measured = [measure_once([rayoc, *filled, *paths], directory, exit_status=program.exit_status)
                            for _ in range(options.runs)]
                results[name] = median_measures(measured)
                results[name]['workload'] = workload_id(program.files, arguments)
                print(row(name, results[name]), flush=True)
    return results


def stage_costs(results, program):
    """The instructions each stage takes over `program`, as the difference between the stop points around it, for each
    stage whose stop points both have a count."""
    costs = {}
    for stage, after, before in STAGES:
        later = results.get(f'{after}/{program}', {}).get('instructions')
        earlier = results.get(f'{before}/{program}', {}).get('instructions')
        if later is not None and earlier is not None:
            costs[stage] = later - earlier
    return costs


def regressions(baseline, current, threshold):
    """A line for each benchmark in both runs whose instructions rose more than `threshold` percent over the
    baseline's. Peak memory varies between runs of one rayoc, so it is never compared."""
    found = []
    for name in sorted(set(baseline) & set(current)):
        if baseline[name].get('workload') != current[name].get('workload'):
            continue
        old, new = baseline[name].get('instructions'), current[name].get('instructions')
        # Compared in whole counts, since a rise to exactly the threshold may come out a hair past it as a ratio.
        if old and new is not None and (new - old) * 100 > old * threshold:
            found.append(f'{name}: instructions rose {(new - old) * 100 / old:.1f}%, past {threshold:.1f}%')
    return found


def shown(measures):
    """`measures` as people read them: instructions in millions, and peak memory in mebibytes."""
    instructions = measures['instructions']
    return ('-' if instructions is None else f'{instructions / 1e6:,.0f} M',
            f"{measures['peak_memory_bytes'] / 2**20:,.1f} MiB")


def row(name, measures):
    instructions, memory = shown(measures)
    return f'{name:<36} {instructions:>14} {memory:>12}'


def described(baseline):
    """The baseline as a comparison names it: its commit, what the code there is, and when and where it was measured."""
    return (f"the baseline {baseline['commit']} ({baseline['code']}), measured {baseline['date']} on "
            f"{baseline['machine']['processor']}")


def change(old, new):
    """The change from `old` to `new` as a signed percentage, to the hundredth that Valgrind's count is exact to, or
    `-` where either is missing."""
    return '-' if not old or new is None else f'{(new - old) * 100 / old:+.2f}%'


def summary(results, measured, baseline=None, found=(), counter='system'):
    """A Markdown report of `results`, the measures of `measured` taken with `counter`, with each change from
    `baseline` and each measure in `found` that rose past the threshold over it, if there is a baseline."""
    uncounted = all(measures['instructions'] is None for measures in results.values())
    lines = [f'### Benchmarks of {measured}', '', COUNTERS[counter].method, '']
    if baseline is None:
        lines += ['| Benchmark | Instructions | Peak memory |', '| --- | ---: | ---: |']
        lines += [f"| {name} | {' | '.join(shown(measures))} |" for name, measures in results.items()]
    else:
        lines += [f'Compared with {described(baseline)}.', '',
                  '| Benchmark | Instructions | Change | Peak memory | Change |',
                  '| --- | ---: | ---: | ---: | ---: |']
        for name, measures in results.items():
            old = baseline['results'].get(name, {})
            if old and old.get('workload') != measures.get('workload'):
                name += ' (input changed)'
                old = {}
            instructions, memory = shown(measures)
            lines.append(f"| {name} | {instructions} | {change(old.get('instructions'), measures['instructions'])} | "
                         f"{memory} | {change(old.get('peak_memory_bytes'), measures['peak_memory_bytes'])} |")
        if found:
            lines += ['', 'These rose past the threshold:', '', *(f'- {line}' for line in found)]
        elif not uncounted:
            lines += ['', 'Nothing rose past the threshold.']
    if uncounted:
        lines += ['', UNCOUNTED]
    return '\n'.join(lines) + '\n'


def git(package, *arguments):
    return subprocess.run(['git', *arguments], cwd=package, capture_output=True, text=True, check=True).stdout.strip()


def commit_name(package):
    """The short name of the commit `package` is at, with `-dirty` where its tracked files differ from it."""
    commit = git(package, 'rev-parse', '--short=8', 'HEAD')
    return commit + '-dirty' if git(package, 'status', '--porcelain', '--untracked-files=no') else commit


def machine(counter):
    """The machine and toolchain the measures were taken on, since measures from two machines don't compare."""
    if sys.platform == 'darwin':
        processor = subprocess.run(['sysctl', '-n', 'machdep.cpu.brand_string'], capture_output=True, text=True)
        name = processor.stdout.strip()
    else:
        with open('/proc/cpuinfo', encoding='utf-8') as f:
            name = next((line.split(':', 1)[1].strip() for line in f if line.startswith('model name')), 'unknown')
    swift = subprocess.run(['swift', '--version'], capture_output=True, text=True).stdout.splitlines()
    found = {'processor': name, 'cores': os.cpu_count(), 'system': platform.platform(),
             'swift': swift[0] if swift else 'unknown'}
    if counter == 'valgrind':
        found['valgrind'] = subprocess.run(['valgrind', '--version'], capture_output=True, text=True).stdout.strip()
    return found


def built_rayoc(package):
    """Keep the instrumented executable separate from normal release builds."""
    counters = os.path.abspath(os.path.join(package, 'Benchmarks', 'Counters'))
    build = ['swift', 'build', '--scratch-path', '.build/benchmarks', '-c', 'release',
             '-Xswiftc', '-DRAYO_BENCHMARK', '-Xswiftc', '-I', '-Xswiftc', counters]
    subprocess.run([*build, '--product', 'rayoc'], cwd=package, check=True)
    directory = subprocess.run([*build, '--show-bin-path'], cwd=package, check=True,
                               capture_output=True, text=True).stdout.strip()
    return os.path.join(directory, 'rayoc')


def stop_points(text):
    """The stop points `text` names, separated by commas, in the order rayoc reaches them."""
    named = text.split(',')
    unknown = [stop for stop in named if stop not in dict(STOP_POINTS)]
    if unknown:
        raise argparse.ArgumentTypeError(f"rayoc has no stop point {', '.join(unknown)}")
    return [stop for stop, _ in STOP_POINTS if stop in named]


def arguments_parser():
    parser = argparse.ArgumentParser(prog='benchmark.py')
    parser.add_argument('--package', default=os.path.dirname(os.path.dirname(os.path.abspath(__file__))),
                        help="the checkout of the compiler's package to build and measure, whose counters must report "
                             'what this script reads; this one unless named')
    parser.add_argument('--filter', help='measure only the benchmarks whose names hold this text, such as check/')
    parser.add_argument('--stops', type=stop_points, default=[stop for stop, _ in STOP_POINTS],
                        help='the stop points to measure, separated by commas, such as check,compile-debug; all '
                             'unless named')
    parser.add_argument('--sizes', default=DEFAULT_SIZES,
                        help='the copies of a loop each program is made with, separated by commas')
    parser.add_argument('--counter', choices=COUNTERS, default='system',
                        help="count pipeline instructions with the system or Cachegrind on Linux")
    parser.add_argument('--runs', type=int, help="the runs to take the median of; the counter's unless named")
    parser.add_argument('--save', action='store_true', help="save the results as the baseline of the package's commit")
    parser.add_argument('--code', help='what the code at the commit is, which a saved baseline and a summary record')
    parser.add_argument('--compare', metavar='COMMIT', help='compare with the baseline of this commit')
    parser.add_argument('--threshold', type=float,
                        help="the percentage rise in instructions a comparison fails past; the counter's unless named")
    parser.add_argument('--summary', metavar='FILE', help='add a Markdown report of the results to this file')
    return parser


def parse_arguments(arguments):
    """The options `arguments` give, with the counter's runs and threshold where they name none."""
    options = arguments_parser().parse_args(arguments)
    counter = COUNTERS[options.counter]
    if options.runs is None:
        options.runs = counter.runs
    if options.threshold is None:
        options.threshold = counter.threshold
    return options


def main(arguments):
    options = parse_arguments(arguments)
    if options.save and not options.code:
        print('benchmark.py: --save needs --code, to say what the code at the commit is', file=sys.stderr)
        return 2
    if options.counter == 'valgrind' and not shutil.which('valgrind'):
        print('benchmark.py: --counter valgrind needs valgrind on the path', file=sys.stderr)
        return 2
    baseline = None
    if options.compare:
        # Read before measuring, so a missing baseline fails at once rather than after every run.
        with open(os.path.join(BASELINES, options.compare + '.json'), encoding='utf-8') as f:
            baseline = json.load(f)
        # Baselines saved before Valgrind could count were counted by the system.
        counted_with = baseline.get('counter', 'system')
        if counted_with != options.counter:
            print(f'benchmark.py: the baseline {options.compare} counted instructions with the {counted_with} '
                  f'counter, and this run uses the {options.counter} counter', file=sys.stderr)
            return 2

        if baseline.get('scope') != SCOPE:
            print(f'benchmark.py: {options.compare} is not a compatible pipeline baseline. '
                  'Use --save to measure a new one.', file=sys.stderr)
            return 2

    name = commit_name(options.package)
    rayoc = built_rayoc(options.package)
    sources = programs([int(size) for size in options.sizes.split(',')])
    results = measure_all(rayoc, sources, options)
    if not results:
        print('benchmark.py: no benchmarks matched the requested filters', file=sys.stderr)
        return 2

    for program in sources:
        costs = stage_costs(results, program.name)
        if costs:
            print(f'{program.name}: ' + ', '.join(f'{stage} {cost / 1e6:,.0f} M' for stage, cost in costs.items()))

    if options.save:
        saved = {
            'commit': name, 'scope': SCOPE, 'code': options.code, 'machine': machine(options.counter),
            'build': 'release rayoc with RAYO_BENCHMARK', 'counter': options.counter,
            'measured': f'Median of {options.runs} runs of each benchmark, with no warm-up run. '
                        f'{COUNTERS[options.counter].method}',
            'programs': PROGRAM_DESCRIPTIONS,
            'date': datetime.datetime.now(datetime.timezone.utc).isoformat(timespec='seconds'),
            'results': results,
        }
        os.makedirs(BASELINES, exist_ok=True)
        with open(os.path.join(BASELINES, name + '.json'), 'w', encoding='utf-8') as f:
            json.dump(saved, f, indent=2, sort_keys=True)
        print(f'Saved the baseline {name}')

    found = []
    if baseline:
        found = regressions(baseline['results'], results, options.threshold)
        print(f'Compared with {described(baseline)}:', *(found or ['nothing rose past the threshold']), sep='\n')
    if all(measures['instructions'] is None for measures in results.values()):
        # GitHub Actions shows a line that starts so as a warning on the run.
        print(('::warning::' if os.environ.get('GITHUB_ACTIONS') == 'true' else 'warning: ') + UNCOUNTED)
    if options.summary:
        measured = f'rayoc at {name}' + (f' ({options.code})' if options.code else '')
        with open(options.summary, 'a', encoding='utf-8') as f:
            f.write(summary(results, measured, baseline, found, options.counter))
    return 1 if found else 0


if __name__ == '__main__':
    sys.exit(main(sys.argv[1:]))
