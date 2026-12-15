-- N-78: a direct call of an `#[extern]` function with a body ends with 'error: EvalError' and no message.
-- Through a function pointer, or as a C callback, it runs. Run from the repository root (macOS test lib).
use c
#c.bind_lib('src/test/ffi/test_lib.dylib')

#[extern]
fn add_callback(a int, b int) -> int:
    return a + b

print(add_callback(3, 1))
