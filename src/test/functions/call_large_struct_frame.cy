use test

-- A frame near the limit of 65535 registers: a struct boxed by `lift` is made in the box, and the scratch registers
-- of a call start above the locals that are still live (with `-Dno-inline` the code generated through the MIR).

type Big:
    pad [8000]int
    x int

type Wrap:
    b Big
    x int

fn usebig(b Big) -> int:
    return b.x

fn f(a Big, b Big, c Big, d Big, e Big, g Big, h Big) -> int:
    w := ^Wrap{b=a, x=1}
    return usebig(h) + w.x + w.b.x

fn go() -> int:
    b := Big{pad=undef, x=5}
    return f(b, b, b, b, b, b, b)

test.eq(go(), 11)

-- A large place before an operand that runs code keeps its value from before that code. It is copied into the
-- argument slot or the field, and the copy takes no frame space of its own: `go2` and `wrap_one` stay near the limit.
fn one() -> int:
    return 1

fn f2(a Big, b Big, c Big, d int) -> int:
    return usebig(a) + usebig(b) + usebig(c) + d

fn go2(b Big, c Big, d Big) -> int:
    return f2(b, c, d, one())

fn wrap_one(a Big, b Big, c Big, d Big, e Big, g Big, h Big) -> int:
    w := Wrap{b=a, x=one()}
    return w.x + w.b.x

fn go3() -> int:
    b := Big{pad=undef, x=5}
    return go2(b, b, b) + wrap_one(b, b, b, b, b, b, b)

test.eq(go3(), 22)

--cytest: pass
