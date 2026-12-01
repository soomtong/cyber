use test

-- `#a, b := 1, a + 1` declares `a` and then `b`.
fn f() -> int:
    #a, b := 1, a + 1
    return a + b

test.eq(3, f())

-- At the top level of a file too.
#c, d := 'x', 2

-- `#var x i32 = 1` takes the declared type, like `var x i32 = 1`.
fn g() -> str:
    #var x i32 = 1
    #if type.of(x) == i32:
        return 'i32'
    #else:
        return 'other'

test.eq('i32', g())

--cytest: pass
