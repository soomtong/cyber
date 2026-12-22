-- A branch of an `if` expression that does not return gives no type: the result has the type of the other branch.

use test

fn pick(c bool) -> str:
    s := if (c) panic('no value') else 'a%{1}'
    return s

fn opt(c bool) -> ?str:
    return if (c) panic('no value') else 'b%{2}'

fn res() -> !int:
    return 4

test.eq('a1', pick(false))
test.eq('b2', opt(false).?)

on := false
test.eq(3, 1 + (if (on) panic('x') else 2))
test.eq(7, if (on) panic('x') else if (on) panic('y') else 7)

r := if (on) res() else if (on) panic('x') else 3
test.eq(3, r!)
r2 := if (on) panic('x') else if (!on) res() else error.Foo
test.eq(4, r2!)

-- A `switch` expression whose first case does not return.
fn name(n int) -> str:
    s := switch n:
        case 0 => panic('zero')
        case 1 => 'one%{n}'
        else => panic('other')
    return s
test.eq('one1', name(1))

-- The value of the other branch is copied or moved as usual.
a := 'c%{3}'
b := if (on) panic('x') else a
test.eq('c3', a)
test.eq('c3', b)
xs := []int{1, 2}
ys := if (on) panic('x') else move xs
test.eq(2, ys.len())

f := fn(c bool) => if (c) panic('x') else 's%{4}'
test.eq('s4', f(false))

_ = pick(true)

--cytest: panic
--panic: no value
--
--[trace]
--@MainPath():6:17 pick:
--    s := if (c) panic('no value') else 'a%{1}'
--                ^
--@MainPath():48:5 main:
--_ = pick(true)
--    ^
