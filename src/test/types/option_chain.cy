use test

-- `opt?.member` is the member of the payload as an option, and `none` when `opt` is `none`. The rest of the chain
-- runs on the payload only when it is not `none`: `a?.b.c(x)` reads `.b`, evaluates `x` and calls `.c` only then.

type Node:
    name str
    next ?^Node

type Box:
    v ?int
    w int

type Counter:
    n int

fn (&&Counter) bump():
    self.n += 1

fn (&Counter) get() -> int:
    return self.n

global calls int = 0

fn tick(n int) -> int:
    calls += 1
    return n

global made int = 0

fn mul3(n int) -> ?int:
    made += 1
    return n.checked_mul(3)

-- A method that returns an option is not wrapped again: `?int`, not `??int`.
n := 5
var r ?int = n.checked_mul(3)?.checked_add(1)
test.eq(16, r.?)
r = int.max.checked_mul(3)?.checked_add(1)
test.eq(true, r == none)
test.eq(44, (mul3(7)?.checked_add(1)?.checked_mul(2)).?)

-- A value is wrapped: `?int` from a method that returns `int`.
var o ?str = ' abc '
var len ?int = o?.len()
test.eq(5, len.?)
test.eq(3, o?.trim().len() ?else 0)
o = none
test.eq(true, o?.len() == none)
test.eq(0, o?.len() ?else 0)
test.eq(0, o?.trim().len() ?else 0)

-- Fields. A field that is an option is not wrapped again.
var ob ?Box = Box{v: 3, w: 4}
var v ?int = ob?.v
test.eq(3, v.?)
test.eq(4, ob?.w ?else 0)
ob = none
test.eq(true, ob?.v == none)
test.eq(true, ob?.w == none)

-- A chain through references.
var nd ?^Node = ^Node{name: 'x', next: ^Node{name: 'y', next: none}}
test.eq('y', nd?.next?.name ?else '')
test.eq('', nd?.next?.next?.name ?else '')
nd = none
test.eq('', nd?.next?.name ?else '')

-- The option is evaluated once.
made = 0
test.eq(4, mul3(1)?.checked_add(1) ?else 0)
test.eq(1, made)

-- The rest of the chain short-circuits: an argument is not evaluated on `none`.
calls = 0
var none_i ?int = none
test.eq(true, none_i?.checked_add(tick(1)) == none)
test.eq(0, calls)
test.eq(4, mul3(1)?.checked_add(tick(1)) ?else 0)
test.eq(1, calls)

-- A method that returns nothing makes a statement. A `&&` method changes the option in place.
var c ?Counter = Counter{n: 1}
c?.bump()
c?.bump()
test.eq(3, c?.get() ?else 0)
c = none
c?.bump()
test.eq(true, c == none)

-- `.?` applies to the last member, not to the chain. Parentheses unwrap the chain.
var name ?str = 'name'
test.eq(4, (name?.len()).?)

-- In a loop, and in an `if` unwrap.
var xs []?int = {1, none, 3}
sum := 0
for xs |x|:
    sum += x?.checked_add(10) ?else 100
test.eq(124, sum)
if mul3(2)?.checked_add(1) |seven|:
    test.eq(7, seven)
else:
    test.fail()

-- A member that borrows from a local option borrows from that local.
type Named:
    name str

fn (scope &Named) name_ref() -> scope &str:
    return &self.name

var named ?Named = Named{name: 'ab'}
nr := named?.name_ref()
test.eq('ab', nr.?.*)

-- A borrow of an option is read in place: a `&?T` parameter, a `for` borrow, and `&&?T` for a `&&` method.
fn len_of(o &?str) -> ?int:
    return o?.len()

fn bump_in(o &&?Counter):
    o?.bump()

test.eq(3, len_of(&?str('abc')) ?else 0)
var no_str ?str = none
test.eq(true, len_of(&no_str) == none)
var opts []?str = {'ab', none, 'cde'}
total := 0
for opts |&o|:
    total += o?.len() ?else 100
test.eq(105, total)
var held ?Counter = Counter{n: 1}
bump_in(&&held)
test.eq(2, held?.get() ?else 0)

--cytest: pass
