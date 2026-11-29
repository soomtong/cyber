use test

-- `collect` resumes a generator until it ends and returns the values in a slice.

generator fn count(n int) -> int:
    for 0..n |i|:
        yield i

generator fn nat() -> int:
    i := 0
    while:
        yield i
        i += 1

test.eq(true, count(4).collect() == {0, 1, 2, 3})
test.eq(0, count(0).collect().len())

-- An endless generator: the first values with `take`.
test.eq(true, nat().take(3).collect() == {0, 1, 2})
test.eq(0, nat().take(0).collect().len())

-- A generator in a variable goes on after the values that were taken.
g := nat()
test.eq(true, g.take(2).collect() == {0, 1})
test.eq(true, g.take(2).collect() == {2, 3})

-- A generator that already ended collects nothing.
c := count(2)
test.eq(true, c.collect() == {0, 1})
test.eq(0, c.collect().len())

-- Fewer values when the generator ends before `n`.
test.eq(true, count(2).take(5).collect() == {0, 1})

generator fn words() -> str:
    yield 'a'
    yield 'bc'

test.eq(true, words().collect() == {'a', 'bc'})

--cytest: pass
