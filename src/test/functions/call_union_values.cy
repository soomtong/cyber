use test

-- Options, choices and results in functions that run their own code (with `-Dno-inline` the code generated
-- through the MIR, `src/mir_bc.zig`): `init` of a case, the payload read as its case, `.?` of both kinds of option
-- and the release of a `?^T`.

type Node:
    val  int
    next ?^Node

type Shape enum:
    case circle float
    case rect   Rect
    case dot

type Rect:
    w float
    h float

fn find(xs []int, x int) -> ?int:
    for xs |i, v|:
        if v == x:
            return i
    return none

test.eq(find({4, 5, 6}, 6).?, 2)
test.eq(find({4, 5, 6}, 7) == none, true)

fn or_zero(o ?int) -> int:
    if o |v|:
        return v
    return 0

test.eq(or_zero(9), 9)
test.eq(or_zero(none), 0)

fn unwrap_twice(o ?int) -> int:
    a := o.?
    b := o.?
    return a + b

test.eq(unwrap_twice(4), 8)

-- `?^T`: none is zero, and its release skips none.
fn chain(n int) -> ?^Node:
    head := ?^Node(none)
    for 0..n |i|:
        head = ^Node{val: i, next: head}
    return head

fn sum(head ?^Node) -> int:
    t := 0
    cur := head
    while cur |n|:
        t += n.val
        cur = n.next
    return t

test.eq(sum(chain(4)), 6)
test.eq(sum(chain(0)), 0)

fn first_val(head ?^Node) -> int:
    return head.?.val

test.eq(first_val(chain(3)), 2)

fn area(s Shape) -> float:
    switch s:
        case .circle |r|:
            return 3.0 * r * r
        case .rect |r|:
            return r.w * r.h
        case .dot:
            return 0.0

test.eq(area(.circle(2)), 12.0)
test.eq(area(.rect({w: 2, h: 3})), 6.0)
test.eq(area(.dot), 0.0)

fn make(k int) -> Shape:
    if k == 0:
        return .dot
    if k == 1:
        return .circle(1)
    return .rect({w: k, h: k})

test.eq(area(make(0)), 0.0)
test.eq(area(make(1)), 3.0)
test.eq(area(make(3)), 9.0)

fn rect_w(s Shape) -> float:
    return s.!rect.w

test.eq(rect_w(make(4)), 4.0)

type Err error:
    case bad

fn parse(s str) -> !int:
    if s == 'one':
        return 1
    if s == 'two':
        return 2
    return error.bad

fn add_parsed(a str, b str) -> !int:
    x := parse(a)!
    y := parse(b)!
    return x + y

test.eq(add_parsed('one', 'two')!, 3)
test.eq(add_parsed('one', 'six') == error.bad, true)

fn or_default(s str) -> int:
    return parse(s) !else 10

test.eq(or_default('two'), 2)
test.eq(or_default('ten'), 10)

-- An owning payload: the string in the option is released with it.
fn greeting(name ?str) -> str:
    if name |n|:
        return 'Hi ' + n
    return 'Hi'

test.eq(greeting('Ann'), 'Hi Ann')
test.eq(greeting(none), 'Hi')

-- Enums are one register and compare as integers. Pointers compare by identity.
type Color enum:
    case red
    case green
    case blue

fn next_color(c Color) -> Color:
    if c == .red:
        return .green
    if c == .green:
        return .blue
    return .red

test.eq(next_color(.red), .green)
test.eq(next_color(next_color(.green)), .red)

fn same(a ^Node, b ^Node) -> bool:
    return a == b

n := ^Node{val: 1, next: none}
test.eq(same(n, n), true)
test.eq(same(n, ^Node{val: 1, next: none}), false)

-- An `error`, a value of an error set, a `symbol` and a function pointer compare as one register.
type Fault error:
    case low
    case high

fn same_error(a error, b error) -> bool:
    return a == b

fn other_fault(a Fault, b Fault) -> bool:
    return a != b

fn same_symbol(a symbol, b symbol) -> bool:
    return a == b

fn twice(x int) -> int:
    return x * 2

fn half(x int) -> int:
    return x / 2

fn same_fn(a fn(int) -> int, b fn(int) -> int) -> bool:
    return a == b

test.eq(same_error(error.bad, error.bad), true)
test.eq(same_error(error.bad, error.worse), false)
test.eq(other_fault(Fault.low, Fault.high), true)
test.eq(other_fault(Fault.low, Fault.low), false)
test.eq(same_symbol(symbol.a, symbol.a), true)
test.eq(same_symbol(symbol.a, symbol.b), false)
test.eq(same_fn(twice, twice), true)
test.eq(same_fn(twice, half), false)

-- A `!void` that is unwrapped and dropped: only the call runs.
global steps int = 0

fn step(n int) -> Err!void:
    if n > 2:
        return error.bad
    steps += n

fn two_steps(n int) -> Err!void:
    step(n)!
    step(n + 1)!

fn try_steps(n int) -> int:
    two_steps(n) !else |err|:
        return -1
    return steps

test.eq(try_steps(1), 3)
test.eq(try_steps(2), -1)
test.eq(steps, 5)

--cytest: pass
