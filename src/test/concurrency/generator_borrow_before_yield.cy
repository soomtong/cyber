use t 'test'

type Acc:
    sum int

fn add(a &&Acc, n int):
    a.sum += n

-- A borrow that ends before the `yield` is allowed, and so is one made again after it.
generator fn sums(n int) -> int:
    acc := Acc{sum: 0}
    for 0..n |i|:
        r := &&acc
        add(r, i)
        yield acc.sum
    last := &acc
    yield last.sum * 10

-- What a `^T` points to does not move with the generator.
generator fn boxed(n int) -> int:
    acc := ^Acc{sum: n}
    r := &acc.sum
    yield r.*
    acc.sum += 1
    yield r.*

fn deep(it ^Generator[fn(int) -> int], d int) -> int:
    if d == 0:
        return it.next().?
    return deep(it, d - 1)

it := sums(3)
t.eq(0, it.next().?)
t.eq(1, deep(it, 4))
t.eq(3, it.next().?)
t.eq(30, deep(it, 8))
t.eq(it.next(), none)

b := boxed(7)
t.eq(7, b.next().?)
t.eq(8, deep(b, 6))

--cytest: pass
