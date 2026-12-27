-- An option or a choice whose payloads are lent (`str`, `^T`, a function value, a struct of them) or own nothing, with
-- no `@copy` or `@deinit`, is lent by the caller like a `str`. The function copies what it keeps, replaces or moves, so
-- the caller's value does not change.
use test
use meta

fn big(n int, c str) -> str:
    r := ''
    for 0..n |i|:
        r += c
    return r

-- Options.
fn olen(o ?str) -> int:
    if o |s|:
        return s.len()
    return 0
fn oset_none(o ?str) -> bool:
    o = none
    return o == none
fn oset(o ?str) -> str:
    o = big(2, 'z')
    return o.?
fn okeep(o ?str) -> []?str:
    return {o}
fn oret(o ?str) -> ?str:
    return o
fn otake(o ?str) -> str:
    x := move o
    return x.?
fn oelse(o ?str) -> str:
    return o ?else 'none'
fn ocap(o ?str) -> Func[fn() -> int]:
    return fn() => olen(o)

a := ?str(big(3, 'ab'))
test.eq(olen(a), 6)
test.eq(oset_none(a), true)
test.eq(oset(a), 'zz')
test.eq(okeep(a)[0].?, 'ababab')
test.eq(oret(a).?, 'ababab')
test.eq(otake(a), 'ababab')
test.eq(oelse(a), 'ababab')
test.eq(ocap(a)(), 6)
test.eq(a.?, 'ababab')
test.eq(olen(none), 0)
test.eq(olen(big(2, 't')), 2)

-- An option of a struct, and a `&&` method of the payload through `?.`.
type Rec:
    name  str
    score int
fn (&&Rec) bump():
    self.score += 1
    self.name += '+'
fn obump(o ?Rec) -> str:
    o?.bump()
    return o.?.name
fn oname(o ?Rec) -> str:
    return o?.name ?else ''
r := ?Rec(Rec{name: big(2, 'r'), score: 1})
test.eq(obump(r), 'rr+')
test.eq(oname(r), 'rr')
test.eq(r.?.score, 1)

-- An option of a reference.
type Node:
    v int
fn oref(o ?^Node) -> int:
    o = ^Node{v: 5}
    return o.?.v
fn oref_read(o ?^Node) -> int:
    return o.?.v
nd := ?^Node(^Node{v: 2})
test.eq(oref(nd), 5)
test.eq(oref_read(nd), 2)

-- Choices.
type Pair:
    a str
    b str
type Tok enum:
    case word str
    case num  int
    case pair Pair
fn (&&Tok) clear():
    self.* = Tok.num(0)
fn tlen(t Tok) -> int:
    switch t:
        case .word |w|: return w.len()
        case .num |n|: return n
        case .pair |p|: return p.a.len() + p.b.len()
fn tset(t Tok) -> str:
    t = Tok.word(big(2, 'z'))
    return t.!word
fn tset_member(t Tok) -> str:
    t.!pair.a = big(1, 'k')
    return t.!pair.a
fn tcleared(t Tok) -> int:
    t.clear()
    return t.!num
fn tkeep(t Tok) -> []Tok:
    return {t}
fn tword(t Tok) -> str:
    switch t:
        case .word |w|: return w
        else: return ''
fn ttake(t Tok) -> str:
    x := move t
    return x.!word
fn ttake_member(t Tok) -> str:
    x := move t.!pair
    return x.a

w := Tok.word(big(3, 'ab'))
test.eq(tlen(w), 6)
test.eq(tset(w), 'zz')
test.eq(tcleared(w), 0)
test.eq(tkeep(w)[0].!word, 'ababab')
test.eq(tword(w), 'ababab')
test.eq(ttake(w), 'ababab')
test.eq(w.!word, 'ababab')
p := Tok.pair(Pair{a: big(2, 'a'), b: big(2, 'b')})
test.eq(tlen(p), 4)
test.eq(tset_member(p), 'k')
test.eq(ttake_member(p), 'aa')
test.eq(p.!pair.a, 'aa')

