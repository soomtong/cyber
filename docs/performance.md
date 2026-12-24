# Performance

How this version of Cyber runs code, and what to expect from it. It describes the bytecode VM of this fork, the only
backend. The performance page on cyberscript.dev describes an older, dynamically typed Cyber: the JIT, the inline
caches and the NaN-tagged values it mentions are not part of this version.

## How code runs

A script is compiled to bytecode in memory and then run by a register VM. The script is never compiled to machine
code.

- Static types. The compiler knows the type of every value, so an instruction such as an integer add has no type
  check. A function call holds the address of the function and a field access holds its byte offset. There is no name
  lookup at run time and nothing to cache.
- Untagged 8-byte slots. A register is one 8-byte stack slot that holds the plain bits of the value. A larger value
  takes several slots: a `str` takes three, a `?int` two.
- Calls without argument copies. The frames of the caller and the callee overlap. The result of `g(x)` in `f(g(x))` is
  written where `f` reads its argument.
- Inlining. The compiler puts the body of a small function in place of the call.
- Threaded dispatch. Every instruction ends with its own jump to the next one (computed goto).
- Trait methods are called through a vtable, and a function value through its address. Such a call is not inlined.
- Memory is reference counted. An object of up to 32 bytes comes from a pool. Larger ones come from mimalloc in the
  optimized command-line builds, except for WASM and MSVC builds.
- Fibers have their own stack, which starts at 512 bytes. A switch replaces the stack pointer and copies no frames.
- A generator keeps its frame on the heap. Each step copies the frame to the stack and back.
- Parts of the standard library, such as string search, are native code.

Some checks always run, also in release builds:

- Integer arithmetic panics on overflow, and an index out of bounds panics.
- Loops and calls check whether the host asked the script to stop.

## Measurements

The master branch after Cyber 0.5.16 on an Apple M4 with macOS, 2026-12-25. Time of the script body in milliseconds, the
fastest of 5 processes. The first number is the first run of the body in a process, which is what a short script gets.
The second is the fastest of 10 runs in that process, when a JIT has warmed up. Lower is better. A `-` means that the
language has no standard library for the task.

