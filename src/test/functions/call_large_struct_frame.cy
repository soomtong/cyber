use test

-- A frame near the limit of 65535 registers: a struct boxed by `lift` is made in the box, and the scratch registers
-- of a call start above the locals that are still live (with `-Dmir -Dno-inline` the code generated through the MIR).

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

--cytest: pass
