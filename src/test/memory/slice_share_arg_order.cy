-- The check of the borrows in the arguments of a call reads no place that an earlier argument changes, and it takes only
-- the borrows of the argument itself (N-218).
type It:
    s str

type Holder:
    p &It

fn mk(s str) -> It:
    return It{s: s.concat('!')}

fn lists() -> [][]It:
    return {{mk('a'), mk('a2')}, {mk('b'), mk('b2')}, {mk('c')}}

fn link(p &&It, o &It):
    p.s = p.s.concat(o.s)

fn show(p &&[]It, o &It):
    p.* = {}
    p.* << mk('junk')
    print(o.s)

fn add(l &&[]It) -> int:
    l.* << mk('l')
    return 0

fn change(l &&[][]It) -> int:
    l.*[1][0] = mk('new')
    return 0

-- The call that gives the first borrow also adds to the list of the second one.
fn slot(scope its &&[]It, others &&[]It) -> scope &&It:
    its.* << mk('i')
    others.* << mk('o')
    return &&its.*[its.len() - 1]

fn cell(scope row &&[]It, i int) -> scope &&It:
    return &&row.*[i]

fn copy(src ?&It, dst &&It):
    if src |s|:
        dst.s = s.s

fn hold(h Holder, dst &&It):
    dst.* = mk('dst')
    print(h.p.s)

type Table:
    rows []It

fn (&&Table) next(src &It, i int):
    if i + 1 < self.rows.len():
        self.rows[i + 1] = mk(src.s)

fn (&&Table) more(src &It, i int):
    self.rows[i + 1].s = src.s.concat('1')
    self.rows[self.rows.len() - 1] = mk('last')
    self.rows[i * 2 + 1].s = src.s.concat('2')

fn first(scope row &[]It) -> scope &It:
    return &row.*[0]

fn keep(src ?&It, row &&[]It):
    row.* << mk('k')
    if src |s|:
        print(s.s)

type Pair:
    p &&It
    q &It

fn join(l Pair):
    l.p.s = l.p.s.concat(l.q.s)

fn main():
    -- An index of the first argument fills the list that the second one reads.
    its := []It{mk('i')}
    others := []It{}
    link(&&its[add(&&others)], &others[0])
    link(slot(&&its, &&others), &others[1])
    print('%{its[0].s} %{its[1].s}')

    -- A mark of the second argument would forbid the change in the first one.
    xs := lists()
    ys := lists()
    show(&&xs[change(&&ys)], &ys[1][0])

    -- The other argument is not a branch of the `if` expression. A later argument that calls is an error (N-234).
    c := true
    copy(if (c) &ys[0][0] else none, &&xs[1][0])
    print(xs[1][0].s)
    hold(if (c) Holder{p: &ys[0][1]} else Holder{p: &ys[2][0]}, &&xs[1][1])
    link(if (c) &&xs[1][0] else &&xs[2][0], if (c) &ys[0][0] else &ys[2][0])
    print(xs[1][0].s)

    -- A function can change another element of the list than the one that it borrows.
    t := Table{rows: {mk('a'), mk('b'), mk('c')}}
    rows := t.rows
    for 0..rows.len() |i|:
        t.next(&rows[i], i)
    print(t.rows[2].s)
    t.more(&rows[0], 0)
    print('%{t.rows[1].s} %{t.rows[2].s}')

    -- The borrow in the condition is not the value of the `if` expression.
    keep(if (first(&xs[1]).s == 'a!a!') &ys[0][0] else none, &&xs[1])

    -- A field of a literal fills the list that the next field reads.
    fresh := []It{}
    join(Pair{p: &&its[add(&&fresh)], q: &fresh[0]})
    print(its[0].s)

    -- The last element.
    zs := xs
    show(&&zs[0], &xs[xs.len() - 1][0])

--cytest: pass
--i!l! i!o!
--new!
--a!
--a2!
--a!a!
--a!!!
--a!2 last!
--a!
--i!l!l!
--c!
