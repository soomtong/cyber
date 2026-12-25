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
| `fib/fib` (recursive calls) | 8.82 / 8.82 | 43.7 / 43.7 | 21.1 / 21.1 | 13.4 / 13.4 | 3.18 / 3.11 | 4.43 / 4.17 |
| `for/for` (append and sum a million integers) | 9.51 / 8.39 | 30.6 / 30.6 | 7.53 / 7.11 | 8.84 / 8.84 | 2.02 / 1.92 | 13.1 / 6.78 |
| `heap/heap` (a binary heap) | 4.76 / 4.76 | 24.2 / 23.5 | 14.2 / 14.1 | 17.7 / 17.6 | 2.43 / 1.93 | 4.23 / 0.75 |
| `struct/particles` (a list of structs) | 3.42 / 3.33 | 13.0 / 12.9 | 5.83 / 5.83 | 9.03 / 8.98 | 0.62 / 0.51 | 1.83 / 0.32 |
| `float/nbody` (floating point) | 4.47 / 4.47 | 23.2 / 23.0 | 11.5 / 11.3 | 6.82 / 6.82 | 0.73 / 0.56 | 1.77 / 0.41 |
| `branch/collatz` (uneven branches) | 18.8 / 18.5 | 111.7 / 110.6 | 27.9 / 27.9 | 48.2 / 48.2 | 4.20 / 3.94 | 3.75 / 3.01 |
| `trait/shapes` (trait calls) | 5.44 / 5.44 | 9.78 / 9.75 | 6.45 / 6.45 | 4.31 / 4.01 | 1.29 / 1.29 | 1.95 / 0.38 |
| `call/closure` (closure calls) | 4.82 / 4.82 | 9.03 / 8.10 | 4.40 / 4.40 | 3.02 / 3.02 | 0.49 / 0.43 | 1.93 / 0.43 |
| `fiber/fiber` (100,000 generators) | 9.83 | 12.5 | 28.2 | 12.8 | 10.8 | 9.83 |
| `text/lines` (split and count lines) | 9.23 / 9.23 | 2.91 / 2.80 | 12.6 / 12.4 | 9.39 / 9.29 | 9.65 / 9.65 | 3.89 / 3.07 |
| `map/count` (count words in a map) | 28.4 / 27.6 | 13.1 / 12.7 | 13.0 / 12.9 | 11.3 / 10.4 | 10.9 / 10.4 | 19.0 / 14.2 |
| `sort/records` (sort with a comparison function) | 12.0 / 12.0 | 5.84 / 5.54 | 13.0 / 13.0 | 12.2 / 12.2 | 8.00 / 8.00 | 6.18 / 4.74 |
| `json/roundtrip` (decode and encode) | 24.2 / 23.4 | 4.01 / 3.85 | - | - | - | 1.47 / 1.12 |
| `regex/log` (match log lines) | 13.7 / 13.6 | 1.27 / 1.26 | - | - | - | 0.93 / 0.35 |
| `file/filter` (read, filter and write a file) | 10.2 / 9.27 | 2.53 / 2.19 | 6.79 / 6.60 | 6.47 / 5.51 | 5.92 / 5.30 | 2.77 / 1.51 |
| `string/build` (interpolate and join) | 7.22 / 6.95 | 5.44 / 5.43 | 13.5 / 10.9 | 8.24 / 5.65 | 8.06 / 5.35 | 3.86 / 1.67 |
| `string/append` (`+=` in a loop) | 30.8 / 30.8 | 1.81 / 1.81 | 39.1 / 32.1 | 52.5 / 52.5 | 35.4 / 35.1 | 1.04 / 0.19 |
| `string/index` (search in 32 MB) | 32.9 | 797.0 | 288.2 | 296.0 | 297.7 | 261.8 |
| `string/index_rare` (the same, for a rare byte) | 20.8 | 633.1 | 25.3 | 25.6 | 25.8 | 27.1 |

How to read it:

- In the first eight, which only compute, Cyber takes 0.27 times the time of Python, 0.63 times the time of Lua and 0.66
  times the time of LuaJIT without its JIT (the geometric mean). An engine with a JIT is faster: LuaJIT 4.5 to 5 times,
  and Node 2 times in the first run and 6 times once it is warm.
- In text, maps, sorting, JSON, regular expressions and files Cyber is slower than Python, from 1.3 times
  (`string/build`) to 11 times (`regex/log`). Python does this work in C. Much of the standard
  library of Cyber is written in Cyber, so it runs as bytecode. The Cyber numbers of `text/lines`, `map/count`,
  `sort/records`, `json/roundtrip` and `string/build` are from after the first step of the
  [performance plan](specs/2026-12-25-perf-next-plan.md) (in Korean), which moved the hot std ops to native code.
- `string/append` copies the whole string at each `+=`. Collect the pieces in a list and `join` them, as `string/build`
  does. The release 0.5.16 takes about twice the time here on an arm64 Mac, because it uses a slower `memset`.
- `fib` gains from inlining, which unrolls the recursion by one level.
- `string/index` measures the native search, not the VM.
- In closure calls Cyber is slower than Lua and LuaJIT without its JIT.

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
