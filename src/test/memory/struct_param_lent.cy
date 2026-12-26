-- A struct whose managed fields are `str`, `^T` or such structs, with no `@copy` or `@deinit`, is lent by the caller
-- like a `str`. The function copies what it keeps, replaces or moves, so the caller's value does not change.
use test
use meta

fn big(n int, c str) -> str:
    r := ''
    for 0..n |i|:
        r += c
    return r

type Rec:
    name  str
    score int

fn (&&Rec) bump():
    self.score += 1
    self.name += '+'

fn (Rec) label() -> str:
    return '%{self.name}:%{self.score}'

fn read(r Rec) -> str:
    return r.name
fn keep(r Rec) -> []Rec:
    return {r}
fn ret(r Rec) -> Rec:
    return r
fn set_name(r Rec) -> str:
    r.name = r.name + '!'
    return r.name
fn set_score(r Rec) -> int:
    r.score = 99
    return r.score
fn bumped(r Rec) -> str:
    r.bump()
    return r.label()
fn take_name(r Rec) -> str:
    n := move r.name
    return n
fn take_all(r Rec) -> Rec:
    return move r
fn via_borrow(r Rec) -> str:
    p := &&r.name
    p.* = 'swapped'
    return r.name
fn caught(r Rec) -> Func[fn() -> str]:
    return fn() -> str => r.name

a := Rec{name: big(3, 'ab'), score: 1}
test.eq(read(a), 'ababab')
test.eq(keep(a)[0].name, 'ababab')
test.eq(ret(a).name, 'ababab')
test.eq(set_name(a), 'ababab!')
test.eq(set_score(a), 99)
test.eq(bumped(a), 'ababab+:2')
test.eq(take_name(a), 'ababab')
test.eq(take_all(a).name, 'ababab')
test.eq(via_borrow(a), 'swapped')
test.eq(caught(a)(), 'ababab')
test.eq(a.label(), 'ababab:1')

-- Arguments that are not a local: a temporary, a field, an element.
type Holder:
    r Rec
h := Holder{r: Rec{name: big(2, 'x'), score: 3}}
rs := []Rec{Rec{name: big(2, 'y'), score: 4}}
test.eq(read(Rec{name: big(2, 'z'), score: 0}), 'zz')
test.eq(read(h.r), 'xx')
test.eq(read(rs[0]), 'yy')

-- Nested structs and references.
type Node:
    id int
type Inner:
    name str
    node ^Node
type Outer:
    inner Inner
    tag   str
fn inner_name(o Outer) -> str:
    return o.inner.name + o.tag
fn set_inner(o Outer) -> str:
    o.inner.name = 'new'
    return o.inner.name
fn node_id(o Outer) -> int:
    return o.inner.node.id
o := Outer{inner: Inner{name: big(2, 'n'), node: ^Node{id: 7}}, tag: big(1, 't')}
test.eq(inner_name(o), 'nnt')
test.eq(set_inner(o), 'new')
test.eq(node_id(o), 7)
test.eq(o.inner.name, 'nn')

-- A later argument that moves the local lent to an earlier one, or that replaces a member of it.
fn eat(sink r Rec) -> int:
    return r.name.len()
fn two(r Rec, n int) -> int:
    u := big(40, 'Q')
    return (if (r.name == 'ababab') 1000 else 0) + n
fn mv_later() -> int:
    x := Rec{name: big(3, 'ab'), score: 0}
    return two(x, eat(move x))
fn swap_name(p &&str) -> int:
    p.* = big(5, 'W')
    return 1
fn mv_member_later() -> int:
    x := Rec{name: big(3, 'ab'), score: 0}
    return two(x, swap_name(&&x.name))
test.eq(mv_later(), 1006)
test.eq(mv_member_later(), 1001)

-- A generic function, a method with a value receiver, a closure parameter.
fn first_name(xs [&]%T) -> str:
    return xs[0].name
fn pick(a %T, b T) -> T:
    return if (a.score > b.score) a else b
test.eq(first_name(rs), 'yy')
test.eq(pick(a, rs[0]).name, 'yy')
fn lt_of() -> Func[fn(Rec, Rec) -> bool]:
    return fn(x Rec, y Rec) -> bool => x.score < y.score
