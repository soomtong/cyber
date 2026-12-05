use test

-- The calls of a compile-time evaluation have their own depth limit. They counted toward the limit of template
-- expansions (20), so `const F = fib(25)` was 'Maximum resolve depth reached.'
fn fib(n int) -> int:
    if n < 2:
        return n
    return fib(n - 1) + fib(n - 2)

fn count(n int) -> int:
    if n == 0:
        return 0
    return 1 + count(n - 1)

const F = fib(25)
test.eq(F, 75025)
test.eq(#{fib(22)}, 17711)
test.eq(#{count(30)}, 30)

--cytest: pass
