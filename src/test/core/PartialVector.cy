use test

-- Initialize empty.
arr := [..3]int{}
test.eq(0, arr.len())

-- Initialize partial.
arr = [..3]int{1}
test.eq(1, arr.len())
test.eq(1, arr[0])

-- Update index.
arr[0] = 2
test.eq(1, arr.len())
test.eq(2, arr[0])

-- Append.
arr.append(3)
test.eq(2, arr.len())
test.eq(3, arr[1])

-- Initialize full.
arr = [..3]int{1, 2, 3}
test.eq(3, arr.len())
test.eq(1, arr[0])
test.eq(2, arr[1])
test.eq(3, arr[2])

-- Copy: each element is copied, up to the length.
var names [..3]str = {}
names.append('a')
names.append('b' + 'c')
names2 := names
names[0] = 'z'
test.eq(2, names2.len())
test.eq('a', names2[0])
test.eq('bc', names2[1])
test.eq('z', names[0])

empty := [..2]str{}
empty2 := empty
test.eq(0, empty2.len())

type Named:
    name str

var recs [..2]Named = {}
recs.append({name: 'r'})
recs2 := recs
recs[0].name = 's'
test.eq('r', recs2[0].name)

-- Printing shows the elements up to the length.
test.eq('{\'a\', \'bc\'}', '%{names2}')
test.eq('{}', '%{empty2}')
test.eq('{Named{name: \'r\'}}', '%{recs2}')
nums := [..4]int{1, 2}
test.eq('{1, 2}', '%{nums}')

-- Appending a reference or a function copies it, others are moved.
var refs [..2]^int = {}
r := ^5
refs.append(r)
refs << r
refs[0].* = 9
test.eq(9, r.*)
test.eq(9, refs[1].*)
k := 3
var fns [..2]Func[fn(int) -> int] = {}
fns << |a| a + k
fns.append(|a| a * k)
test.eq(7, fns[0](4))
test.eq(12, fns[1](4))

--cytest: pass