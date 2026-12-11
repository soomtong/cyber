use test

fn spin(T type, n int) -> int:
    s := 0
    for 0..n |i|:
        s += 1
    return s

fn foo(a int) -> int:
    return a
fn foo(a float) -> float:
    return a

-- Matching the overloads analyzes the argument for each candidate, but only the kept analysis counts toward the
-- step limit of compile-time evaluation. It counted twice, so 600000 steps were over the limit.
test.eq(600000, foo(spin(int, 600000)))

--cytest: pass
