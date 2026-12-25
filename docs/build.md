## Build
To get the maximum performance, you'll need to build Cyber from source.

## Dependencies
Get the Zig compiler (0.17.1):
- [Zig download](https://ziglang.org/download)
- If you use Zig often, you can use [zigup](https://github.com/marler8997/zigup) to manage different versions of the compiler.

Once you have zig installed, checkout the repo:
```sh
git clone https://github.com/soomtong/cyber.git
```

The first `zig build` fetches the [translate-c](https://codeberg.org/ziglang/translate-c) package listed in `build.zig.zon` into `zig-pkg/`, so it needs network access once.

## Run Tests
```sh
# Runs all tests.
zig build test

# Runs just the tracing tests.
zig build trace-test

# Runs the tests whose name contains `switch`.
# A behavior case is named by its path under `src/test`, like `control_flow/switch_range_open_error.cy`.
# The other tests are named by their Zig `test` name.
# A suite in which no name matches runs 0 tests and passes.
zig build test -Dtest-filter=switch
zig build behavior-test -Dtest-filter=control_flow/

# The examples and tools that "Compile." compiles are named by their path too: `-Dtest-filter=happy.cy`
# compiles `examples/happy.cy`, and `-Dtest-filter=Compile.` compiles all of them.
zig build behavior-test -Dtest-filter=examples/

# Zig 0.17.1 prints `failed command: ...` after the stderr of a test run that passed.
# The exit code of `zig build` (0) and the `Tests passed: n/m` lines tell whether it passed.

# A test that leaks memory fails. A behavior case that leaks prints `leaked N blocks in <path>`
# and the allocator prints where each block was allocated.

# Test WASM/WASI target.
zig build build-test -Doptimize=ReleaseSafe -Dtarget=wasm32-wasi
wasm3 zig-out/bin/cli_test.wasm
wasm3 zig-out/bin/lib_test.wasm
wasm3 zig-out/bin/behavior_test.wasm
wasm3 zig-out/bin/trace_test.wasm

# `-Dtest-filter` works for the WASM tests too. The behavior cases of a WASM build keep the filter they were built
# with, since the executable does not read `CYBER_TEST_FILTER`.
zig build build-test -Doptimize=ReleaseSafe -Dtarget=wasm32-wasi -Dtest-filter=control_flow/
```

## Build the CLI.
Cyber is optimized for the ReleaseSafe build.
```sh
# For your native target.
zig build cli -Doptimize=ReleaseSafe

# For cross platform build. eg. Host: Linux x64, Target: MacOS arm64
zig build cli -Doptimize=ReleaseSafe -Dtarget=aarch64-macos-none

# For a debug build instead.
zig build cli
```

If all goes well, the Cyber CLI executable will be located in `./zig-out/bin/cyber`.

## Build as a Library. (libcyber)
When using Cyber as a API library, you'll need to build a library instead.
```sh
# For your native target.
zig build lib -Doptimize=ReleaseSafe

# For cross platform build. eg. Host: Linux x64, Target: MacOS arm64
zig build lib -Doptimize=ReleaseSafe -Dtarget=aarch64-macos-none

# For WASM. The browser runs it through a WASI host (see `examples/web-playground/wasi.js`).
zig build lib -Doptimize=ReleaseSafe -Dtarget=wasm32-wasi
```

You'll find the resulting static library in `./zig-out/lib`. It can also be configured to output a shared library instead.

Link the library with your project and include `src/include/cyber.h`.
Zig users can also copy over `src/capi.zig` which is a wrapper over cyber.h. (Zig package TBD.)

See examples on how to use libcyber in `examples/libcyber` as well as the documentation https://soomtong.github.io/cyber/docs.html#libcyber

## Troubleshooting.
- If you have trouble building mimalloc on MacOS, consider changing the sdk path in `lib/mimalloc/lib.zig` to your installed version.

- On a linux distro with selinux (eg. Fedora), add `-Dselinux` to the zig build commands.
