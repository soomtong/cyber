use test

-- `&[..N]T` passes as `Ptr[T]`: the pointer is to the first element, after the length.

fn sum(p Ptr[int], n int) -> int:
    total := 0
    for 0..n |i|:
        total += p[i]
    return total

fn bump(p Ptr[int], i int):
    p[i] += 10

fn first_byte(p Ptr[byte]) -> byte:
    return p[0]

fn f(v [..4]int) -> int:
    return sum(&v, v.len())

v := [..4]int{7, 8, 9}
test.eq(f(v), 24)
test.eq(sum(&v, v.len()), 24)
bump(&v, 1)
test.eq(v[1], 18)
test.eq(v.len(), 3)

bytes := [..8]byte{3, 4}
test.eq(first_byte(&bytes), 3)

--cytest: pass
