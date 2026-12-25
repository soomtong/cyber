use test

-- A span prints its elements like the slice that it views.
nums := []int{1, 2, 3}
s := nums.span()
test.eq('%{s}', '{1, 2, 3}')
test.eq('%{nums[1..]}', '{2, 3}')
test.eq('%{[]str{'a', 'b'}.span()}', "{'a', 'b'}")
test.eq('%{'ab'.span()}', '{a, b}')
e := []int{}
test.eq('%{e.span()}', '{}')

type W:
    sp [&]int

test.eq('%{W{sp: s}}', 'W{sp: {1, 2, 3}}')
print(s)

-- An element that can not be copied is read through a borrow.
type NC:
    a Array[int]

v := [2]NC{NC{a: {1}}, NC{a: {2}}}
test.eq('%{v.span()}', '{NC{a: {1}}, NC{a: {2}}}')
test.eq('%{v[1..]}', '{NC{a: {2}}}')
cv := v.span().const_span()
test.eq('%{cv}', '{NC{a: {1}}, NC{a: {2}}}')
arrs := Array[Array[int]]{{1, 2}, {3}}
test.eq('%{arrs.span()}', '{{1, 2}, {3}}')
print(v.span())

--cytest: pass
