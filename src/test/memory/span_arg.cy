use test

-- A slice, an array and a vector are passed to a `[&]T` parameter as a span of their elements.
fn total(xs [&]int) -> int:
    sum := 0
    for xs |x|:
        sum += x
    return sum

xs := []int{1, 2, 3}
test.eq(total(xs), 6)
test.eq(total(xs[1..]), 5)
test.eq(total(xs.span()), 6)
arr := Array[int]{4, 5}
test.eq(total(arr), 9)
v := [3]int{7, 8, 9}
test.eq(total(v), 24)
-- `xs` is still owned here.
xs.append(4)
test.eq(total(xs), 10)

-- Managed elements are borrowed, not copied.
fn names(xs [&]str) -> str:
    return xs.join(',')

fn mk(i int) -> []str:
    return {'a%{i}', 'b%{i}'}

s := []str{'p', 'q'}
test.eq(names(s), 'p,q')
test.eq(s, {'p', 'q'})
test.eq(names(Array[str]{'m', 'n'}), 'm,n')

-- A temporary lives until the end of the call.
for 0..3 |i|:
    test.eq(names(mk(i)), 'a%{i},b%{i}')
test.eq(names(mk(1)) + names(mk(2)[1..]), 'a1,b1b2')

-- A generic span parameter binds its element type.
fn first(xs [&]%T) -> T:
    return xs[0]

test.eq(first(xs), 1)
test.eq(first(arr), 4)
test.eq(first(v), 7)
test.eq(first(mk(5)), 'a5')

-- A global.
global G []str = {'g', 'h'}
test.eq(names(G), 'g,h')

-- An overload that takes the value without a span comes first: `xs += xs` copies the elements through
-- `AsSpan[T]`, and `g(xs, 1)` takes the slice.
ys := []str{'a', 'b'}
ys += ys
test.eq(ys, {'a', 'b', 'a', 'b'})
ys.append(ys)
test.eq(ys.len(), 8)

fn g(xs [&]str, n int) -> str:
    return 'span'
fn g(xs []str, n float) -> str:
    return 'slice'

test.eq(g(ys, 1), 'slice')
test.eq(g(mk(1), 1), 'slice')
test.eq(g(ys.span(), 1), 'span')

-- A field of a `NoCopy` type is lent, not copied, also to an overload.
type Box:
    arr Array[str]

fn h(xs [&]str, n str) -> str:
    return xs.join(n)
fn h(xs [&]str, n bool) -> str:
    return 'bool'

fn (&Box) joined() -> str:
    return h(self.arr, '+')

fn (&Box) add_to(out &&[]str):
    out.append(self.arr)
    out += self.arr

b := Box{arr: Array[str]{'x', 'y'}}
test.eq(b.joined(), 'x+y')
out := []str{}
b.add_to(&&out)
test.eq(out, {'x', 'y', 'x', 'y'})
test.eq(b.arr.len(), 2)

--cytest: pass
