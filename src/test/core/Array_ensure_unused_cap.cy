-- ensure_unused_cap(n) makes room for `n` more elements, so the appends do not grow the buffer again (N-193).
use t 'test'

xs := Array[int]{1}
xs.ensure_unused_cap(100)
t.eq(true, xs.cap() >= 101)
cap := xs.cap()
-- A count of zero or less, and a count that already fits, do nothing.
xs.ensure_unused_cap(0)
xs.ensure_unused_cap(-5)
xs.ensure_unused_cap(cap - 1)
t.eq(cap, xs.cap())
for 0..100 |i|:
    xs.append(i)
t.eq(cap, xs.cap())
t.eq(101, xs.len())
t.eq(99, xs[100])

-- An empty array, and managed elements that move to the new buffer.
var ss Array[str] = {}
ss.ensure_unused_cap(1)
t.eq(true, ss.cap() >= 1)
ss.append('a' + 'b')
ss.ensure_unused_cap(1000)
t.eq(true, ss.cap() >= 1001)
t.eq('ab', ss[0])

--cytest: pass
