-- The receiver `limbs[n()]` is a place found through a call, so its key is a pending operand of its own. A later
-- argument adds a statement (a struct literal). The receiver is not held as a whole value again.
use test

global calls int = 0
fn n() -> int:
    calls += 1
    return 0

fn f(limbs []int) -> str:
    var parts []str = {}
    parts += limbs[n()].fmt(.dec, {pad: '0', width: 3})
    x := limbs[n()].fmt(.dec, {pad: '0', width: 2})
    return parts.join('') + x

fn main():
    test.eq('00707', f({7}))
    test.eq(2, calls)

--cytest: pass
