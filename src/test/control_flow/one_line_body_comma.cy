use test

-- A `,` after a one-line body inside a list ends the body. It does not start a multiple assignment.
global calls []str = {}
fn note(s str):
    calls += s

-- A lambda with a one-line body in a record literal and a slice literal.
type H:
    f fn() -> void
    n int
h := H{f: fn(): note('h'), n: 1}
h.f()
test.eq(1, h.n)
fs := []Func[fn() -> void]{fn(): note('a'), fn(): note('b')}
fs[1]()
fs[0]()
test.eq_slice({'h', 'b', 'a'}, calls)

-- A one-line `?else:` and `!else:` body in an argument list.
fn add(a int, b int) -> int:
    return a + b
o := ?int(5)
test.eq(7, add(o ?else: panic('none'), 2))
r := int.parse('3')
test.eq(5, add(r !else: panic('bad'), 2))
test.eq(5, add(r !else |e|: panic('bad: %{e}'), 2))

-- A lambda with a one-line body in an argument list, also when the list goes over lines.
fn run(f fn() -> void, n int) -> int:
    f()
    return n
test.eq(2, run(fn(): note('r'), 2))
test.eq(3, run(
    fn(): note('s'), 3,
))
test.eq('r', calls[3])
test.eq('s', calls[4])

-- In a literal that goes over lines, a field after the body on the same line is the next field.
h2 := H{
    f: fn(): note('t'), n: 5,
}
h2.f()
test.eq(5, h2.n)
test.eq(7, add(
    o ?else: panic('none'), 2,
))

-- In the indented body of a lambda in a list, a line is a statement again.
fn run_last(n int, f fn() -> void) -> int:
    f()
    return n
test.eq(4, run_last(4, fn():
    a, b := 1, 2
    if true: a, b = b, a
    test.eq(2, a)
))

-- A one-line body is still a multiple assignment when the line holds `=` or `:=`.
a, b := 1, 2
if true: a, b = b, a
test.eq(2, a)
test.eq(1, b)
xs := []int{1, 2}
if true: xs[0], xs[1] = xs[1], xs[0]
test.eq_slice({2, 1}, xs)
for 0..1: c, d := 3, 4

--cytest: pass