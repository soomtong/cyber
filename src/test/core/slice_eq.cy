use test

-- `==` on slices, spans, arrays and vectors compares the elements in order, not the buffer.

a := []int{1, 2, 3}
b := []int{1, 2, 3}
test.eq(true, a == b)
test.eq(false, a != b)
test.eq(true, a == a)
test.eq(true, a == {1, 2, 3})
test.eq(false, a == []int{1, 2})
test.eq(false, a == []int{1, 2, 4})
test.eq(true, a != []int{3, 2, 1})
test.eq(true, a[1..] == {2, 3})
test.eq(true, []int{} == []int{})

-- A copy shares the buffer and a clone does not: both are equal.
c := a
test.eq(true, c == a)
test.eq(true, a.clone() == a)

-- Spans (`Span.==` had a body that did not compile).
test.eq(true, a.span() == b.span())
test.eq(false, a.span() == b.span()[..2])
test.eq(true, a.span()[..2] == b.span()[..2])

-- Strings and nested slices compare by their contents.
test.eq(true, []str{'a', 'bc'} == {'a', 'bc'})
test.eq(false, []str{'a', 'bc'} == {'a', 'b'})
test.eq(true, [][]int{{1}, {2, 3}} == {{1}, {2, 3}})
test.eq(false, [][]int{{1}, {2, 3}} == {{1}, {2}})

-- A field, an option payload and a choice payload compare by the element type too.
type Rec:
    name str
    xs   []int
test.eq(true, Rec{name: 'a', xs: {1, 2}} == Rec{name: 'a', xs: {1, 2}})
test.eq(false, Rec{name: 'a', xs: {1, 2}} == Rec{name: 'a', xs: {1}})
o := ?[]int([]int{1})
test.eq(true, o == []int{1})
type Shape enum:
    case pts []int
    case none
test.eq(true, Shape.pts({1, 2}) == Shape.pts({1, 2}))
test.eq(false, Shape.pts({1, 2}) == Shape.pts({2, 1}))

-- References in a slice still compare by identity.
type S:
    value int
s := ^S{value: 1}
test.eq(true, []^S{s} == {s})
test.eq(false, []^S{s} == {^S{value: 1}})

-- Floats compare with `==` of `float`: NaN is not equal to itself.
nan := []float{0.0 / 0.0}
test.eq(false, nan == nan)

-- `Array` and fixed-size arrays.
xa := Array[int]{1, 2}
ya := Array[int]{1, 2}
test.eq(true, xa == ya)
test.eq(false, xa != ya)
ya.append(3)
test.eq(false, xa == ya)
aa := Array[Array[int]]{}
aa.append(Array[int]{1})
bb := Array[Array[int]]{}
bb.append(Array[int]{1})
test.eq(true, aa == bb)
var v [3]int = {1, 2, 3}
var w [3]int = {1, 2, 4}
test.eq(false, v == w)
test.eq(true, v != w)
w[2] = 3
test.eq(true, v == w)

-- A type's own `==` method is used by `==` and `!=`.
type Name:
    text str
    note str
fn (&Name) `==`(o &Name) -> bool:
    return self.text == o.text
test.eq(true, Name{text: 'x', note: 'a'} == Name{text: 'x', note: 'b'})
test.eq(false, Name{text: 'x', note: 'a'} != Name{text: 'x', note: 'b'})
test.eq(true, []Name{{text: 'x', note: 'a'}} == []Name{{text: 'x', note: 'b'}})

-- A literal on the right takes the type of the left slice, also through a borrow.
test.eq(true, []i32{1, 2} == {1, 2})
test.eq(true, []Name{{text: 'x', note: 'a'}} == {{text: 'x', note: 'b'}})
nums := []int{1, 2}
nums_ref := &nums
test.eq(true, nums_ref.* == {1, 2})
test.eq(false, nums != {1, 2})

--cytest: pass
