use test

-- A function that returns a type but whose body ends in a call that does not return is not inlined: the code after
-- its call has a block to go to, as an `if` condition or a range bound (`inline_policy.check_inline`).

type M:
    k int

type NN:
    x never

type MN:
    n NN

fn mk() -> M:
    panic('mk')

fn mk2() -> int:
    panic('mk2')

fn mkn() -> MN:
    panic('mkn')

fn cond(on bool) -> int:
    if on:
        if mk().k == 1:
            return 1
    return 0

fn bound(on bool) -> int:
    if on:
        for 0..mk2() |i|:
            return i
    return 0

fn never_field(on bool) -> int:
    if on:
        if mkn().n.x:
            return 1
    return 0

test.eq(cond(false) + bound(false) + never_field(false), 0)
_ = bound(true)

--cytest: panic
--panic: mk2
--
--[trace]
--@MainPath():19:5 mk2:
--    panic('mk2')
--    ^
--@MainPath():32:16 bound:
--        for 0..mk2() |i|:
--               ^
--@MainPath():43:5 main:
--_ = bound(true)
--    ^
