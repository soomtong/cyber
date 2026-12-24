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
| `fib/fib` (recursive calls) | 13.1 / 13.1 | 44.6 / 44.5 | 22.4 / 21.8 | 13.8 / 13.8 | 3.35 / 3.11 | 4.51 / 4.28 |
| `for/for` (append and sum a million integers) | 18.2 / 15.7 | 31.3 / 30.9 | 7.92 / 7.16 | 9.23 / 9.17 | 2.13 / 2.01 | 13.7 / 7.30 |
| `heap/heap` (a binary heap) | 12.2 / 12.2 | 24.7 / 23.8 | 14.6 / 14.5 | 18.4 / 17.9 | 2.66 / 2.02 | 3.86 / 0.78 |
| `struct/particles` (a list of structs) | 4.15 / 4.13 | 12.9 / 12.9 | 6.49 / 6.46 | 9.96 / 9.81 | 0.70 / 0.55 | 1.95 / 0.34 |
| `float/nbody` (floating point) | 5.27 / 5.24 | 23.0 / 23.0 | 12.1 / 11.9 | 7.11 / 7.11 | 0.81 / 0.60 | 1.83 / 0.44 |
| `branch/collatz` (uneven branches) | 28.6 / 28.4 | 112.5 / 112.3 | 28.9 / 28.6 | 52.2 / 49.7 | 4.49 / 4.30 | 4.07 / 3.25 |
| `trait/shapes` (trait calls) | 17.6 / 17.2 | 9.96 / 9.73 | 7.10 / 6.74 | 4.44 / 3.94 | 1.41 / 1.35 | 2.11 / 0.41 |
| `call/closure` (closure calls) | 15.2 / 15.0 | 8.90 / 8.09 | 4.58 / 4.58 | 3.26 / 3.25 | 0.54 / 0.47 | 1.96 / 0.47 |
| `fiber/fiber` (100,000 generators) | 13.1 | 12.7 | 28.6 | 13.3 | 11.2 | 10.0 |
| `text/lines` (split and count lines) | 21.3 / 21.2 | 2.91 / 2.88 | 12.9 / 12.4 | 9.90 / 9.46 | 10.4 / 10.0 | 4.08 / 3.29 |
| `map/count` (count words in a map) | 45.3 / 44.1 | 13.0 / 12.5 | 13.3 / 13.1 | 11.2 / 10.7 | 11.1 / 10.6 | 19.6 / 15.4 |
| `sort/records` (sort with a comparison function) | 33.2 / 33.1 | 5.82 / 5.50 | 13.6 / 13.4 | 12.9 / 12.8 | 8.24 / 8.13 | 6.54 / 4.85 |
| `json/roundtrip` (decode and encode) | 43.6 / 43.2 | 4.06 / 3.85 | - | - | - | 1.60 / 1.19 |
| `regex/log` (match log lines) | 14.6 / 14.3 | 1.30 / 1.26 | - | - | - | 0.98 / 0.39 |
| `file/filter` (read, filter and write a file) | 11.4 / 10.8 | 2.52 / 2.23 | 6.93 / 6.71 | 6.61 / 5.83 | 6.26 / 5.59 | 2.85 / 1.53 |
| `string/build` (interpolate and join) | 14.0 / 13.6 | 5.50 / 5.37 | 14.3 / 10.9 | 8.66 / 5.74 | 8.36 / 5.41 | 3.85 / 1.81 |
| `string/append` (`+=` in a loop) | 32.5 / 32.4 | 1.85 / 1.83 | 40.5 / 32.8 | 53.9 / 53.6 | 35.8 / 35.2 | 1.06 / 0.19 |
| `string/index` (search in 32 MB) | 33.4 | 826.1 | 307.1 | 312.6 | 312.6 | 271.1 |
| `string/index_rare` (the same, for a rare byte) | 21.1 | 657.8 | 25.6 | 25.6 | 25.5 | 27.3 |

How to read it:

- In the first eight, which only compute, Cyber takes half the time of Python and 1.1 to 1.2 times the time of Lua and
  of LuaJIT without its JIT (the geometric mean). An engine with a JIT is faster: LuaJIT 8 to 9 times, and Node 4 times
  in the first run and 11 times once it is warm.
- In text, maps, sorting, JSON, regular expressions and files Cyber is slower than Python, from 2.5 times
  (`string/build`) to 11 times (`json/roundtrip` and `regex/log`). Python does this work in C. Much of the standard
  library of Cyber is written in Cyber, so it runs as bytecode.
- `string/append` copies the whole string at each `+=`. Collect the pieces in a list and `join` them, as `string/build`
  does. The release 0.5.16 takes about twice the time here on an arm64 Mac, because it uses a slower `memset`.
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
