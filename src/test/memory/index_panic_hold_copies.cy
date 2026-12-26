-- The left operand `gos[i]` is held for its panic when the struct copied out of the span adds a statement. The user
-- `+` then replaces the global list, so the held element is a copy that keeps the old object until the statement ends.
use test

global log []str = {}

type O:
    n int
fn (&O) @deinit():
    log += 'deinit %{self.n}'

type P:
    v int
    s str

global gos []^O = {^O{n: 1}}

fn (&P) `+`(n int) -> ^O:
    gos = {^O{n: 2}}
    log += 'replaced'
    return gos[0]

fn t(cs [&const]P, i int):
    eq := gos[i] == cs[0] + 1
    log += 'compared %{eq}'

fn main():
    src := {P{v: 1, s: 'x'}}
    t(src.span().const_span(), 0)
    test.eq(3, log.len())
    test.eq('replaced', log[0])
    test.eq('deinit 1', log[1])
    test.eq('compared false', log[2])

--cytest: pass
