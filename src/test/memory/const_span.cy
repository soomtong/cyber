use test

-- A function that only reads the elements takes `[&const]T`, and gets a slice, an array, a `[N]T`, a `[&]T`, a
-- `[&const]T` or a literal.
fn total(xs [&const]int) -> int:
    t := 0
    for xs |x|:
        t += x
    return t

fn first(xs [&const]%T) -> T:
    return xs[0]

nums := []int{1, 2, 3}
test.eq(6, total(nums))
test.eq(5, total(nums[1..]))
test.eq(6, total(nums.span()))
test.eq(15, total([3]int{4, 5, 6}))
test.eq(9, total({2, 3, 4}))
c := nums.span().const_span()
test.eq(6, total(c))
test.eq(2, c[1..].len())
test.eq(3, c[1..][1])
test.eq(1, first(nums))
test.eq(1, first(c))
test.eq('a', first([]str{'a', 'b'}))
test.eq(true, c == nums.span().const_span())
test.eq(true, c.contains(2))
test.eq(2, c.index(3).?)
test.eq('1-2-3', c.join('-'))
test.eq(3, c.max().?)
test.eq(true, c.starts_with(nums[..2]))

-- `str.span()` gives a `[&const]byte`: the bytes of a string are read, and the functions that read bytes take it.
s := 'hello'
b := s.span()
test.eq(5, b.len())
test.eq(byte('e'), b[1])
test.eq('ell', str(b[1..4]))
test.eq(true, str.is_utf8(b))
out := []byte{}
out += b
out.append(s.span())
test.eq('hellohello', str(out))
test.eq('hello', s)

--cytest: pass
