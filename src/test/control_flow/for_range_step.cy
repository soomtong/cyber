use t 'test'

fn stepped(r Range, k int) -> str:
    var xs []int = {}
    for r.step_by(k) |i|:
        xs += i
    return xs.join(' ')

-- `for (a..b).step_by(k)` with each kind of range.
var xs []int = {}
for (0..10).step_by(3) |i|:
    xs += i
t.eq(xs.join(' '), '0 3 6 9')

xs = {}
for (0..=9).step_by(3) |i|:
    xs += i
t.eq(xs.join(' '), '0 3 6 9')

xs = {}
for (10..>0).step_by(3) |i|:
    xs += i
t.eq(xs.join(' '), '10 7 4 1')

xs = {}
for (9..>=0).step_by(3) |i|:
    xs += i
t.eq(xs.join(' '), '9 6 3 0')

-- An empty range and a step past the end.
xs = {}
for (5..5).step_by(2) |i|:
    xs += i
for (5..0).step_by(2) |i|:
    xs += i
t.eq(xs.len(), 0)
xs = {}
for (0..10).step_by(100) |i|:
    xs += i
t.eq(xs.join(' '), '0')

-- A step from a variable, `continue` and `break`.
k := 4
xs = {}
for (0..20).step_by(k) |i|:
    if i == 4:
        continue
    if i == 16:
        break
    xs += i
t.eq(xs.join(' '), '0 8 12')

-- Without a capture.
count := 0
for (0..10).step_by(5):
    count += 1
t.eq(count, 2)

-- Nested, with the step of the inner loop from the outer one.
sum := 0
for (1..4).step_by(1) |p|:
    for (0..10).step_by(p) |i|:
        sum += i
t.eq(sum, 45 + 20 + 18)

-- The counter stops before it would pass `int.max` or `int.min`.
xs = {}
for (int.max - 5..=int.max).step_by(2) |i|:
    xs += i - int.max
t.eq(xs.join(' '), '-5 -3 -1')
xs = {}
for (int.min + 3..>=int.min).step_by(2) |i|:
    xs += i - int.min
t.eq(xs.join(' '), '3 1')

-- `Range.step_by` on a `Range` value.
t.eq(stepped(0..10, 4), '0 4 8')
t.eq(stepped(0..=8, 4), '0 4 8')
t.eq(stepped(3..3, 1), '')
t.eq(stepped(-6..0, 5), '-6 -1')
xs = {}
for (int.max - 3..int.max).step_by(2) |i|:
    xs += i - int.max
t.eq(xs.join(' '), '-3 -1')
r := (2..9).step_by(3)
xs = {}
for r |i|:
    xs += i
t.eq(xs.join(' '), '2 5 8')

-- A stepped `#for` is unrolled, and `#for` takes `..=` and `..>=` too.
fn unrolled() -> int:
    a := 0
    #for (0..10).step_by(4) |i|:
        a += i
    #for (10..>=0).step_by(5) |i|:
        a += i * 100
    #for 0..=2 |i|:
        a += i * 10000
    return a
t.eq(unrolled(), 12 + 1500 + 30000)

--cytest: pass
