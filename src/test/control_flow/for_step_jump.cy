-- The step, the test and the jump of a `for` over a range are one instruction (`loop_inc_lt`). An empty body jumps to
-- the instruction itself.
fn empty(n int) -> int:
    for 0..n |i|: pass
    return n

fn skip(n int) -> int:
    sum := 0
    for 0..n |i|:
        if i % 3 == 0: continue
        if i > 10: break
        sum += i
    return sum

fn nest(n int) -> int:
    sum := 0
    for 0..n |i|:
        for i..n:
            for 0..i |k|: sum += k
    return sum

fn twice(n int) -> int:
    sum := 0
    for 0..n |i|:
        j := i
        j += 1
        while j < n:
            j += 1
            sum += j
    return sum

#[inline]
fn count(n int) -> int:
    c := 0
    for 0..n: c += 1
    return c

fn inlined(n int) -> int:
    sum := 0
    for 0..n |i|: sum += count(i)
    return sum

fn index(xs []int, n int) -> int:
    sum := 0
    for 0..n |i|: sum += xs[i]
    return sum

print('%{empty(5)} %{empty(0)} %{empty(-3)}')
print('%{skip(0)} %{skip(5)} %{skip(100)}')
print(nest(6))
print(twice(5))
print(inlined(6))
print(index({1, 2, 3}, 3))
for int.max - 2..int.max |i|: print(i)
for -2..1 |i|: print(i)

--cytest: pass
--5 0 -3
--0 7 37
--35
--40
--15
--6
--9223372036854775805
--9223372036854775806
---2
---1
--0
