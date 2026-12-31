use t 'test'

-- The `@send` of a result may make new values on the receiving thread (N-303). Keeping a value of the finished thread
-- is wrong. The check runs on the receiving thread, so that thread panics, even in `outcome`.
type Big:
    a int
    b int
    c int
    d int
    e int
    f int
    g int
    h int
    i int
    j int
    k int
    l int

type R:
    s str
    b ^Big

fn (&R) @send(dst Thread) -> R:
    return R{s: dst.send(&self.s) + '!', b: dst.send(&self.b)}

fn mk(n int) -> R:
    return R{s: 'abc%{n} and a long enough string to be on the heap',
        b: ^Big{a: n, b: 0, c: 0, d: 0, e: 0, f: 0, g: 0, h: 0, i: 0, j: 0, k: 0, l: 0}}

r := spawn mk(1).await()
t.eq('abc1 and a long enough string to be on the heap!', r.s)
t.eq(1, r.b.a)

-- A thread that awaits a result gets the same check.
fn inner() -> int:
    return spawn mk(2).await().b.a
t.eq(2, spawn inner().await())

type W:
    s str

fn (&W) @send(dst Thread) -> W:
    return W{s: self.s}

fn bad() -> W:
    return W{s: 'a value of the finished thread %{1}, long enough to be on the heap'}

fn ask() -> int:
    return (spawn bad()).outcome().!done.s.len()

switch (spawn ask()).outcome():
    case .panicked |msg|:
        t.eq('A `@send` of a result kept or changed a value of the spawned thread. Send each part with `dst.send`, ' +
            'and change only the copy.', msg)
    else:
        panic('Expected a panic.')

-- A finished thread that freed objects of the same size as the copies, so that the receiver gets their addresses: the
-- copies are not taken for objects of the finished thread (a build with traces counted them there).
type RE:
    a str

fn (&RE) @send(dst Thread) -> RE:
    return RE{a: dst.send(&self.a) + '!'}

fn mke(n int) -> RE:
    for 0..20 |i|:
        tmp := 'x'.repeat(5000 + i)
        if tmp.len() == 0:
            panic('no')
    return RE{a: 'a'.repeat(5000)}

sum := 0
for 0..100 |i|:
    sum += spawn mke(i).await().a.len()
t.eq(500100, sum)

-- A trait object that the `@send` makes on the receiving thread, of a type that is never sent.
type Shape trait:
    fn area() -> int

type Res:
    fd int

type Fn:
    with Shape
    r ^Res

fn (&Fn) area() -> int:
    return self.r.fd

type RD:
    n int
    sh ?^Dyn[Shape]

fn (&RD) @send(dst Thread) -> RD:
    return RD{n: self.n, sh: ^Fn{r: ^Res{fd: self.n}}}

fn mkd(n int) -> RD:
    return RD{n: n, sh: none}

t.eq(4, spawn mkd(4).await().sh.?.area())

--cytest: pass