test.eq(lt_of()(a, rs[0]), true)

-- Sorting calls the closure with elements read through a `Ptr`, which are lent without a copy.
ps := []Rec{Rec{name: big(1, 'c'), score: 2}, Rec{name: big(1, 'a'), score: 2}, Rec{name: big(1, 'b'), score: 5}}
ps.sort(|x, y| x.score > y.score or (x.score == y.score and x.name < y.name))
test.eq(ps[0].name + ps[1].name + ps[2].name, 'bac')

-- A generator owns its parameters.
generator fn gen(r Rec) -> str:
    yield r.name
    yield r.name + '2'
g := gen(Rec{name: big(2, 'g'), score: 0})
test.eq(g.next().?, 'gg')
test.eq(g.next().?, 'gg2')

-- Other ways to change a member: a `&&` method of a member, an operator with a `&&` receiver, `meta.access`.
type State enum:
    case a
    case b
fn (&&State) flip():
    self.* = State.b
type SRec:
    name str
    st   State
fn flipped(r SRec) -> State:
    r.st.flip()
    return r.st
s := SRec{name: big(3, 'ab'), st: State.a}
test.eq(flipped(s), State.b)
test.eq(s.st, State.a)

type ORec:
    name str
fn (&&ORec) `<<`(x str):
    self.name = self.name + x
fn (&&ORec) `!`() -> bool:
    self.name = self.name + '!'
    return true
fn (&&ORec) @index(i int) -> str:
    self.name = self.name + '?'
    return self.name
fn shifted(r ORec) -> str:
    r << big(3, 'x')
    return r.name
fn negated(r ORec) -> str:
    _ = !r
    return r.name
fn indexed(r ORec) -> str:
    return r[0]
orr := ORec{name: big(3, 'ab')}
test.eq(shifted(orr), 'abababxxx')
test.eq(negated(orr), 'ababab!')
test.eq(indexed(orr), 'ababab?')
test.eq(orr.name, 'ababab')

fn take_access(r Rec) -> str:
    x := move meta.access(r, 'name')
    return x
fn set_access(r Rec, v str) -> str:
    meta.access(r, 'name') = v
    return r.name
test.eq(take_access(a), 'ababab')
test.eq(take_access(a), 'ababab')
test.eq(set_access(a, big(2, 'v')), 'vv')
test.eq(a.name, 'ababab')

-- A raw pointer read is copied when a later argument calls a function that writes through the pointer.
fn twop(r Rec, n int) -> str:
    u := big(40, 'Q')
    return r.name
fn replp(p Ptr[Rec]) -> int:
    p.* = Rec{name: big(5, 'W'), score: 2}
    return 1
fn raw_later() -> str:
    x := Rec{name: big(3, 'ab'), score: 1}
    p := *x
    return twop(p.*, replp(p)) + twop(p[0], replp(p))
test.eq(raw_later(), 'abababWWWWW')

-- A struct with a member whose copy runs a `@copy` of the program, at any depth, is not lent.
global copies int = 0
type V:
    x int
fn (&V) @copy() -> V:
    copies += 1
    return V{x: self.x}
type U:
    v V
type HRec:
    name str
    u    U
fn hook_read(r HRec) -> int:
    return r.u.v.x
hr := []HRec{HRec{name: big(3, 'ab'), u: U{v: V{x: 3}}}}
c0 := copies
test.eq(hook_read(hr[0]), 3)
test.eq(copies - c0, 1)

-- An exclusive borrow of a member that another argument holds, before or after the lent value.
type View:
    p &&str
fn vshow(v View, r Rec) -> str:
    v.p.* = big(5, 'W')
    u := big(40, 'Q')
    return r.name
fn vshow2(r Rec, v View) -> str:
    v.p.* = big(5, 'W')
    u := big(40, 'Q')
    return r.name
fn view_first() -> str:
    x := Rec{name: big(3, 'ab'), score: 1}
    return vshow(View{p: &&x.name}, x)
fn view_last() -> str:
    x := Rec{name: big(3, 'ab'), score: 1}
    return vshow2(x, View{p: &&x.name})
test.eq(view_first(), 'ababab')
test.eq(view_last(), 'ababab')

--cytest: pass
