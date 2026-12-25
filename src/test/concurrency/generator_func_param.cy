use test

-- A generator owns its `Func` params: the caller lends them as for a regular call, so the generator retains them
-- before it returns and releases them when it is done (N-111).
type F = Func[fn(int) -> int]

generator fn apply(f F) -> int:
    yield f(1)
    yield f(2)

-- A `Func` held by a local outlives the generator.
k := 10
var add F = |x| x + k
var res []int = {}
for apply(add) |v|:
    res << v
test.eq(add(0), 10)

-- A lambda passed directly is owned by the generator alone.
for apply(|x| x * 3) |v|:
    res << v

-- Dropped before it is done.
it := apply(|x| x - 1)
res << it.next().?

-- Not started at all.
_ = apply(add)

-- A method generator with a `Func` param.
type Box:
    n int

generator fn (^Box) map(f F) -> int:
    yield f(self.n)

b := ^Box{n: 5}
for b.map(add) |v|:
    res << v
for b.map(|x| x * x) |v|:
    res << v

test.eq_slice([]int{11, 12, 3, 6, 0, 15, 25}, res)

--cytest: pass
