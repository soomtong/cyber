-- A fiber that is cancelled inside an `@index_addr` of the program that finds a place of a global, or behind a local
-- reference or a list element, releases every local once and ends the marks of its statement. The statement marks the
-- receiver of the `@index_addr`, and its write passes that mark (N-249). A method that changes the element in place
-- takes the value out of the global, finds the place once more to move it back, and that call has cancel pads of its
-- own (N-237). The fiber cannot suspend in that second call: a `suspend` there panics. So a statement that finds its
-- place twice sets `finds` to 2, and `@index_addr` suspends only in the first.
use test

type K:
    s str

global finds int = 0

fn maySuspend():
    if finds != 1: suspend
    if finds > 0: finds -= 1

type It:
    s str
    n int
    o ?str
    xs []str

type BoxI:
    w [1]It
fn (scope &BoxI) @index_addr(i int) -> scope &It:
    maySuspend()
    return &self.w[0]

type BoxK:
    w [1]It
fn (scope &BoxK) @index_addr(k str) -> scope &It:
    maySuspend()
    return &self.w[0]

type BoxM:
    w [1]It
fn (scope &BoxM) @index_addr(k K) -> scope &It:
    maySuspend()
    return &self.w[0]

type BoxO:
    v [1]BoxM
fn (scope &BoxO) @index_addr(k K) -> scope &BoxM:
    maySuspend()
    return &self.v[0]

type BoxL:
    v [1][]str
fn (scope &BoxL) @index_addr(k str) -> scope &[]str:
    maySuspend()
    return &self.v[0]

type W:
    b BoxI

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
fn it() -> It:
    return It{s: 'q%{1}', n: 1, o: 'o%{2}', xs: {'e%{3}'}}

global GI BoxI = BoxI{w: {it()}}
global GK BoxK = BoxK{w: {it()}}
global GM BoxM = BoxM{w: {it()}}
global GO BoxO = BoxO{v: {BoxM{w: {it()}}}}
global GL BoxL = BoxL{v: {{'a'}}}
global GLB []BoxL = {}
global GMB Map[int, BoxL] = {}
global GR ^BoxI = ^BoxI{w: {it()}}

fn assign():
    GI[0].s = 'x%{smk(1)}%{smk(2)}'
    GI[0].n = smk(3).len()
    GI[0].o = smk(4)
    GI[0].xs = {smk(5), smk(6)}
    GI[0] = it()
    s := mk(7)
    GI[0].s = move s
    test.eq('x7y', GI.w[0].s)

fn keys():
    GK[smk(1)].s = smk(2)
    k := kk(1)
    GM[move k].s = smk(2)
    GM[skk(3)].s = smk(4)
    GM[K{s: smk(7)}].xs = {smk(8)}
    k1 := skk(1)
    k2 := skk(2)
    GO[move k1][move k2].s = smk(3)
    k3 := kk(3)
    k4 := kk(4)
    GO[move k3][move k4].o = smk(6)
    test.eq('x3y', GO.v[0].w[0].s)

fn opAssign():
    GI[0].s += 'z'
    GI[0].n += 1
    GK[smk(1)].s += 'w'
    GR[0].s = smk(2)
    GR[0].s += 'r'
    GR.*[0].xs = {smk(3)}

fn take():
    s := mk(1)
    finds = 2
    GL[mk(7)].append(mk(2))
    finds = 2
    GL[smk(7)].append(smk(2))
    finds = 2
    GL[mk(1)] += {mk(3)}
    finds = 2
    GL[smk(1)] += {smk(3)}
    finds = 2
    GI[0].xs.append(smk(1))
    finds = 2
    GLB[0][mk(1)].append(mk(3))
    finds = 2
    GLB[0][smk(1)] += {smk(3)}
    finds = 2
    GMB[1][mk(1)] += {mk(3)}
    finds = 2
    GMB[1][smk(1)].append(smk(3))
    test.eq('x1y', s)

fn locals():
    p := ^W{b: BoxI{w: {it()}}}
    p.b[0].s = smk(1)
    p.b[0].s += 'z'
    ws := []W{W{b: BoxI{w: {it()}}}}
    ws[0].b[0].s = smk(4)
    ws[0].b[0].o = smk(5)
    ws[0].b[0].xs.append(smk(6))
    test.eq('x4y', ws[0].b.w[0].s)

fn work(n int):
    switch n:
        case 0: assign()
        case 1: keys()
        case 2: opAssign()
        case 3: take()
        else: locals()

-- Assigns each global as a whole, which panics if a cancelled statement left a mark behind.
fn reset():
    finds = 0
    GI = BoxI{w: {it()}}
    GK = BoxK{w: {it()}}
    GM = BoxM{w: {it()}}
    GO = BoxO{v: {BoxM{w: {it()}}}}
    GL = BoxL{v: {{'a'}}}
    GLB = {}
    GLB.append(BoxL{v: {{'a'}}})
    GMB = {}
    GMB[1] = BoxL{v: {{'a'}}}
    GR = ^BoxI{w: {it()}}

-- Cancels each function at each of its suspends.
for 0..5 |n|:
    done := false
    steps := 0
    while !done:
        reset()
        f := fiber work(n)
        for 0..steps + 1:
            if f.status() != .done: _ = f.resume()
        if f.status() == .done:
            done = true
        else:
            test.eq(true, f.cancel())
            -- A fiber cancelled where it can suspend loses no element: the values only grow from `reset`.
            test.eq(true, GL.v[0].len() >= 1)
            test.eq(true, GLB[0].v[0].len() >= 1)
            test.eq(true, GMB[1].v[0].len() >= 1)
        steps += 1
reset()

--cytest: pass
