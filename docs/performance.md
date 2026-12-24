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

Cyber 0.5.16 on an Apple M4 with macOS, 2026-12-25. Time of the script body in milliseconds, the fastest of 5 processes.
The first number is the first run of the body in a process, which is what a short script gets. The second is the fastest
of 10 runs in that process, when a JIT has warmed up. Lower is better. A `-` means that the language has no standard
library for the task.

| Benchmark | Cyber | Python 3.15 | Lua 5.5 | LuaJIT, JIT off | LuaJIT | Node 26 |
| --- | --- | --- | --- | --- | --- | --- |
| `fib/fib` (recursive calls) | 13.1 / 13.1 | 44.7 / 44.6 | 22.4 / 22.3 | 13.8 / 13.7 | 3.33 / 3.14 | 4.49 / 4.28 |
| `for/for` (append and sum a million integers) | 22.0 / 16.3 | 31.6 / 31.1 | 7.87 / 7.16 | 9.18 / 9.18 | 2.05 / 1.92 | 13.3 / 6.83 |
| `heap/heap` (a binary heap) | 12.2 / 12.1 | 24.5 / 23.9 | 14.5 / 14.3 | 18.4 / 18.1 | 2.57 / 2.02 | 4.18 / 0.80 |
| `struct/particles` (a list of structs) | 4.15 / 4.13 | 13.1 / 13.0 | 6.49 / 6.37 | 9.40 / 9.40 | 0.64 / 0.53 | 1.91 / 0.33 |
| `float/nbody` (floating point) | 5.24 / 5.24 | 23.1 / 23.1 | 11.9 / 11.9 | 7.01 / 7.01 | 0.76 / 0.60 | 1.83 / 0.44 |
| `branch/collatz` (uneven branches) | 28.5 / 28.3 | 112.3 / 112.2 | 28.9 / 28.7 | 50.0 / 49.7 | 4.32 / 4.11 | 3.75 / 3.04 |
| `trait/shapes` (trait calls) | 17.4 / 17.3 | 9.81 / 9.75 | 6.92 / 6.48 | 4.36 / 3.97 | 1.38 / 1.36 | 2.04 / 0.38 |
| `call/closure` (closure calls) | 15.3 / 15.1 | 8.31 / 8.05 | 4.54 / 4.54 | 3.24 / 3.24 | 0.51 / 0.47 | 1.92 / 0.44 |
| `fiber/fiber` (100,000 generators) | 13.2 | 12.8 | 28.1 | 12.6 | 11.1 | 9.96 |
| `text/lines` (split and count lines) | 21.2 / 21.2 | 2.93 / 2.86 | 12.8 / 12.4 | 9.75 / 9.28 | 10.4 / 10.1 | 4.04 / 3.11 |
| `map/count` (count words in a map) | 45.6 / 44.4 | 13.0 / 12.7 | 13.2 / 12.9 | 10.8 / 10.5 | 11.2 / 10.7 | 19.4 / 14.4 |
| `sort/records` (sort with a comparison function) | 33.0 / 32.9 | 5.84 / 5.52 | 13.8 / 13.7 | 12.8 / 12.8 | 8.12 / 8.09 | 6.52 / 4.82 |
| `json/roundtrip` (decode and encode) | 43.3 / 42.7 | 4.04 / 3.84 | - | - | - | 1.55 / 1.16 |
| `regex/log` (match log lines) | 15.2 / 15.2 | 1.30 / 1.26 | - | - | - | 0.93 / 0.38 |
| `file/filter` (read, filter and write a file) | 11.5 / 11.0 | 2.46 / 2.18 | 6.86 / 6.65 | 6.73 / 5.76 | 6.17 / 5.51 | 2.82 / 1.65 |
| `string/build` (interpolate and join) | 13.6 / 13.3 | 5.51 / 5.39 | 14.4 / 11.0 | 8.58 / 5.75 | 8.28 / 5.43 | 3.87 / 1.76 |
| `string/append` (`+=` in a loop) | 60.6 / 59.7 | 1.85 / 1.84 | 39.8 / 32.6 | 53.6 / 52.9 | 35.9 / 35.2 | 1.06 / 0.19 |
| `string/index` (search in 32 MB) | 33.5 | 797.1 | 303.7 | 308.8 | 307.1 | 274.4 |
| `string/index_rare` (the same, for a rare byte) | 21.4 | 632.3 | 25.5 | 25.9 | 25.8 | 27.6 |

How to read it:

- In the first eight, which only compute, Cyber takes half the time of Python and about 1.2 times the time of Lua and of
  LuaJIT without its JIT (the geometric mean). An engine with a JIT is faster: LuaJIT 8 to 9 times, and Node 4 times in
  the first run and 11 times once it is warm.
- In text, maps, sorting, JSON, regular expressions and files Cyber is slower than Python, from 2.5 times
  (`string/build`) to 12 times (`regex/log`). Python does this work in C. Much of the standard library of Cyber is
  written in Cyber, so it runs as bytecode.
- `string/append` copies the whole string at each `+=`. Collect the pieces in a list and `join` them, as `string/build`
  does. The 0.5.16 build for macOS also takes about twice the time of 0.5.15 here, because it uses a slower `memset`.
- `fib` gains from inlining, which unrolls the recursion by one level.
- `string/index` measures the native search, not the VM.
- Trait calls and closure calls are weak spots.

`print(1)` takes 6.1 ms from start to exit, compared to 12.1 ms for Python, 2.0 ms for Lua and 44 ms for Node.

To repeat the measurement, on a machine that is otherwise idle:

```sh
task bench:compare -- -runs=5
```

It runs the scripts of [`src/test/bench`](../src/test/bench), checks that every language prints the same result, and
prints the table above. The options are at the top of [`bench_compare.cy`](../src/tools/bench_compare.cy).

## What is next

A JIT compiler is planned but not started. The plan first improves the bytecode, which also helps programs that never
get hot: [JIT plan](specs/2026-12-24-jit-plan.md) (in Korean).
