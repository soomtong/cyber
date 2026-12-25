use test

-- `type.of` checks its expression and never evaluates it: an `if` expression, an `and`, a string template
-- or a call inside does not run, and nothing it would make is left behind.

global deinits int = 0
global calls int = 0

type R struct:
    x int

fn (&R) @deinit():
    deinits += 1

fn side() -> int:
    calls += 1
    return 1

fn f(c bool) -> int:
    x := 5
    #if type.of(if (c) R{x: 1} else R{x: 2}) == R:
        x += 1
    z := 3
    #if type.of(side() + (if (c) 1 else 2)) == int:
        x += z
    y := 7
    return x + y

test.eq(16, f(true))
test.eq(0, deinits)
test.eq(0, calls)

s := 'a' + 'b'
test.eq('str', type.name(type.of(if (calls == 0) s + 'c' else 'x')))
test.eq('str', type.name(type.of('$(s)$(side())')))
test.eq('bool', type.name(type.of(side() > 0 and s.len() < 9)))
test.eq(0, calls)
test.eq('ab', s)

--cytest: pass
