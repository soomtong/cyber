use test

-- `==` of maps compares the entries: the same keys, each mapped to an equal value, in any order.

a := Map[str, int]{a: 1, b: 2}
b := Map[str, int]{b: 2, a: 1}
test.eq(true, a == b)
test.eq(false, a != b)
test.eq(true, a == a)

b['b'] = 3
test.eq(false, a == b)
b['b'] = 2
b['c'] = 0
test.eq(false, a == b)
test.eq(false, b == a)
b.remove('c')
test.eq(true, a == b)

test.eq(true, Map[str, int]{} == Map[str, int]{})
test.eq(false, Map[int, str]{1: 'a'} == Map[int, str]{2: 'a'})

-- The values compare with their own `==`: a slice by its elements.
test.eq(true, Map[str, []int]{x: {1, 2}} == Map[str, []int]{x: {1, 2}})
test.eq(false, Map[str, []int]{x: {1, 2}} == Map[str, []int]{x: {2, 1}})

-- A map inside a struct or an option.
type P struct:
    m Map[str, int]

test.eq(true, P{m: {x: 1}} == P{m: {x: 1}})
test.eq(false, P{m: {x: 1}} == P{m: {x: 2}})
var o1 ?Map[int, str] = Map[int, str]{1: 'a'}
var o2 ?Map[int, str] = Map[int, str]{1: 'a'}
test.eq(true, o1 == o2)

-- `HashMap` looks up the keys with its own `EQ`.
h := HashMap[str, int, AutoHash[str], AutoEq[str]]{a: 1}
g := HashMap[str, int, AutoHash[str], AutoEq[str]]{a: 1}
test.eq(true, h == g)
g['a'] = 2
test.eq(false, h == g)

-- Many entries, inserted in opposite orders, with removals in between.
c := Map[int, int]{}
d := Map[int, int]{}
for 0..100 |i|:
    c[i] = i * i
    d[99 - i] = (99 - i) * (99 - i)
    d[1000 + i] = 0
for 0..100 |i|:
    d.remove(1000 + i)
test.eq(true, c == d)

-- A value type without `==` is only an error where `==` is used.
type Shape trait:
    fn area() -> float

m := Map[str, ^Dyn[Shape]]{}
test.eq(0, m.size())

-- A literal on the right takes the type of the left map.
test.eq(true, Map[str, int]{a: 1, b: 2} == {b: 2, a: 1})
test.eq(false, Map[str, int]{a: 1} != {a: 1})

--cytest: pass
