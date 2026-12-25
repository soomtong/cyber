-- Borrows of different elements of slices that share a buffer can be given to one call (N-218).
type It:
    s str

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn show(o &It, p &&[]It):
    p.* = {}
    p.* << mk('junk')
    print(o.s)

type L:
    p &&It

fn showl(o &It, l L):
    l.p.* = mk('new')
    print(o.s)

fn swap(a &&It, b &&It):
    t := a.*
    a.* = b.*
    b.* = t

fn note(o &It, out &&[]str):
    out.* << o.s

fn sum(o &int, p &&int) -> int:
    p.* += o.*
    return p.*

fn lists() -> [][]It:
    return {{mk('a'), mk('a2')}, {mk('b'), mk('b2')}, {mk('c')}}

fn cell(scope p &&[]It, i int) -> scope &&It:
    return &&p.*[i]

fn rename(p &&It) -> str:
    p.s = 'r'
    return p.s

fn addto(out &&[]It, a &It):
    out.* << a.*

type Page:
    out []It

fn (&&Page) run(rows [][]It):
    for 0..rows.len() |i|:
        addto(&&self.out, &rows[i][0])

fn main():
    xs := lists()
    ys := xs
    show(&ys[0][0], &&xs[1])
    show(&xs[1..][1][0], &&ys[1])
    showl(&ys[0][0], L{p: &&xs[0][1]})
    showl(&xs[0][0], L{p: &&xs[2][0]})
    i := 0
    j := 2
    show(&ys[i][0], &&xs[j])
    swap(&&ys[0][0], &&xs[2][0])
    print('%{xs[0][0].s} %{xs[2][0].s}')

    -- An exclusive borrow of a type that the elements cannot hold.
    out := []str{}
    for 0..2 |k|:
        note(&ys[k][0], &&out)
    print(out.len())

    -- The value that an `if` expression does not take is not read.
    d := mk('d')
    other := lists()
    k := 9
    show(if (k < 3) &ys[k][0] else &d, &&other[1])

    -- An exclusive borrow that a `scope` call returned, and one that the method got itself.
    zs := lists()
    print(rename(cell(&&zs[1], 0)))
    ps := []Page{Page{out: {}}}
    for ps |&&q|:
        q.run(zs)
    print(ps[0].out.len())

    -- Two elements of one vector.
    vs := [][2]It{{mk('a'), mk('b')}, {mk('c'), mk('d')}}
    ws := vs
    showl(&ws[1][0], L{p: &&vs[1][1]})

    -- The marks end with the call.
    xs[0] = {}
    xs[1] = {}
    ns := [][]int{{1, 2}, {3}}
    ms := ns
    print(sum(&ms[0][0], &&ns[0][0]))

--cytest: pass
--a!
--c!
--a!
--a!
--a!
--junk! a!
--2
--d!
--r
--3
--c!
--2
