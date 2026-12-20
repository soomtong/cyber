-- N-108 (fixed 2026-12-20): a panic in a C callback crashed while recording the trace ('integer overflow' in
-- `getStackOffset`). Now it prints the panic report with `<host>: test_callback` between `bad` and `main`, and
-- ends with exit code 1. Run from the repository root (macOS test lib).
use c
#c.bind_lib('src/test/ffi/test_lib.dylib')

type Callback = #[extern] fn(a int, b int) -> int
#[extern]
fn test_callback(a int, b int, cb Callback) -> int

#[extern]
fn bad(a int, b int) -> int:
    panic('x')

print(test_callback(1, 2, bad))
