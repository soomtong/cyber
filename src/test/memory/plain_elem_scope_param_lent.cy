use t 'test'

-- A `scope` call that is lent a parameter itself (`shape(p)` of `p &P`, `self.mshape(0)`) can be kept in a local. The
-- caller that lends the parameter and a way to its list is checked, so the parameter is not taken as an element of a
-- list whose inner lists the function could release. 0.5.16 rejected these (`d` holds a borrow of a trait object ...).
type Sh trait:
    fn area() -> int
type Sq:
    with Sh
    n int
fn (&Sq) area() -> int:
    return self.n * self.n
type P:
    tags []int
    n int
    sqs []Sq
    one Sq
type Pair:
    a &int
    b [&]int
type Out:
    pr Pair
    o ?&int
type WD:
    a &int
    d &Dyn[Sh]
fn tag(scope p &P) -> scope &int:
    return &p.tags[0]
fn num(scope p &P) -> scope &int:
    return &p.n
fn tags(scope p &P) -> scope [&]int:
    return p.tags.span()
fn two(scope p &P) -> scope [2]&int:
    return {&p.tags[0], &p.n}
fn opt(scope p &P) -> scope ?&int:
    return &p.tags[0]
fn pair(scope p &P) -> scope Pair:
    return Pair{a: &p.tags[0], b: p.tags.span()}
fn out(scope p &P) -> scope Out:
    return Out{pr: Pair{a: &p.tags[0], b: p.tags.span()}, o: &p.n}
fn shape(scope p &P) -> scope &Dyn[Sh]:
    return &p.sqs[0]
fn oneshape(scope p &P) -> scope &Dyn[Sh]:
    return &p.one
fn sq(scope p &P) -> scope &Sq:
    return &p.sqs[0]
fn wd(scope p &P) -> scope WD:
    return WD{a: &p.n, d: &p.one}
fn optd(scope p &P) -> scope ?&Dyn[Sh]:
    var d &Dyn[Sh] = &p.sqs[0]
    return d
fn (scope &P) mtag() -> scope &int:
    return &self.tags[0]
fn (scope &P) mshape(i int) -> scope &Dyn[Sh]:
    return &self.sqs[i]
fn mk() -> P:
    return P{tags: {1, 2}, n: 3, sqs: {Sq{n: 2}}, one: Sq{n: 5}}

fn (&P) total() -> int:
    d := self.mshape(0)
    t := self.mtag()
    return d.area() + t.*

fn kept(p &P) -> int:
    d := shape(p)
    o := oneshape(p)
    r := two(p)
    w := WD{a: tag(p), d: shape(p)}
    var e &Dyn[Sh] = sq(p)
    return d.area() + o.area() + r[0].* + r[1].* + w.a.* + w.d.area() + e.area() + optd(p).?.area()

x := mk()
t.eq(x.total(), 5)
t.eq(kept(&x), 4 + 25 + 1 + 3 + 1 + 4 + 4 + 4)
xs := []P{mk(), mk()}
t.eq(kept(&xs[1]), 46)

--cytest: pass
