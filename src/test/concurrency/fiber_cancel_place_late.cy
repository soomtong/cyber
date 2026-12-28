-- A fiber that is cancelled inside a call that finds a place releases every local once. The place of an assignment is
-- found after the right side, and the place of a receiver after the arguments, so the locals of the right side and of
-- the arguments are alive there (N-237). A key that the call takes is released by the call.
use test

type K:
    s str

type It:
    s str
    n int
    o ?str
    xs []str

type BoxI:
    w [1]It
fn (scope &BoxI) @index_addr(i int) -> scope &It:
    suspend
    return &self.w[0]

type BoxK:
    w [1]It
fn (scope &BoxK) @index_addr(k str) -> scope &It:
    suspend
    return &self.w[0]

type BoxM:
    w [1]It
fn (scope &BoxM) @index_addr(k K) -> scope &It:
    suspend
    return &self.w[0]

type BoxO:
    v [1]BoxM
fn (scope &BoxO) @index_addr(k K) -> scope &BoxM:
    suspend
    return &self.v[0]

type Two:
    w [1]It
fn (scope &Two) @index_addr(a K, b str) -> scope &It:
    suspend
    return &self.w[0]

type H:
    a K
    b K

-- A key whose `@deinit` runs code of the program, and a key that is lent (`^R`).
global live int = 0
type R:
    n int
fn (&R) @deinit():
    live -= 1
fn mkR(n int) -> R:
    live += 1
    return R{n: n}
type KR:
    r R
    s str
fn (&KR) @copy() -> KR:
    live += 1
    return KR{r: R{n: self.r.n}, s: self.s}

type BoxR:
    w [1]It
fn (scope &BoxR) @index_addr(k KR) -> scope &It:
    suspend
    return &self.w[0]
fn (scope &BoxR) @index_addr(k ^R) -> scope &It:
    suspend
    return &self.w[0]

fn mk(n int) -> str:
    return 'x%{n}y'
fn smk(n int) -> str:
    suspend
    return 'x%{n}y'
fn kk(n int) -> K:
    return K{s: 'k%{n}'}
fn skk(n int) -> K:
    suspend
    return K{s: 'k%{n}'}
fn cat(a str, b str) -> str:
    return a + b
fn scat(a str, b str) -> str:
    suspend
    return a + b
fn it() -> It:
    return It{s: 'q%{1}', n: 1, o: 'o%{2}', xs: {'e%{3}'}}

-- The value of an assignment, its temporaries and a moved local.
fn assign():
    b := BoxI{w: {it()}}
    b[0].s = 'x%{smk(1)}%{smk(2)}'
    b[0].n = smk(3).len()
    b[0].o = smk(4)
    b[0].xs = {smk(5), smk(6)}
    b[0] = it()
    s := mk(7)
    b[0].s = move s
    test.eq('x7y', b.w[0].s)

-- A `str` key is lent to the call, and a key that is a call runs where the place is found.
fn strKey():
    b := BoxK{w: {it()}}
    b[smk(1)].s = smk(2)
    b[cat(smk(1), smk(2))].s = cat(smk(3), mk(4))
    b[scat(mk(1), smk(2))].n = scat(smk(3), mk(4)).len()
    s := mk(9)
    b[scat(mk(1), mk(2))].s = move s
    test.eq('x9y', b.w[0].s)

-- A key that the call takes: a moved local, a call, a literal.
fn takenKey():
    b := BoxM{w: {it()}}
    k := kk(1)
    b[move k].s = smk(2)
    k2 := kk(2)
    s := mk(5)
    b[move k2].s = move s
    b[skk(3)].s = smk(4)
    b[kk(3)].xs = {mk(1)}
    b[K{s: smk(7)}].s = smk(8)
    test.eq('x8y', b.w[0].s)

-- The key of the outer call is alive while the inner call runs.
fn nested():
    b := BoxO{v: {BoxM{w: {it()}}}}
    k := kk(1)
    b[kk(0)][move k].s = smk(2)
    b[skk(1)][skk(2)].s = smk(3)
    k3 := kk(3)
    k4 := kk(4)
    s := mk(5)
    b[move k3][move k4].s = move s
    h := H{a: kk(5), b: kk(6)}
    b[move h.a][move h.b].o = smk(6)
    test.eq('x5y', b.v[0].w[0].s)

fn twoKeys():
    b := Two{w: {it()}}
    b[skk(1), smk(2)].s = smk(3)
    k := kk(1)
    b[move k, scat(mk(1), smk(2))].xs = {smk(3)}
    b[kk(2), mk(3)].s = mk(4)
    b[if (b.w[0].n == 1) skk(1) else kk(2), smk(2)].s = if (b.w[0].n == 1) smk(3) else mk(4)
    test.eq('x3y', b.w[0].s)

-- An operator assignment, the receiver of a method and a place that is read after a later operand.
fn inPlace():
    b := BoxM{w: {it()}}
    k := kk(1)
    b[k].s += smk(1)
    b[k].n += smk(2).len()
    b[k].xs += {smk(3)}
    b[k].xs.append(smk(4))
    b[kk(2)].xs.append(mk(5))
    b[k].o = b[k].s + smk(6)
    x := b[k].s + mk(7)
    test.eq('q1x1yx7y', x)
    test.eq(4, b.w[0].xs.len())

-- A key with a `@deinit`, a lent key, an overloaded `@index_addr`, an operand that a later call flushes, and two
-- places in one assignment.
fn hooks():
    b := BoxR{w: {it()}}
    b[KR{r: mkR(1), s: mk(1)}].s = smk(2)
    k := KR{r: mkR(2), s: mk(2)}
    b[move k].s = smk(3)
    p := ^mkR(3)
    b[p].s = smk(4)
    b[^mkR(4)].o = cat(smk(5), mk(6))
    two(b[p].s, scat(smk(1), smk(2)))
    c := BoxK{w: {it()}}
    b[p].s, c[mk(1)].s = c[smk(2)].s, b[p].s
    test.eq('q1', b.w[0].s)

fn two(a str, b str):
    pass

fn work(n int):
    switch n:
        case 0: assign()
        case 1: strKey()
        case 2: takenKey()
        case 3: nested()
        case 4: twoKeys()
        case 5: inPlace()
        else: hooks()

-- Cancels each function at each of its suspends.
for 0..7 |n|:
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
        steps += 1
test.eq(0, live)

--cytest: pass
