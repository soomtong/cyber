use test

-- An inner call may read what an outer call borrows (two-phase, like `v.push(v.len())`), borrow another field of it,
-- or change it in a statement before.
type V:
    n int
    m int

fn (&&V) bump(k int) -> int:
    self.n += 1
    return self.n + k

fn (&V) add(k int) -> int:
    return self.n + k

fn read(v &V) -> int:
    return v.n

fn plus(a &int, k int) -> int:
    return a.* + k

fn set(m &&int) -> int:
    m.* = 7
    return 2

v := V{n: 1, m: 0}
test.eq(v.bump(read(&v)), 3)
test.eq(plus(&v.n, set(&&v.m)), 4)
k := set(&&v.m)
test.eq(v.add(k), 4)
test.eq(v.m, 7)

-- A receiver that the call changes, or the target of an index assignment, sees the change of an argument.
xs := []int{1, 2, 3}
xs.append(xs.pop() ?else 0)
test.eq(xs, {1, 2, 3})
fn grow(a &&[]int) -> int:
    a.* += 4
    return 1
xs[0] = grow(&&xs)
test.eq(xs, {1, 2, 3, 4})

--cytest: pass
