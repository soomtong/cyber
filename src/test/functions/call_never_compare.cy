use test

-- `==`, `!=` and `<` with a call that does not return on the right: the left runs, the call panics, nothing is
-- compared.

global Seen int = 0

fn note(x int) -> int:
    Seen += 1
    return x

fn same(on bool) -> bool:
    if on:
        return note(1) == panic('same')
    return false

fn differ(e error, on bool) -> bool:
    if on:
        return e != panic('differ')
    return true

fn less(x int, on bool) -> bool:
    if on:
        return x < panic('less')
    return false

test.eq(less(1, false), false)
test.eq(same(false), false)
test.eq(differ(error.Foo, false), true)
test.eq(Seen, 0)
_ = same(true)

--cytest: panic
--panic: same
--
--[trace]
--@MainPath():14:27 same:
--        return note(1) == panic('same')
--                          ^
--@MainPath():31:5 main:
--_ = same(true)
--    ^
