use test

-- An `Object` key is hashed by the address of its target, as `==` compares the reference.
a := Object(^[]int{1})
b := Object(^'x')
m := Map[Object, int]{}
m[a] = 1
m[b] = 2
c := a
m[c] = 10
test.eq(2, m.size())
test.eq(10, m[a])
test.eq(2, m.get(b).?)

-- Another reference with the same content is another key.
d := Object(^'x')
test.eq(false, m.contains(d))

--cytest: pass
