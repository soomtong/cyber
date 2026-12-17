use test

-- A function that returns a generator, but is not one itself, writes its result where its callers read it (N-97).
-- The callers size the return slot by the return type, which can hold the generator's `?T` too.

generator fn count(a int, b int) -> int:
    for a..b |i|:
        yield i

fn make(lo int, n int) -> ^Generator[fn(int, int) -> int]:
    if lo > 1000:
        return make(lo - 1, n)
    g := count(lo, lo + n)
    return g

-- Fills the stack under the caller's frame with values that are not the generator.
fn dirty(a, b, c, d, e int) -> int:
    if a > 1000: return dirty(a - 1, b, c, d, e)
    return a + b + c + d + e

fn sum(n int) -> int:
    t := dirty(1, 2, 3, 4, 5)
    g := make(n, 4)
    for g |v|:
        t += v
    return t

test.eq(sum(3), 33)

-- Through a function value.
fn sum_ptr(f fn(int, int) -> ^Generator[fn(int, int) -> int]) -> int:
    t := dirty(1, 2, 3, 4, 5)
    g := f(3, 4)
    for g |v|:
        t += v
    return t

test.eq(sum_ptr(make), 33)

--cytest: pass
