use test

-- A call that does not return given to a local (with `-Dmir -Dno-inline` the code generated through the MIR,
-- `src/mir_bc.zig`): the `else` of `?else` and `!else` calls a `-> never` function, and no value reaches the local.

global log str = ''

fn fail(msg str) -> never:
    panic(msg)

fn parse(s str) -> int:
    n := int.parse(s) !else fail('not a number')
    return n

fn first(xs []str) -> str:
    s := xs.get(0) ?else fail('empty')
    log += s
    return s

fn ok(s str) -> !str:
    return s

fn run(s str) -> str:
    v := ok(s) !else:
        log += '!'
        fail('failed')
    return v

test.eq(12, parse('12'))
test.eq('a', first({'a', 'b'}))
test.eq('x', run('x'))
test.eq('a', log)
_ = parse('z')

--cytest: panic
--panic: not a number
--
--[trace]
--@MainPath():9:5 fail:
--    panic(msg)
--    ^
--@MainPath():12:29 parse:
--    n := int.parse(s) !else fail('not a number')
--                            ^
--@MainPath():33:5 main:
--_ = parse('z')
--    ^
