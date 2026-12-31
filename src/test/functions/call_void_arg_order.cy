use test

-- A `void` call argument runs before the later arguments, also when a later one is held in a hidden local (N-81).
global Log str = ''
fn note(s str) -> void:
    Log = Log + s
fn noteI(s str, n int) -> int:
    Log = Log + s
    return n
fn noteS(s str) -> str:
    Log = Log + s
    return s + '-long-padding-padding-padding'
fn take(v void, s str, n int) -> int:
    return s.len() + n
fn f() -> int:
    return take(note('a'), noteS('b'), noteI('c', 1))
test.eq(31, f())
test.eq('abc', Log)

-- Two `void` arguments between others.
fn take2(a str, v void, w void, n int) -> int:
    return a.len() + n
Log = ''
test.eq(32, take2(noteS('a'), note('b'), note('c'), noteI('d', 2)))
test.eq('abcd', Log)

-- A builtin `void` call too.
fn takeB(v void, n int, s str) -> int:
    return n
fn lenS(xs &[]int) -> str:
    return 'len=%{xs.len()}-padding-padding-padding-padding'
fn builtin_void() -> int:
    xs := []int{}
    return takeB(xs.append(1), xs.len(), lenS(&xs))
test.eq(1, builtin_void())

-- A canceled call destructs what the arguments before the suspension made, and nothing leaks.
global log int = 0
type E:
    s str
fn (&E) @deinit():
    log += 1
fn mk(name str) -> E:
    return E{s: name + '-long-padding-padding-padding'}
fn tickI() -> int:
    log += 100
    return 1
fn susp(k int) -> void:
    if k == 0:
        suspend
        return
    susp(k - 1)
fn takeI(a E, v void, b E, w int) -> void:
    log += 1000
fn f4():
    takeI(mk('a'), susp(1), mk('b'), tickI())
fb := fiber f4()
_ = fb.resume()
test.eq(0, log)
_ = fb.cancel()
test.eq(1, log)

--cytest: pass
