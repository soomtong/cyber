-- An index that nothing changes keeps the check of the arguments to one element: a computed index, and a local whose
-- raw pointer was only used by an earlier statement (N-218). So does an index that an operand before the call changed.
type It:
    s str

type DB:
    rows []It

type W:
    t []It

fn same(scope o &It) -> scope &It:
    return o

fn (&&It) set(b &It) -> int:
    self.* = It{s: b.s.concat('w')}
    return 1

fn (&&DB) update(o &It, i int):
    z := It{s: 'z'}
    _ = self.rows[i + 1].set(same(&z))

fn step(i &&int) -> int:
    i.* += 1
    return 0

fn (&&DB) next(o &It):
    z := It{s: 'y'}
    i := 0
    _ = step(&&i) + self.rows[i].set(same(&z))

fn clear(p Ptr[int]):
    p.* = 0

fn one(a &&It) -> int:
    a.* = It{s: 'ne'.concat('w')}
    return 1

fn main():
    db := DB{rows: {It{s: 'a'.concat('!')}, It{s: 'b'.concat('!')}}}
    rows := db.rows
    db.update(&rows[0], 0)
    print(db.rows[1].s)
    db.next(&rows[0])
    print(db.rows[1].s)

    xs := []W{W{t: {It{s: 'a'}, It{s: 'b'}}}, W{t: {It{s: 'c'}, It{s: 'd'}}}}
    ys := xs
    idx := []int{0, 1}
    k := 1
    clear(*k)
    o := &ys[1].t[0]
    _ = one(&&xs[k].t[idx.len() - 1])
    print('%{o.s} %{xs[0].t[1].s}')

--cytest: pass
--zw
--yw
--c new
