use test

-- The `&&` cursor is found among the overloads of `next`.
type Q:
    n int
fn (&Q) next() -> ?int:
    return none
fn (&Q) iterator() -> int:
    return 0
fn (&Q) next(cur &&int) -> ?int:
    if cur.* >= self.n:
        return none
    cur.* += 1
    return cur.* - 1
q := Q{n: 3}
sum := 0
for q |v|:
    sum += v
test.eq(3, sum)

--cytest: pass