-- An element, a field and a temporary.
toks := []Tok{Tok.word(big(2, 'e'))}
test.eq(tlen(toks[0]) + tset(toks[0]).len(), 4)
test.eq(toks[0].!word, 'ee')
type Holder:
    o ?str
    t Tok
h := Holder{o: big(2, 'h'), t: Tok.word(big(1, 'q'))}
test.eq(olen(h.o) + tlen(h.t), 3)
test.eq(oset(h.o) + tset(h.t), 'zzzz')
test.eq(h.o.?, 'hh')
test.eq(tlen(Tok.word(big(4, 'x'))), 4)

-- A later argument that replaces the lent value or changes a part of it.
fn two(t Tok, n int) -> str:
    u := big(40, 'Q')
    return t.!word
fn repl(t &&Tok) -> int:
    t.* = Tok.word(big(5, 'W'))
    return 1
fn replo(o &&?str) -> int:
    o.* = big(5, 'W')
    return 1
fn twoo(o ?str, n int) -> str:
    u := big(40, 'Q')
    return o.?
fn later() -> str:
    x := Tok.word(big(3, 'ab'))
    y := ?str(big(3, 'cd'))
    return two(x, repl(&&x)) + twoo(y, replo(&&y))
test.eq(later(), 'ababab' + 'cdcdcd')

-- A struct with an option or a choice field is lent too.
type Line:
    text str
    tag  ?str
    tok  Tok
fn line_tag(l Line) -> str:
    return l.tag ?else ''
fn line_set(l Line) -> str:
    l.tag = big(1, 's')
    l.tok.clear()
    return l.tag.?
ln := Line{text: big(2, 'l'), tag: big(2, 'g'), tok: Tok.word(big(1, 'w'))}
test.eq(line_tag(ln), 'gg')
test.eq(line_set(ln), 's')
test.eq(ln.tag.?, 'gg')
test.eq(ln.tok.!word, 'w')

-- A choice with a payload whose copy runs a `@copy` of the program is not lent.
global copies int = 0
type V:
    x int
fn (&V) @copy() -> V:
    copies += 1
    return V{x: self.x}
type HTok enum:
    case name str
    case v    V
fn hread(t HTok) -> int:
    switch t:
        case .v |v|: return v.x
        else: return 0
hs := []HTok{HTok.v(V{x: 3})}
c0 := copies
test.eq(hread(hs[0]), 3)
test.eq(copies - c0, 2)

-- A computed field (`@get`) or an element address (`@index_addr`) whose receiver is `&&T`, on the payload or on the
-- choice itself, and a payload named through `meta.access_option_payload`.
type GPair:
    a str
fn (&&GPair) @get(%name EvalStr) -> int:
    self.a = big(2, 'g')
    return 2
fn gread(o ?GPair) -> int:
    return o.?.foo
gp := ?GPair(GPair{a: big(3, 'ab')})
test.eq(gread(gp), 2)
test.eq(gp.?.a, 'ababab')

type Bag:
    s str
    n int
fn (&&Bag) @index_addr(i int) -> Ptr[int]:
    self.s = big(2, 'g')
    return *self.n
fn bag_at(o ?Bag) -> int:
    return o.?[0]
bg := ?Bag(Bag{s: big(3, 'ab'), n: 4})
test.eq(bag_at(bg), 4)
test.eq(bg.?.s, 'ababab')

type GTok enum:
    case word str
    case num  int
fn (&&GTok) @get(%name EvalStr) -> int:
    self.* = GTok.word(big(2, 'g'))
    return 2
fn gtok(t GTok) -> int:
    return t.foo
gt := GTok.word(big(3, 'ab'))
test.eq(gtok(gt), 2)
test.eq(gt.!word, 'ababab')

fn (&&Pair) bump():
    self.a += '+'
fn payload_bump(o ?Tok) -> str:
    meta.access_option_payload(o).!pair.bump()
    return o.?.!pair.a
ot := ?Tok(Tok.pair(Pair{a: big(2, 'a'), b: big(1, 'b')}))
test.eq(payload_bump(ot), 'aa+')
test.eq(ot.?.!pair.a, 'aa')

--cytest: pass
