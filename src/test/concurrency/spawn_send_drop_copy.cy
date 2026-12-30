-- A `@send` of an argument can drop a copy that it made for the new thread. The copy lives in the heap of the new
-- thread, so the spawning thread frees it there (N-293).
use t 'test'

type Node:
    v    int
    name str

type Res:
    with NoCopy
    v int

fn (&Res) @send(dst Thread) -> Res:
    return Res{v: self.v}

fn (&Res) @deinit():
    pass

type Bag:
    n    ^Node
    s    str
    xs   Array[str]
    r    ^Res

fn peek(dst Thread, n &^Node) -> int:
    -- Taken, read, kept twice, and dropped at the end of the call.
    c := dst.send(n)
    d := c
    return d.v + c.name.len()

fn (&Bag) @send(dst Thread) -> Bag:
    _ = dst.send(&self.n)
    _ = self.s.@send(dst)
    _ = dst.send(&self.xs)
    _ = dst.send(&self.r)
    k := peek(dst, &self.n)
    t.eq(1 + 30, k)
    return Bag{n: dst.send(&self.n), s: dst.send(&self.s), xs: dst.send(&self.xs), r: dst.send(&self.r)}

fn (&Bag) @deinit():
    pass

fn use_bag(b Bag) -> int:
    return b.n.v + b.s.len() + b.xs.len() + b.r.v

var xs Array[str] = {}
xs += 'x'.repeat(40)
xs += 'y'.repeat(40)
for 0..3:
    b := Bag{n: ^Node{v: 1, name: 'n'.repeat(30)}, s: 's'.repeat(50), xs: xs.clone(), r: ^Res{v: 4}}
    t.eq(1 + 50 + 2 + 4, spawn use_bag(b).await())

-- A copy dropped while a nested transfer is open: the argument and the result of a `spawn` in the outer `@send`.
global held ?Array[str] = none
global held_box ?^int = none

type InArg:
    with NoCopy
    v int

fn (&InArg) @send(dst Thread) -> InArg:
    held = none
    held_box = none
    return InArg{v: self.v}

fn (&InArg) @deinit():
    pass

fn in_arg(i InArg) -> int:
    return i.v

type InRes:
    with NoCopy
    v int

fn (&InRes) @send(dst Thread) -> InRes:
    held = none
    return InRes{v: self.v}

fn (&InRes) @deinit():
    pass

fn in_res(v int) -> InRes:
    return InRes{v: v}

type Outer:
    with NoCopy
    xs Array[str]
    b  ^int

fn (&Outer) @send(dst Thread) -> Outer:
    held = dst.send(&self.xs)
    held_box = dst.send(&self.b)
    t.eq(7, spawn in_arg(InArg{v: 7}).await())
    held = dst.send(&self.xs)
    t.eq(8, spawn in_res(8).await().v)
    return Outer{xs: dst.send(&self.xs), b: dst.send(&self.b)}

fn (&Outer) @deinit():
    pass

fn outer_f(o Outer) -> int:
    return o.xs.len() + o.b.*

t.eq(5, spawn outer_f(Outer{xs: xs.clone(), b: ^3}).await())

--cytest: pass
