use test

-- A range case after a case whose body declares locals (N-63: the range condition declared its hidden local in the
-- block around the `switch`, after the body's locals had ended, and the compiler stopped with an internal error).

fn stmt(x int) -> str:
    switch x:
        case 0:
            t := 100
            u := 'zero %{t}'
            return u
        case 2..3: return 'low %{x}'
        case 4, 10..12:
            v := x * 2
            return 'mid %{v}'
        case 20..21, 30..31: return 'high %{x}'
        else: return 'else %{x}'

test.eq('zero 100', stmt(0))
test.eq('else 1', stmt(1))
test.eq('low 2', stmt(2))
test.eq('low 3', stmt(3))
test.eq('mid 8', stmt(4))
test.eq('mid 22', stmt(11))
test.eq('high 21', stmt(21))
test.eq('high 30', stmt(30))
test.eq('else 25', stmt(25))

-- A `switch` expression whose earlier cases make temporaries.
fn expr(x int) -> str:
    return switch x:
        case 0 => 'a' + 'b'
        case 1..5 => 'range %{x}'
        case 6 => if (x > 5) 'six' else 'no'
        case 7..9, 11..12 => 'range2'
        else => 'other'

test.eq('ab', expr(0))
test.eq('range 3', expr(3))
test.eq('six', expr(6))
test.eq('range2', expr(12))
test.eq('other', expr(10))

-- In a loop body at the top level and in a lambda.
res := ''
for 0..5 |i|:
    switch i:
        case 0:
            t := i + 7
            res += '%{t}'
        case 2..3: res += 'r'
        else: res += '.'
test.eq('7.rr.', res)

f := fn(x r64) -> int:
    switch x:
        case 0:
            k := 5
            return k
        case 1..0xffff_ffff_ffff_ffff: return 1
        else: return 2
test.eq(5, f(0))
test.eq(1, f(9))

-- A bodyless case that falls through to a range case, an `i8` control and a nested `switch`.
fn narrow(n i8) -> str:
    switch n:
        case -1:
            s := 'minus'
            return s
        case 0
        case 1..10:
            switch n:
                case 5:
                    k := 'five'
                    return k
                case 6..7: return 'inner %{n}'
                else: return 'small %{n}'
        case -128..-2: return 'neg'
        else: return 'big'

test.eq('minus', narrow(-1))
test.eq('small 0', narrow(0))
test.eq('five', narrow(5))
test.eq('inner 7', narrow(7))
test.eq('neg', narrow(-128))
test.eq('big', narrow(127))

--cytest: pass
