use t 'test'

-- `Array` takes `+=` like `Slice`, and `Slice` takes `<<` like `Array`. Both append in place.
a := Array[int]{}
a << 1
a += 2
a += {3, 4}
a << {5}
b := Array[int]{6, 7}
a += b[..]
a << b[1..]
t.eq(a.len(), 8)
t.eq(a[..].join(' '), '1 2 3 4 5 6 7 7')

s := []int{}
s << 1
s += 2
s << {3, 4}
s << a[0..1]
t.eq(s.join(' '), '1 2 3 4 1')

-- A sub-slice copies its buffer on the first append, the parent keeps its elements.
sub := s[1..3]
sub << 9
t.eq(sub.join(' '), '2 3 9')
t.eq(s.join(' '), '1 2 3 4 1')

-- An element that can not be copied is moved in.
nc := Array[Array[int]]{}
nc += Array[int]{1}
nc << Array[int]{2, 3}
t.eq(nc.len(), 2)
t.eq(nc[1].len(), 2)

-- `ensure_cap` makes room ahead of appends and keeps the elements.
var xs []int = {1, 2}
xs.ensure_cap(100)
t.eq(xs.join(' '), '1 2')
for 0..98 |i|:
    xs += i
t.eq(xs.len(), 100)
t.eq(xs[99], 97)

-- On a sub-slice or a shared buffer it copies, so the other slice does not change.
ys := xs
part := ys[0..2]
part.ensure_cap(10)
part[0] = 100
t.eq(xs[0], 1)
t.eq(part.join(' '), '100 2')
arr := Array[int]{1}
arr.ensure_cap(10)
t.eq(arr.cap() >= 10, true)

-- `to_slice` copies a span into a new `Slice`.
const Words = [_]str{'pear', 'fig'}
words := Words[..].to_slice()
words += 'kiwi'
t.eq(words.join(' '), 'pear fig kiwi')
t.eq(Words.len(), 2)
nums := Array[int]{1, 2, 3}
tail := nums[1..].to_slice()
tail[0] = 20
t.eq(tail.join(' '), '20 3')
t.eq(nums[1], 2)
t.eq(nums[0..0].to_slice().len(), 0)

--cytest: pass
