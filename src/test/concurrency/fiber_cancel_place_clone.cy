-- A fiber that suspends in an `@index_addr` of the program can be cancelled where the statement finds the place again:
-- the check of a list element that an assignment replaces (`b[0].xs[0] = v`), and the iterable of a loop, which is
-- found after the mark of the loop. The cancel ends the marks and releases every local once (N-247).
use test

global live int = 0

type R:
    n int
fn (&R) @deinit():
    live -= 1
fn (&R) @copy() -> R:
    live += 1
    return R{n: self.n}
fn mkR(n int) -> R:
    live += 1
    return R{n: n}

type Ch enum:
    case l []str
    case n int

type It:
    xs []str
    rs []R
    o ?[]str
    c Ch

type Box:
    w [1]It
fn (scope &Box) @index_addr(i int) -> scope &It:
    suspend
    return &self.w[0]

fn smk(n int) -> str:
    suspend
    return 'x%{n}y'

fn idx(i int) -> int:
    return i

fn box() -> Box:
    return Box{w: {It{xs: {'a%{1}', 'b%{2}'}, rs: {mkR(1), mkR(2)}, o: {'o%{1}'}, c: Ch.l({'c%{1}'})}}}

fn elems():
    b := box()
    b[0].xs[0] = 'x%{1}'
    b[0].xs[1] = smk(2)
    b[0].rs[0] = mkR(3)
    -- A list in an option and in the payload of a choice.
    b[0].o.?[0] = smk(4)
    b[0].c.!l[0] = smk(5)
    -- A computed index: the place is found after the right side, which a cancel destructs (N-250).
    b[idx(0)].rs[1] = mkR(6)
    b[idx(0)].xs[1] = 'q%{1}'
    test.eq('q1', b.w[0].xs[1])
    test.eq('x5y', b.w[0].c.!l[0])

-- The write through a reference or a global is emitted before its check: the right side is not alive in the pads of the
-- check.
global GB Box = Box{w: {It{xs: {}, rs: {}, o: none, c: Ch.n(0)}}}

fn refs():
    p := ^box()
    p[0].rs[0] = mkR(3)
    r := mkR(4)
    p[0].rs[1] = move r
    GB = box()
    GB[0].rs[0] = mkR(5)
    GB = Box{w: {It{xs: {}, rs: {}, o: none, c: Ch.n(0)}}}

-- A place behind a reference that a call borrows is found before the arguments after it (`move r`, `mkR(5)`), which a
-- cancel destructs (N-250).
type H:
    rs []R
type HB:
    w [1]^H
fn (scope &HB) @index_addr(i int) -> scope &^H:
    suspend
    return &self.w[0]
fn take(scope xs &[]R, r R) -> int:
    return xs.len()

type W:
    a R
    b R
    c R

fn args():
    b := HB{w: {^H{rs: {mkR(1)}}}}
    r := mkR(4)
    test.eq(1, take(&b[idx(0)].rs, move r))
    test.eq(1, take(&b[idx(0)].rs, mkR(5)))
    -- A moved member is alive until the call takes it.
    w := W{a: mkR(6), b: mkR(7), c: mkR(8)}
    test.eq(1, take(&b[idx(0)].rs, move w.a))
    b[0].rs.append(move w.b)
    v := box()
    v[0].rs[0] = move w.c

fn loops():
    b := box()
    for b[0].xs |s|:
        x := s + smk(1)
    for b[0].rs |&r|:
        r.n += 1
    n := 0
    for b[1].xs |s|:
        n += s.len()
    test.eq(4, n)

fn work(n int):
    switch n:
        case 0: elems()
        case 1: refs()
        case 2: args()
        else: loops()

-- Cancels each function at each of its suspends.
for 0..4 |n|:
    done := false
    steps := 0
    while !done:
        f := fiber work(n)
        for 0..steps + 1:
            if f.status() != .done: _ = f.resume()
        if f.status() == .done:
            done = true
        else:
            test.eq(true, f.cancel())
        -- A cancel of `refs` can leave values in the global.
        GB = Box{w: {It{xs: {}, rs: {}, o: none, c: Ch.n(0)}}}
        test.eq(0, live)
        steps += 1

--cytest: pass
