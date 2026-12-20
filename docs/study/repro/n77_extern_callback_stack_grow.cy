-- N-77 (fixed 2026-12-20): the VM stack grows inside an extern callback: 'write after free', 'incorrect alignment'
-- or a segfault. After the stack moved, the VM loop and the C glue used the old one, and the frame walk read the
-- `end` pc of the callback's frame as bytecode. Now it prints `101`, `100001`. Run from the repository root (macOS
-- test lib).
use c
#c.bind_lib('src/test/ffi/test_lib.dylib')

type Callback = #[extern] fn(a int, b int) -> int
#[extern]
fn test_callback(a int, b int, cb Callback) -> int

fn deep(n int) -> int:
    if n == 0: return 0
    return 1 + deep(n - 1)

#[extern]
fn grow_cb(a int, b int) -> int:
    return a + deep(b)

print(test_callback(1, 100, grow_cb))
print(test_callback(1, 100000, grow_cb))
