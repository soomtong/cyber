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

Cyber 0.5.15 on an Apple M4 with macOS. Time of the script body in milliseconds, the median of 11 runs. Lower is
better. Other programs were running, so a small difference means nothing.

| Benchmark | Cyber | Python 3.15 | Lua 5.5 | LuaJIT, JIT off | LuaJIT | Node 26 |
| --- | --- | --- | --- | --- | --- | --- |
| `fib` (recursive calls) | 13.5 | 45.5 | 22.8 | 14.0 | 3.5 | 4.5 |
| `for` (append and sum a million integers) | 22.5 | 28.1 | 7.6 | 9.3 | 2.3 | 14.2 |
| `heap` (a binary heap) | 12.2 | 25.0 | 15.1 | 18.9 | 2.7 | 4.1 |
| `fiber` (100,000 generators) | 13.9 | 13.1 | 30.3 | 13.9 | 11.7 | 10.4 |
| `string/index` (search in 32 MB) | 33.6 | 858.1 | 315.5 | 318.1 | 322.5 | 271.0 |

How to read it:

- Cyber is in the range of the fast interpreters. An engine with a JIT is several times faster in code that only
  computes.
- `fib` gains from inlining, which unrolls the recursion by one level.
- LuaJIT without its JIT is the closest comparison. It is also a register bytecode interpreter, but one written in
  assembly. Cyber is level with it in `fib`, faster in `heap` and 2.4 times slower in `for`, where Cyber runs more than
  four times as many instructions per iteration.
- `string/index` measures the native search, not the VM.
- Appending to a list is a weak spot.

`print(1)` takes 6.0 ms from start to exit, compared to 12.4 ms for Python and 1.6 ms for Lua.

To repeat a measurement, run a script of [`src/test/bench`](../src/test/bench). Each one prints its time:

```sh
cyber src/test/bench/fib/fib.cy
```

## What is next

A JIT compiler is planned but not started. The plan first improves the bytecode, which also helps programs that never
get hot: [JIT plan](specs/2026-12-24-jit-plan.md) (in Korean).