| Benchmark | Cyber | Python 3.15 | Lua 5.5 | LuaJIT, JIT off | LuaJIT | Node 26 |
| --- | --- | --- | --- | --- | --- | --- |
| `fib/fib` (recursive calls) | 9.37 / 9.36 | 44.6 / 44.5 | 22.5 / 22.1 | 13.8 / 13.8 | 3.47 / 3.14 | 4.50 / 4.28 |
| `for/for` (append and sum a million integers) | 9.88 / 8.72 | 30.8 / 30.8 | 7.90 / 7.16 | 9.18 / 9.12 | 2.08 / 1.95 | 13.2 / 7.07 |
| `heap/heap` (a binary heap) | 5.11 / 5.03 | 24.5 / 23.8 | 14.6 / 14.3 | 18.1 / 17.9 | 2.57 / 2.02 | 4.25 / 0.83 |
| `struct/particles` (a list of structs) | 3.80 / 3.78 | 13.0 / 13.0 | 6.46 / 6.46 | 9.66 / 9.66 | 0.64 / 0.54 | 1.87 / 0.33 |
| `float/nbody` (floating point) | 4.73 / 4.71 | 23.0 / 23.0 | 12.0 / 11.9 | 7.17 / 7.05 | 0.76 / 0.61 | 1.79 / 0.44 |
| `branch/collatz` (uneven branches) | 19.2 / 18.5 | 112.9 / 112.3 | 28.9 / 28.5 | 51.6 / 49.4 | 4.42 / 4.21 | 3.78 / 3.11 |
| `trait/shapes` (trait calls) | 5.61 / 5.42 | 10.1 / 9.74 | 6.85 / 6.54 | 4.39 / 3.93 | 1.39 / 1.35 | 1.96 / 0.39 |
| `call/closure` (closure calls) | 11.5 / 11.5 | 8.85 / 8.01 | 4.55 / 4.55 | 3.23 / 3.23 | 0.51 / 0.46 | 1.93 / 0.44 |
| `fiber/fiber` (100,000 generators) | 10.3 | 12.8 | 28.2 | 12.7 | 11.2 | 9.94 |
| `text/lines` (split and count lines) | 17.6 / 17.6 | 2.92 / 2.86 | 12.9 / 12.4 | 9.73 / 9.40 | 10.3 / 9.96 | 4.04 / 3.28 |
| `map/count` (count words in a map) | 36.4 / 35.5 | 13.0 / 12.9 | 13.2 / 12.9 | 11.3 / 10.8 | 10.9 / 10.2 | 19.5 / 15.5 |
| `sort/records` (sort with a comparison function) | 25.4 / 25.4 | 5.84 / 5.53 | 13.6 / 13.6 | 12.8 / 12.8 | 8.11 / 8.10 | 6.53 / 4.79 |
| `json/roundtrip` (decode and encode) | 34.3 / 34.0 | 4.01 / 3.86 | - | - | - | 1.51 / 1.19 |
| `regex/log` (match log lines) | 13.7 / 13.7 | 1.33 / 1.27 | - | - | - | 0.96 / 0.38 |
| `file/filter` (read, filter and write a file) | 9.82 / 9.06 | 2.52 / 2.26 | 6.90 / 6.77 | 6.65 / 5.83 | 6.17 / 5.45 | 2.83 / 1.70 |
| `string/build` (interpolate and join) | 12.2 / 11.7 | 5.51 / 5.39 | 14.3 / 10.9 | 8.56 / 5.75 | 8.28 / 5.45 | 3.83 / 1.77 |
| `string/append` (`+=` in a loop) | 32.5 / 32.1 | 1.85 / 1.83 | 40.9 / 32.8 | 53.5 / 52.6 | 35.9 / 35.0 | 1.05 / 0.19 |
| `string/index` (search in 32 MB) | 33.4 | 800.4 | 305.3 | 311.3 | 309.9 | 267.7 |
| `string/index_rare` (the same, for a rare byte) | 21.1 | 635.7 | 25.6 | 25.8 | 25.7 | 27.5 |

How to read it:

- In the first eight, which only compute, Cyber takes a third of the time of Python and 0.7 times the time of Lua and of
  LuaJIT without its JIT (the geometric mean). An engine with a JIT is faster: LuaJIT 5 to 5.5 times, and Node 2.3 times
  in the first run and 7 times once it is warm.
- In text, maps, sorting, JSON, regular expressions and files Cyber is slower than Python, from 2.2 times
  (`string/build`) to 10 times (`regex/log`). Python does this work in C. Much of the standard
  library of Cyber is written in Cyber, so it runs as bytecode.
- `string/append` copies the whole string at each `+=`. Collect the pieces in a list and `join` them, as `string/build`
  does. The release 0.5.16 takes about twice the time here on an arm64 Mac, because it uses a slower `memset`.
- `fib` gains from inlining, which unrolls the recursion by one level.
- `string/index` measures the native search, not the VM.
- Closure calls are a weak spot.

`print(1)` takes 5.6 ms from start to exit, compared to 10.9 ms for Python, 1.4 ms for Lua and 43 ms for Node.

To repeat the measurement, on a machine that is otherwise idle:

```sh
task bench:compare -- -runs=5
```

It runs the scripts of [`src/test/bench`](../src/test/bench), checks that every language prints the same result, and
prints the table above. The options are at the top of [`bench_compare.cy`](../src/tools/bench_compare.cy).

## What is next

A JIT compiler is planned but not started. The plan first improved the bytecode, which also helps programs that never
get hot. That part is done, and in the first eight benchmarks it took away 38% of the time of 0.5.16. Whether the JIT
follows is the next decision: [JIT plan](specs/2026-12-24-jit-plan.md) (in Korean).
