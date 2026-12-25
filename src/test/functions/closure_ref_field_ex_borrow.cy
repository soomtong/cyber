use t 'test'

-- A field of a captured reference can be borrowed exclusively, as `p.x` or `p.*.x`. `&&p.x` was 'Expected parent
-- local.'
type P:
    x int

fn wr(p &&int):
    p.* += 100

fn run() -> int:
    p := ^P{x: 1}
    f := fn() -> int:
        wr(&&p.x)
        wr(&&p.*.x)
        return p.x
    return f() + p.x

t.eq(run(), 402)

-- The same through a global reference.
global G ^P = ^P{x: 1}
wr(&&G.x)
t.eq(G.x, 101)

--cytest: pass
